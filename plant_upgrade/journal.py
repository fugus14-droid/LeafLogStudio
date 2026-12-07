"""Private leaf journals and the public JNU practice-farm directory."""

import base64
from contextlib import contextmanager
from datetime import date, datetime, timedelta, timezone
import hashlib
import hmac
import io
import ipaddress
import json
import os
from pathlib import Path
import re
import secrets
import sqlite3
import time
from uuid import UUID, uuid4

from fastapi import (
    APIRouter,
    Depends,
    File,
    Form,
    HTTPException,
    Request,
    Response,
    UploadFile,
)
from PIL import Image
from pydantic import BaseModel, Field

from .decision import CROPS_KO, crop_of
from .model_files import model_assets, read_labels
from .photo_input import MAX_BYTES, decode_photo

router = APIRouter(prefix="/api/journal")
CATALOG = json.loads(
    Path(__file__).with_name("jnu_farms.json").read_text(encoding="utf-8")
)
FARMS = {f["id"]: f for f in CATALOG["farms"]}
COOKIE = "leaf_journal_session"
SESSION_AGE = 14 * 86400
SCHEMA = """
CREATE TABLE IF NOT EXISTS accounts(id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, salt BLOB NOT NULL, password_hash BLOB NOT NULL);
CREATE TABLE IF NOT EXISTS sessions(digest BLOB PRIMARY KEY, account INTEGER NOT NULL REFERENCES accounts(id), expiry INTEGER NOT NULL);
CREATE INDEX IF NOT EXISTS sessions_expiry ON sessions(expiry);
CREATE TABLE IF NOT EXISTS attempts(key BLOB PRIMARY KEY, until INTEGER NOT NULL, count INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS settings(name TEXT PRIMARY KEY, value BLOB NOT NULL);
CREATE TABLE IF NOT EXISTS places(id TEXT PRIMARY KEY, account INTEGER NOT NULL REFERENCES accounts(id), farm TEXT NOT NULL, unit TEXT NOT NULL, alias TEXT NOT NULL, UNIQUE(account,farm,unit,alias));
CREATE TABLE IF NOT EXISTS leaves(id TEXT PRIMARY KEY, account INTEGER NOT NULL REFERENCES accounts(id), place TEXT REFERENCES places(id), place_alias TEXT NOT NULL DEFAULT '', name TEXT NOT NULL, crop TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS leaves_place ON leaves(place);
CREATE TABLE IF NOT EXISTS photos(id TEXT PRIMARY KEY, account INTEGER NOT NULL REFERENCES accounts(id), sha256 TEXT NOT NULL, media TEXT NOT NULL, data BLOB NOT NULL, UNIQUE(account,sha256));
CREATE TABLE IF NOT EXISTS visits(id TEXT PRIMARY KEY, account INTEGER NOT NULL REFERENCES accounts(id), leaf TEXT NOT NULL REFERENCES leaves(id), request_key TEXT NOT NULL, day TEXT NOT NULL, created INTEGER NOT NULL, memo TEXT NOT NULL, photo BLOB, media TEXT, prediction TEXT, photo_id TEXT REFERENCES photos(id), UNIQUE(account,request_key));
CREATE INDEX IF NOT EXISTS visits_leaf ON visits(leaf,day,created);
CREATE TABLE IF NOT EXISTS diagnoses(id TEXT PRIMARY KEY, account INTEGER NOT NULL REFERENCES accounts(id), photo_id TEXT NOT NULL REFERENCES photos(id), request_key TEXT NOT NULL, created INTEGER NOT NULL, prediction TEXT NOT NULL, receipt TEXT NOT NULL, UNIQUE(account,request_key));
CREATE INDEX IF NOT EXISTS diagnoses_account ON diagnoses(account,created);
"""


def failure(status, message):
    return HTTPException(status_code=status, detail=message)


@contextmanager
def database():
    configured = os.getenv("LEAF_JOURNAL_DB")
    if os.getenv("K_SERVICE") and not configured:
        raise failure(503, "관찰 일지를 위한 영구 저장소 연결이 필요해요.")
    path = Path(
        configured or Path.home() / ".ipsalpim" / "journal.sqlite3"
    ).expanduser()
    db = None
    try:
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        db = sqlite3.connect(path, timeout=10)
        db.row_factory = sqlite3.Row
        db.execute("PRAGMA foreign_keys=ON")
        version = db.execute("PRAGMA user_version").fetchone()[0]
        if version == 0:
            db.executescript(
                "BEGIN IMMEDIATE;" + SCHEMA + "PRAGMA user_version=2; COMMIT;"
            )
        elif version == 1:
            db.execute("PRAGMA foreign_keys=OFF")
            try:
                db.executescript(
                    """
                    BEGIN IMMEDIATE;
                    CREATE TABLE leaves_optional(
                        id TEXT PRIMARY KEY,
                        account INTEGER NOT NULL REFERENCES accounts(id),
                        place TEXT REFERENCES places(id),
                        place_alias TEXT NOT NULL DEFAULT '',
                        name TEXT NOT NULL,
                        crop TEXT NOT NULL
                    );
                    INSERT INTO leaves_optional(id,account,place,place_alias,name,crop)
                        SELECT l.id,p.account,l.place,'',l.name,l.crop
                        FROM leaves l JOIN places p ON p.id=l.place;
                    DROP TABLE leaves;
                    ALTER TABLE leaves_optional RENAME TO leaves;
                    CREATE INDEX leaves_place ON leaves(place);
                    ALTER TABLE visits ADD COLUMN photo_id TEXT REFERENCES photos(id);
                    CREATE TABLE photos(
                        id TEXT PRIMARY KEY,
                        account INTEGER NOT NULL REFERENCES accounts(id),
                        sha256 TEXT NOT NULL,
                        media TEXT NOT NULL,
                        data BLOB NOT NULL,
                        UNIQUE(account,sha256)
                    );
                    CREATE TABLE diagnoses(
                        id TEXT PRIMARY KEY,
                        account INTEGER NOT NULL REFERENCES accounts(id),
                        photo_id TEXT NOT NULL REFERENCES photos(id),
                        request_key TEXT NOT NULL,
                        created INTEGER NOT NULL,
                        prediction TEXT NOT NULL,
                        receipt TEXT NOT NULL,
                        UNIQUE(account,request_key)
                    );
                    CREATE INDEX diagnoses_account ON diagnoses(account,created);
                    PRAGMA user_version=2;
                    COMMIT;
                    """
                )
            finally:
                db.execute("PRAGMA foreign_keys=ON")
        with db:
            yield db
    except (sqlite3.OperationalError, OSError) as exc:
        raise failure(
            503, "관찰 일지 저장소를 열 수 없어요. 잠시 후 다시 시도해 주세요."
        ) from exc
    finally:
        if db is not None:
            db.close()


def digest(token):
    return hashlib.sha256(token.encode()).digest()


def password_hash(password, salt):
    return hashlib.scrypt(
        password.encode(), salt=salt, n=2**15, r=8, p=3, maxmem=64 * 1024**2, dklen=32
    )


class Credentials(BaseModel):
    email: str = Field(min_length=3, max_length=254)
    password: str = Field(min_length=1, max_length=128)


class VisitEdit(BaseModel):
    day: date
    memo: str = Field(max_length=2000)


def observation_day(value):
    # The date picker records the grower's local calendar day.
    latest = datetime.now(timezone(timedelta(hours=14))).date()
    if not date(1900, 1, 1) <= value <= latest:
        raise failure(422, "오늘까지의 관찰 날짜를 골라 주세요.")
    return value.isoformat()


def check_write(request: Request):
    # A browser on an unapproved origin cannot send this non-simple header with credentials.
    if request.headers.get("x-leaf-journal") != "1":
        raise failure(403, "앱 화면에서 다시 시도해 주세요.")
    host = request.url.hostname or ""
    try:
        private_lan = ipaddress.ip_address(host).is_private
    except ValueError:
        private_lan = False
    dev_http = os.getenv("LEAF_DEV_ALLOW_HTTP") == "1"
    local_host = host in {"localhost", "127.0.0.1", "::1"}
    if request.url.scheme != "https" and not (local_host or (dev_http and private_lan)):
        raise failure(403, "계정을 사용하려면 HTTPS 주소로 접속해 주세요.")
    origin = request.headers.get("origin")
    allowed = {str(request.base_url).rstrip("/")}
    if request.url.hostname in {"localhost", "127.0.0.1", "::1"}:
        allowed.update({"http://localhost:8766", "http://127.0.0.1:8766"})
    if origin and origin not in allowed:
        raise failure(403, "이 주소에서는 일지를 변경할 수 없어요.")


def session_user(request):
    token = request.cookies.get(COOKIE)
    if not token or len(token) > 128:
        return None
    with database() as db:
        row = db.execute(
            "SELECT a.id,a.email FROM sessions s JOIN accounts a ON a.id=s.account WHERE s.digest=? AND s.expiry>?",
            (digest(token), int(time.time())),
        ).fetchone()
        return dict(row) if row else None


def owner(request: Request):
    user = session_user(request)
    if user is None:
        raise failure(401, "내 관찰 일지를 열려면 로그인해 주세요.")
    return user["id"]


def credentials_key(data, request, action):
    email = data.email.strip().lower()
    if not re.fullmatch(r"[^\s@]+@[^\s@]+\.[^\s@]+", email):
        raise failure(422, "이메일 주소를 확인해 주세요.")
    now = int(time.time())
    peer = request.client.host if request.client else ""
    with database() as db:
        db.execute("DELETE FROM attempts WHERE until<=?", (now,))
        for area, limit in [(action + peer, 45), (action + peer + "|" + email, 12)]:
            key = digest(area)
            row = db.execute(
                "INSERT INTO attempts VALUES(?,?,1) ON CONFLICT(key) DO UPDATE SET count=count+1 RETURNING count",
                (key, now + 600),
            ).fetchone()
            if row[0] > limit:
                raise failure(429, "시도가 많아요. 잠시 뒤 다시 시도해 주세요.")
    return email


def start_session(db, request, response, account):
    now = int(time.time())
    token = secrets.token_urlsafe(32)
    db.execute(
        "DELETE FROM sessions WHERE expiry<=? OR digest=?",
        (now, digest(request.cookies.get(COOKIE, ""))),
    )
    db.execute(
        "INSERT INTO sessions VALUES(?,?,?)",
        (digest(token), account, now + SESSION_AGE),
    )
    response.set_cookie(
        COOKIE,
        token,
        path="/api/journal",
        max_age=SESSION_AGE,
        secure=request.url.scheme == "https",
        httponly=True,
        samesite="lax",
    )


def selectable_units():
    """Match named crops at an individual JNU facility to the active classifier."""
    try:
        assets = model_assets()
        if not assets or not all(path.is_file() for path in assets):
            return {}
        labels = read_labels(assets[1])
    except (OSError, ValueError, KeyError):
        # The diary remains readable while a model is being replaced.
        return {}
    model_crops = {crop_of(label) for label in labels}
    names = {CROPS_KO.get(crop, crop) for crop in model_crops}
    matches = {}
    for farm in FARMS.values():
        for unit in farm["units"]:
            crops = [name for name in unit.get("reported_crops", []) if name in names]
            if crops:
                matches[(farm["id"], unit["id"])] = crops
    return matches


@router.get("/farms")
def farms():
    matches = selectable_units()
    result = []
    for farm in FARMS.values():
        units = [
            unit | {"supported_crops": matches[(farm["id"], unit["id"])]}
            for unit in farm["units"]
            if (farm["id"], unit["id"]) in matches
        ]
        if units:
            result.append(farm | {"units": units})
    return {"checked": CATALOG["checked"], "farms": result}


@router.get("/me")
def me(request: Request):
    user = session_user(request)
    return {"email": user["email"] if user else None}


@router.post("/register", dependencies=[Depends(check_write)], status_code=201)
def register(data: Credentials, request: Request, response: Response):
    email = credentials_key(data, request, "register")
    if len(data.password) < 15:
        raise failure(422, "비밀번호는 15자 이상으로 정해 주세요. 공백도 쓸 수 있어요.")
    salt = secrets.token_bytes(16)
    hashed = password_hash(data.password, salt)
    with database() as db:
        try:
            account = db.execute(
                "INSERT INTO accounts(email,salt,password_hash) VALUES(?,?,?)",
                (email, salt, hashed),
            ).lastrowid
        except sqlite3.IntegrityError as exc:
            raise failure(
                409, "이 이메일로 가입할 수 없어요. 기존 계정으로 로그인해 주세요."
            ) from exc
        start_session(db, request, response, account)
    return {"email": email}


@router.post("/login", dependencies=[Depends(check_write)])
def login(data: Credentials, request: Request, response: Response):
    email = credentials_key(data, request, "login")
    with database() as db:
        row = db.execute("SELECT * FROM accounts WHERE email=?", (email,)).fetchone()
        actual = password_hash(
            data.password, row["salt"] if row else b"leaf-account-dummy"
        )
        if not row or not hmac.compare_digest(actual, row["password_hash"]):
            raise failure(401, "이메일과 비밀번호를 확인해 주세요.")
        start_session(db, request, response, row["id"])
    return {"email": email}


@router.post("/logout", dependencies=[Depends(check_write)])
def logout(request: Request, response: Response):
    with database() as db:
        db.execute(
            "DELETE FROM sessions WHERE digest=?",
            (digest(request.cookies.get(COOKIE, "")),),
        )
    response.delete_cookie(
        COOKIE,
        path="/api/journal",
        secure=request.url.scheme == "https",
        httponly=True,
        samesite="lax",
    )
    return {"ok": True}


def signing_key():
    with database() as db:
        db.execute(
            "INSERT OR IGNORE INTO settings VALUES('prediction_signing_key',?)",
            (secrets.token_bytes(32),),
        )
        return db.execute(
            "SELECT value FROM settings WHERE name='prediction_signing_key'"
        ).fetchone()[0]


def prediction_receipt(raw, result):
    guarded = result["guarded"]
    outcome = {
        k: guarded.get(k)
        for k in ("status", "reason", "message", "first", "candidates")
    }
    area = result["localization"]
    data = {
        "photo": hashlib.sha256(raw).hexdigest(),
        "variant": result["variant"],
        "guarded": outcome,
        "original": result["original"].get("candidates", []),
        "region": {k: area.get(k) for k in ("route", "source_size", "box")},
    }
    body = base64.urlsafe_b64encode(
        json.dumps(data, ensure_ascii=False, separators=(",", ":")).encode()
    ).decode()
    return body + "." + hmac.new(signing_key(), body.encode(), "sha256").hexdigest()


def verified_prediction(receipt, raw):
    if not receipt:
        return None
    if not raw or len(receipt) > 20000:
        raise failure(422, "진단한 사진과 저장할 사진을 확인해 주세요.")
    body, _, sig = receipt.partition(".")
    mac = hmac.new(signing_key(), body.encode(), "sha256").hexdigest()
    if not re.fullmatch(r"[0-9a-f]{64}", sig) or not hmac.compare_digest(mac, sig):
        raise failure(422, "진단 정보를 확인할 수 없어요. 사진을 다시 진단해 주세요.")
    data = json.loads(base64.urlsafe_b64decode(body))
    expected = data.pop("photo")
    if expected != hashlib.sha256(raw).hexdigest():
        raise failure(422, "진단한 사진과 저장할 사진이 달라요.")
    return json.dumps(data, ensure_ascii=False, separators=(",", ":"))


def clean(value, limit, label, required=False):
    value = value.strip()
    if len(value) > limit or (required and not value):
        raise failure(422, f"{label}을 확인해 주세요. 최대 {limit}자예요.")
    return value


def place_for(db, account, farm, unit, alias):
    if (farm, unit) not in selectable_units():
        raise failure(422, "지원 작물 재배가 확인된 시설을 선택해 주세요.")
    pk = str(uuid4())
    alias = clean(alias, 80, "세부 위치")
    db.execute(
        "INSERT INTO places VALUES(?,?,?,?,?) ON CONFLICT(account,farm,unit,alias) DO NOTHING",
        (pk, account, farm, unit, alias),
    )
    return db.execute(
        "SELECT id FROM places WHERE account=? AND farm=? AND unit=? AND alias=?",
        (account, farm, unit, alias),
    ).fetchone()[0]


def describe_place(row):
    if not row["farm"]:
        return row["place_alias"] or "장소 미지정"
    site = FARMS[row["farm"]]
    unit = next((u for u in site["units"] if u["id"] == row["unit"]), None)
    return " · ".join(
        v for v in [site["name"], unit["name"] if unit else "", row["alias"]] if v
    )


class PlaceInput(BaseModel):
    farm: str
    unit: str = ""
    alias: str = Field(default="", max_length=80)


@router.get("/places")
def places(account: int = Depends(owner)):
    matches = selectable_units()
    with database() as db:
        return [
            dict(r) | {"title": describe_place(r)}
            for r in db.execute(
                "SELECT id,farm,unit,alias FROM places WHERE account=? ORDER BY rowid DESC",
                (account,),
            )
            if (r["farm"], r["unit"]) in matches
        ]


@router.post("/places", dependencies=[Depends(check_write)])
def add_place(data: PlaceInput, account: int = Depends(owner)):
    with database() as db:
        return {"id": place_for(db, account, data.farm, data.unit, data.alias)}


LEAF_SELECT = "SELECT l.id,l.account,l.name,l.crop,l.place,l.place_alias,p.farm,p.unit,p.alias FROM leaves l LEFT JOIN places p ON p.id=l.place"


@router.get("/leaves")
def leaves(account: int = Depends(owner)):
    query = """SELECT l.id,l.name,l.crop,l.place,l.place_alias,p.farm,p.unit,p.alias,COUNT(v.id) AS visits,MAX(v.day) AS last_day
        FROM leaves l LEFT JOIN places p ON p.id=l.place JOIN visits v ON v.leaf=l.id
        WHERE l.account=? GROUP BY l.id ORDER BY last_day DESC,MAX(v.created) DESC,l.id"""
    with database() as db:
        return [
            dict(r) | {"location": describe_place(r)}
            for r in db.execute(query, (account,))
        ]


@router.get("/leaves/{leaf_id}")
def leaf(leaf_id: str, account: int = Depends(owner)):
    with database() as db:
        row = db.execute(
            LEAF_SELECT + " WHERE l.id=? AND l.account=?", (leaf_id, account)
        ).fetchone()
        if not row:
            raise failure(404, "관찰 대상을 찾을 수 없어요.")
        visits = db.execute(
            "SELECT id,day,created,memo,media,prediction FROM visits WHERE leaf=? AND account=? ORDER BY day DESC,created DESC,id DESC",
            (leaf_id, account),
        )
        return dict(row) | {
            "location": describe_place(row),
            "entries": [
                dict(r)
                | {
                    "prediction": json.loads(r["prediction"])
                    if r["prediction"]
                    else None
                }
                for r in visits
            ],
        }


@router.get("/visits/{visit_id}/photo")
def photo_for(visit_id: str, account: int = Depends(owner)):
    with database() as db:
        row = db.execute(
            "SELECT photo,media,photo_id FROM visits WHERE id=? AND account=?",
            (visit_id, account),
        ).fetchone()
        if not row:
            raise failure(404, "사진을 찾을 수 없어요.")
        data = row["photo"]
        if data is None and row["photo_id"]:
            saved = db.execute(
                "SELECT data,media FROM photos WHERE id=? AND account=?",
                (row["photo_id"], account),
            ).fetchone()
            if saved:
                data = saved["data"]
                media = saved["media"]
            else:
                media = row["media"]
        else:
            media = row["media"]
        if data is None:
            raise failure(404, "사진을 찾을 수 없어요.")
        return Response(
            content=data,
            media_type=media,
            headers={"X-Content-Type-Options": "nosniff"},
        )


def store_photo(db, account, raw, media):
    photo_id = str(uuid4())
    sha256 = hashlib.sha256(raw).hexdigest()
    db.execute(
        "INSERT INTO photos(id,account,sha256,media,data) VALUES(?,?,?,?,?) "
        "ON CONFLICT(account,sha256) DO NOTHING",
        (photo_id, account, sha256, media, raw),
    )
    return db.execute(
        "SELECT id FROM photos WHERE account=? AND sha256=?",
        (account, sha256),
    ).fetchone()[0]


def remove_unreferenced_photo(db, photo_id, account):
    db.execute(
        """DELETE FROM photos WHERE id=? AND account=?
        AND NOT EXISTS(SELECT 1 FROM visits WHERE photo_id=?)
        AND NOT EXISTS(SELECT 1 FROM diagnoses WHERE photo_id=?)""",
        (photo_id, account, photo_id, photo_id),
    )


@router.get("/diagnoses")
def diagnoses(account: int = Depends(owner)):
    with database() as db:
        rows = db.execute(
            """SELECT d.id,d.created,d.prediction,d.receipt,p.media
            FROM diagnoses d JOIN photos p ON p.id=d.photo_id
            WHERE d.account=? ORDER BY d.created DESC,d.id DESC""",
            (account,),
        )
        return [
            dict(row) | {"prediction": json.loads(row["prediction"])}
            for row in rows
        ]


@router.get("/diagnoses/{diagnosis_id}/photo")
def diagnosis_photo(diagnosis_id: str, account: int = Depends(owner)):
    with database() as db:
        row = db.execute(
            """SELECT p.data,p.media FROM diagnoses d JOIN photos p ON p.id=d.photo_id
            WHERE d.id=? AND d.account=?""",
            (diagnosis_id, account),
        ).fetchone()
        if not row:
            raise failure(404, "진단 사진을 찾을 수 없어요.")
        return Response(
            content=row["data"],
            media_type=row["media"],
            headers={"X-Content-Type-Options": "nosniff"},
        )


@router.post("/diagnoses", dependencies=[Depends(check_write)])
def save_diagnosis(
    request_key: UUID = Form(...),
    receipt: str = Form(...),
    photo: UploadFile = File(...),
    account: int = Depends(owner),
):
    raw = photo.file.read(MAX_BYTES + 1)
    if not raw or len(raw) > MAX_BYTES:
        raise failure(413, "10 MiB 이하의 사진을 선택해 주세요.")
    try:
        decode_photo(raw)
        with Image.open(io.BytesIO(raw), formats=("JPEG", "PNG", "WEBP")) as im:
            media = Image.MIME[im.format]
    except (ValueError, OSError) as exc:
        raise failure(422, "JPG, PNG, WebP 사진과 해상도를 확인해 주세요.") from exc
    prediction = verified_prediction(receipt, raw)
    if prediction is None:
        raise failure(422, "서버가 확인한 진단 결과를 찾을 수 없어요.")
    with database() as db:
        db.execute("BEGIN IMMEDIATE")
        previous = db.execute(
            "SELECT id FROM diagnoses WHERE account=? AND request_key=?",
            (account, str(request_key)),
        ).fetchone()
        if previous:
            return {"id": previous["id"]}
        photo_id = store_photo(db, account, raw, media)
        diagnosis_id = str(uuid4())
        db.execute(
            "INSERT INTO diagnoses VALUES(?,?,?,?,?,?,?)",
            (
                diagnosis_id,
                account,
                photo_id,
                str(request_key),
                int(time.time() * 1000),
                prediction,
                receipt,
            ),
        )
    return {"id": diagnosis_id}


@router.delete("/diagnoses/{diagnosis_id}", dependencies=[Depends(check_write)])
def delete_diagnosis(diagnosis_id: str, account: int = Depends(owner)):
    with database() as db:
        db.execute("BEGIN IMMEDIATE")
        row = db.execute(
            "SELECT photo_id FROM diagnoses WHERE id=? AND account=?",
            (diagnosis_id, account),
        ).fetchone()
        if not row:
            raise failure(404, "진단 기록을 찾을 수 없어요.")
        db.execute(
            "DELETE FROM diagnoses WHERE id=? AND account=?",
            (diagnosis_id, account),
        )
        remove_unreferenced_photo(db, row["photo_id"], account)
    return {"ok": True}


@router.post("/visits", dependencies=[Depends(check_write)])
def write_visit(
    request_key: UUID = Form(...),
    day: date = Form(...),
    memo: str = Form(""),
    leaf_id: str = Form(""),
    place_id: str = Form(""),
    farm: str = Form(""),
    unit: str = Form(""),
    alias: str = Form(""),
    name: str = Form(""),
    crop: str = Form(""),
    place_alias: str = Form(""),
    receipt: str = Form(""),
    photo: UploadFile | None = File(None),
    account: int = Depends(owner),
):
    day_text = observation_day(day)
    memo = clean(memo, 2000, "메모")
    raw = None
    media = None
    if photo is not None:
        raw = photo.file.read(MAX_BYTES + 1)
        if not raw or len(raw) > MAX_BYTES:
            raise failure(413, "10 MiB 이하의 사진을 선택해 주세요.")
        try:
            decode_photo(raw)
            with Image.open(io.BytesIO(raw), formats=("JPEG", "PNG", "WEBP")) as im:
                media = Image.MIME[im.format]
        except (ValueError, OSError) as exc:
            raise failure(422, "JPG, PNG, WebP 사진과 해상도를 확인해 주세요.") from exc
    if not raw and not memo:
        raise failure(422, "사진이나 관찰 메모를 추가해 주세요.")
    prediction = verified_prediction(receipt, raw)
    with database() as db:
        db.execute("BEGIN IMMEDIATE")
        prev = db.execute(
            "SELECT id,leaf FROM visits WHERE account=? AND request_key=?",
            (account, str(request_key)),
        ).fetchone()
        if prev:
            return {"id": prev["id"], "leaf_id": prev["leaf"]}
        if leaf_id:
            if not db.execute(
                LEAF_SELECT + " WHERE l.id=? AND l.account=?", (leaf_id, account)
            ).fetchone():
                raise failure(404, "관찰 대상을 찾을 수 없어요.")
            place_alias = ""
        else:
            if place_id:
                saved_place = db.execute(
                    "SELECT farm,unit FROM places WHERE id=? AND account=?",
                    (place_id, account),
                ).fetchone()
                if not saved_place:
                    raise failure(404, "등록한 장소를 찾을 수 없어요.")
                if (saved_place["farm"], saved_place["unit"]) not in selectable_units():
                    raise failure(422, "새 잎은 지원 작물 재배가 확인된 시설에 등록해 주세요.")
                place_alias = ""
            elif farm or unit:
                place_id = place_for(db, account, farm, unit, alias)
                place_alias = ""
            else:
                place_alias = clean(place_alias, 80, "장소 별명")
            leaf_id = str(uuid4())
            db.execute(
                "INSERT INTO leaves(id,account,place,place_alias,name,crop) VALUES(?,?,?,?,?,?)",
                (
                    leaf_id, account, place_id or None, place_alias,
                    clean(name, 80, "잎 이름", True),
                    clean(crop, 48, "작물 이름"),
                ),
            )
        vid = str(uuid4())
        photo_id = store_photo(db, account, raw, media) if raw else None
        db.execute(
            """INSERT INTO visits
            (id,account,leaf,request_key,day,created,memo,photo,media,prediction,photo_id)
            VALUES(?,?,?,?,?,?,?,?,?,?,?)""",
            (
                vid,
                account,
                leaf_id,
                str(request_key),
                day_text,
                int(time.time() * 1000),
                memo,
                None,
                media,
                prediction,
                photo_id,
            ),
        )
    return {"id": vid, "leaf_id": leaf_id}


@router.patch("/visits/{visit_id}", dependencies=[Depends(check_write)])
def edit_visit(visit_id: str, data: VisitEdit, account: int = Depends(owner)):
    day_text = observation_day(data.day)
    memo = data.memo.strip()
    with database() as db:
        row = db.execute(
            "SELECT media FROM visits WHERE id=? AND account=?", (visit_id, account)
        ).fetchone()
        if not row:
            raise failure(404, "기록을 찾을 수 없어요.")
        if not row["media"] and not memo:
            raise failure(422, "관찰 메모를 입력해 주세요.")
        db.execute(
            "UPDATE visits SET day=?,memo=? WHERE id=? AND account=?",
            (day_text, memo, visit_id, account),
        )
    return {"ok": True}


@router.delete("/visits/{visit_id}", dependencies=[Depends(check_write)])
def delete_visit(visit_id: str, account: int = Depends(owner)):
    with database() as db:
        db.execute("BEGIN IMMEDIATE")
        row = db.execute(
            "SELECT leaf,photo_id FROM visits WHERE id=? AND account=?",
            (visit_id, account),
        ).fetchone()
        if not row:
            raise failure(404, "기록을 찾을 수 없어요.")
        db.execute("DELETE FROM visits WHERE id=? AND account=?", (visit_id, account))
        db.execute(
            "DELETE FROM leaves WHERE id=? AND NOT EXISTS(SELECT 1 FROM visits WHERE leaf=?)",
            (row["leaf"], row["leaf"]),
        )
        if row["photo_id"]:
            remove_unreferenced_photo(db, row["photo_id"], account)
    return {"ok": True}
