"""Account and photo persistence checks using a temporary database and the bundled photos."""

from datetime import date, timedelta
from contextlib import closing
import json
import os
from pathlib import Path
import secrets
import sqlite3
import tempfile
import unittest
from unittest.mock import patch
from uuid import uuid4

from fastapi.testclient import TestClient

from plant_upgrade.api import app
from plant_upgrade.decision import rank, verdict
from plant_upgrade.journal import prediction_receipt

BASE = "/api/journal/"
DEMO = Path(__file__).resolve().parents[1] / "demo"


class JournalTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        env = patch.dict(
            os.environ, LEAF_JOURNAL_DB=str(Path(self.temp.name) / "journal.db")
        )
        env.start()
        self.addCleanup(env.stop)
        self.user = self.client()
        self.credentials = {
            "email": "grower@example.test",
            "password": secrets.token_urlsafe(24),
        }
        self.today = date.today().isoformat()
        self.yesterday = (date.today() - timedelta(days=1)).isoformat()

    def client(self):
        c = TestClient(
            app, base_url="http://localhost", headers={"X-Leaf-Journal": "1"}
        )
        self.addCleanup(c.close)
        return c

    def register(self):
        response = self.user.post(BASE + "register", json=self.credentials)
        self.assertEqual(201, response.status_code, response.text)
        self.assertIn("HttpOnly", response.headers["set-cookie"])
        self.assertIn("no-store", response.headers["cache-control"])

    def test_selected_crop_is_prioritized_without_faking_other_scores(self):
        labels = [
            "Apple___healthy",
            "Strawberry___healthy",
            "Strawberry___Leaf_scorch",
        ]
        candidates = rank(
            labels,
            [0.82, 0.55, 0.48],
            selected_crop="Strawberry",
        )
        self.assertEqual("Strawberry___healthy", candidates[0]["label"])
        decision = verdict(candidates, selected_crop="Strawberry")
        self.assertEqual("low_score", decision["reason"])
        self.assertEqual(0.55, candidates[0]["score"])

    def upload(self, client, data, name="strawberry_healthy.jpg"):
        image = (DEMO / name).read_bytes()
        return client.post(
            BASE + "visits", data=data, files={"photo": (name, image, "image/jpeg")}
        )

    def test_farms_and_catalog(self):
        farms = self.user.get(BASE + "farms").json()["farms"]
        self.assertEqual(["campus"], [f["id"] for f in farms])
        self.assertEqual(1, len(farms[0]["units"]))
        smart = next(u for u in farms[0]["units"] if u["code"] == "가-DPH 19")
        self.assertIn("딸기", smart["note"])
        self.assertEqual(["딸기"], smart["supported_crops"])
        catalog = self.user.get(BASE + "catalog").json()
        self.assertEqual(30, len(catalog))
        self.assertEqual(12, len({i["crop"] for i in catalog}))
        strawberry = next(i for i in catalog if i["label"] == "Strawberry___Leaf_scorch")
        self.assertEqual("assets/catalog/20.jpg", strawberry["photo_asset"])
        self.assertIn("PlantVillage", strawberry["photo_attribution"])
        self.assertTrue(strawberry["photo_source_url"].startswith("https://"))

    def test_only_documented_facilities_can_be_registered(self):
        self.register()
        for farm, unit in [
            ("campus", ""),  # The campus alone is not a specific facility.
            ("campus", "3adba34f718f0a"),  # Farm equipment storage.
            ("campus", "55b77d11ff8ee8"),  # Garden with no crop identified.
            ("naju", "20280dae7247a3"),  # Wild grape has no exact model entry.
        ]:
            self.assertEqual(
                422,
                self.user.post(
                    BASE + "places", json={"farm": farm, "unit": unit}
                ).status_code,
            )
            form = {
                "farm": farm,
                "unit": unit,
                "name": "잎",
                "memo": "관찰",
                "day": self.today,
                "request_key": str(uuid4()),
            }
            self.assertEqual(
                422, self.user.post(BASE + "visits", data=form).status_code
            )
        self.assertEqual([], self.user.get(BASE + "places").json())

    def test_previous_journal_stays_readable_when_a_crop_leaves_the_model(self):
        self.register()
        unit = self.user.get(BASE + "farms").json()["farms"][0]["units"][0]["id"]
        place = self.user.post(
            BASE + "places", json={"farm": "campus", "unit": unit}
        ).json()["id"]
        fields = {
            "place_id": place,
            "name": "이전에 등록한 잎",
            "memo": "첫 기록",
            "day": self.yesterday,
            "request_key": str(uuid4()),
        }
        original = self.user.post(BASE + "visits", data=fields)
        self.assertEqual(200, original.status_code, original.text)
        leaf_id = original.json()["leaf_id"]

        meta = Path(self.temp.name) / "other.json"
        meta.write_text(json.dumps({"labels": ["Tomato___healthy"]}), encoding="utf-8")
        weights = DEMO.parent / "results" / "D_class_weight.keras"
        with patch.dict(os.environ, PLANT_MODEL=str(weights), PLANT_METADATA=str(meta)):
            self.assertEqual([], self.user.get(BASE + "farms").json()["farms"])
            self.assertEqual([], self.user.get(BASE + "places").json())
            self.assertEqual(
                422,
                self.user.post(
                    BASE + "visits", data=dict(fields, request_key=str(uuid4()))
                ).status_code,
            )
            self.assertIn(
                "스마트팜시설",
                self.user.get(BASE + "leaves/" + leaf_id).json()["location"],
            )
            follow_up = {
                "leaf_id": leaf_id,
                "memo": "새 관찰",
                "day": self.today,
                "request_key": str(uuid4()),
            }
            self.assertEqual(
                200, self.user.post(BASE + "visits", data=follow_up).status_code
            )
            self.assertEqual(
                2, len(self.user.get(BASE + "leaves/" + leaf_id).json()["entries"])
            )

    def test_two_dates_relogin_and_private_photos(self):
        self.register()
        farm = self.user.get(BASE + "farms").json()["farms"][0]
        unit = next(u for u in farm["units"] if "딸기" in u["note"])
        place = self.user.post(
            BASE + "places",
            json={"farm": "campus", "unit": unit["id"], "alias": "입구 3번 줄"},
        ).json()
        first = {
            "request_key": str(uuid4()),
            "day": self.yesterday,
            "name": "딸기 3번 잎",
            "place_id": place["id"],
            "crop": "딸기",
            "memo": "첫 관찰",
        }
        first_response = self.upload(self.user, first)
        self.assertEqual(200, first_response.status_code, first_response.text)
        one = first_response.json()
        self.assertEqual(one, self.upload(self.user, first).json())
        path = BASE + "visits/" + one["id"] + "/photo"
        self.assertEqual(
            (DEMO / "strawberry_healthy.jpg").read_bytes(), self.user.get(path).content
        )
        self.assertEqual(200, self.user.post(BASE + "logout").status_code)
        self.assertEqual(401, self.user.get(path).status_code)

        returning = self.client()
        self.assertEqual(
            200, returning.post(BASE + "login", json=self.credentials).status_code
        )
        self.assertEqual(
            [one["leaf_id"]], [l["id"] for l in returning.get(BASE + "leaves").json()]
        )
        other = self.client()
        self.assertEqual(
            201,
            other.post(
                BASE + "register",
                json=dict(self.credentials, email="other@example.test"),
            ).status_code,
        )
        self.assertEqual([], other.get(BASE + "leaves").json())
        self.assertEqual(404, other.get(path).status_code)
        self.assertEqual(404, other.get(BASE + "leaves/" + one["leaf_id"]).status_code)
        second = self.upload(
            returning,
            {
                "request_key": str(uuid4()),
                "day": self.today,
                "leaf_id": one["leaf_id"],
                "memo": "두 번째 관찰",
            },
            "strawberry_leaf_scorch.jpg",
        ).json()
        self.assertEqual(one["leaf_id"], second["leaf_id"])
        detail = BASE + "leaves/" + one["leaf_id"]
        self.assertEqual(
            [self.today, self.yesterday],
            [v["day"] for v in returning.get(detail).json()["entries"]],
        )
        self.assertEqual(
            200,
            returning.patch(
                BASE + "visits/" + one["id"],
                json={"day": self.yesterday, "memo": "아랫잎 관찰"},
            ).status_code,
        )
        self.assertEqual(404, other.delete(BASE + "visits/" + one["id"]).status_code)
        self.assertEqual(
            200, returning.delete(BASE + "visits/" + second["id"]).status_code
        )
        self.assertEqual(
            "아랫잎 관찰", returning.get(detail).json()["entries"][0]["memo"]
        )
        self.assertEqual(
            200, returning.delete(BASE + "visits/" + one["id"]).status_code
        )
        self.assertEqual([], returning.get(BASE + "leaves").json())

    def test_place_can_be_skipped_and_same_leaf_keeps_both_photos(self):
        self.register()
        first = self.upload(
            self.user,
            {
                "request_key": str(uuid4()),
                "day": self.yesterday,
                "name": "장소 없는 딸기 잎",
                "memo": "첫 사진",
            },
        )
        self.assertEqual(200, first.status_code, first.text)
        leaf_id = first.json()["leaf_id"]
        detail = self.user.get(BASE + "leaves/" + leaf_id).json()
        self.assertEqual("장소 미지정", detail["location"])
        self.assertEqual([], self.user.get(BASE + "places").json())

        second = self.upload(
            self.user,
            {
                "request_key": str(uuid4()),
                "day": self.today,
                "leaf_id": leaf_id,
                "memo": "두 번째 사진",
            },
            "strawberry_leaf_scorch.jpg",
        )
        self.assertEqual(200, second.status_code, second.text)
        entries = self.user.get(BASE + "leaves/" + leaf_id).json()["entries"]
        self.assertEqual([self.today, self.yesterday], [v["day"] for v in entries])
        for entry in entries:
            response = self.user.get(BASE + "visits/" + entry["id"] + "/photo")
            self.assertEqual(200, response.status_code)

    def test_member_diagnosis_is_distinct_and_shares_photo_with_journal(self):
        self.register()
        image = (DEMO / "strawberry_healthy.jpg").read_bytes()
        result = {
            "variant": "test-fixture",
            "guarded": {
                "status": "shown",
                "reason": None,
                "message": None,
                "first": {"label": "Strawberry___healthy", "score": 0.8},
                "candidates": [{"label": "Strawberry___healthy", "score": 0.8}],
            },
            "original": {"candidates": []},
            "localization": {"route": "whole_closeup", "source_size": [300, 250]},
        }
        receipt = prediction_receipt(image, result)
        key = str(uuid4())
        fields = {"request_key": key, "receipt": receipt}
        saved = self.user.post(
            BASE + "diagnoses",
            data=fields,
            files={"photo": ("leaf.jpg", image, "image/jpeg")},
        )
        self.assertEqual(200, saved.status_code, saved.text)
        duplicate = self.user.post(
            BASE + "diagnoses",
            data=fields,
            files={"photo": ("leaf.jpg", image, "image/jpeg")},
        )
        self.assertEqual(saved.json(), duplicate.json())
        history = self.user.get(BASE + "diagnoses")
        self.assertEqual(200, history.status_code)
        self.assertEqual(1, len(history.json()))
        diagnosis_id = saved.json()["id"]
        photo_path = BASE + f"diagnoses/{diagnosis_id}/photo"
        self.assertEqual(image, self.user.get(photo_path).content)

        visit = self.upload(
            self.user,
            {
                "request_key": str(uuid4()),
                "day": self.today,
                "name": "같은 진단 사진",
                "memo": "관찰",
                "receipt": receipt,
            },
        )
        self.assertEqual(200, visit.status_code, visit.text)
        with closing(sqlite3.connect(Path(self.temp.name) / "journal.db")) as db, db:
            self.assertEqual(1, db.execute("SELECT COUNT(*) FROM photos").fetchone()[0])
            self.assertEqual(1, db.execute("SELECT COUNT(*) FROM diagnoses").fetchone()[0])
        self.assertEqual(
            image,
            self.user.get(
                BASE + f"visits/{visit.json()['id']}/photo"
            ).content,
        )

    def test_v1_database_migration_preserves_existing_leaf_and_visit(self):
        path = Path(self.temp.name) / "journal.db"
        account, place, leaf_id, visit_id = 1, "place-v1", "leaf-v1", "visit-v1"
        with closing(sqlite3.connect(path)) as db, db:
            db.executescript(
                """
                CREATE TABLE accounts(id INTEGER PRIMARY KEY, email TEXT NOT NULL UNIQUE, salt BLOB NOT NULL, password_hash BLOB NOT NULL);
                CREATE TABLE places(id TEXT PRIMARY KEY, account INTEGER NOT NULL REFERENCES accounts(id), farm TEXT NOT NULL, unit TEXT NOT NULL, alias TEXT NOT NULL, UNIQUE(account,farm,unit,alias));
                CREATE TABLE leaves(id TEXT PRIMARY KEY, place TEXT NOT NULL REFERENCES places(id), name TEXT NOT NULL, crop TEXT NOT NULL);
                CREATE TABLE visits(id TEXT PRIMARY KEY, account INTEGER NOT NULL REFERENCES accounts(id), leaf TEXT NOT NULL REFERENCES leaves(id), request_key TEXT NOT NULL, day TEXT NOT NULL, created INTEGER NOT NULL, memo TEXT NOT NULL, photo BLOB, media TEXT, prediction TEXT, UNIQUE(account,request_key));
                PRAGMA user_version=1;
                """
            )
            db.execute(
                "INSERT INTO accounts VALUES(?,?,?,?)",
                (account, "old@example.test", b"salt", b"hash"),
            )
            db.execute(
                "INSERT INTO places VALUES(?,?,?,?,?)",
                (place, account, "campus", "unit", ""),
            )
            db.execute(
                "INSERT INTO leaves VALUES(?,?,?,?)",
                (leaf_id, place, "기존 잎", "딸기"),
            )
            db.execute(
                "INSERT INTO visits VALUES(?,?,?,?,?,?,?,?,?,?)",
                (
                    visit_id,
                    account,
                    leaf_id,
                    str(uuid4()),
                    self.yesterday,
                    1,
                    "기존 메모",
                    None,
                    None,
                    None,
                ),
            )

        from plant_upgrade.journal import database

        with database() as db:
            old = db.execute(
                "SELECT l.id,l.name,l.crop,l.place,p.account "
                "FROM leaves l JOIN places p ON p.id=l.place WHERE l.id=?",
                (leaf_id,),
            ).fetchone()
            self.assertEqual(
                (leaf_id, "기존 잎", "딸기", place, account), tuple(old)
            )
            self.assertEqual(visit_id, db.execute("SELECT id FROM visits").fetchone()[0])
            self.assertEqual(2, db.execute("PRAGMA user_version").fetchone()[0])
            db.execute(
                "INSERT INTO leaves(id,account,place,place_alias,name,crop) "
                "VALUES(?,?,?,?,?,?)",
                ("new-leaf", account, None, "", "새 잎", "딸기"),
            )
            self.assertEqual([], db.execute("PRAGMA foreign_key_check").fetchall())

    def test_date_place_and_signed_result(self):
        self.register()
        self.assertEqual(
            422,
            self.user.post(BASE + "places", json={"farm": "outside-jnu"}).status_code,
        )
        self.assertEqual(
            422,
            self.user.post(
                BASE + "places", json={"farm": "naju", "unit": "unknown"}
            ).status_code,
        )
        fields = {
            "day": self.today,
            "name": "관찰 잎",
            "farm": "campus",
            "unit": "5185e97f71851b",
            "request_key": str(uuid4()),
        }
        self.assertEqual(422, self.user.post(BASE + "visits", data=fields).status_code)
        result = {
            "variant": "test-fixture",
            "guarded": {
                "status": "held",
                "reason": "low_confidence",
                "message": "보류",
            },
            "original": {"candidates": []},
            "localization": {
                "route": "leaf_crop",
                "source_size": [300, 250],
                "box": [5, 10, 90, 100],
            },
        }
        fields["receipt"] = prediction_receipt(
            (DEMO / "strawberry_healthy.jpg").read_bytes(), result
        )
        self.assertEqual(
            422,
            self.upload(self.user, fields, "strawberry_leaf_scorch.jpg").status_code,
        )
        visit = self.upload(self.user, fields).json()
        saved = self.user.get(BASE + "leaves/" + visit["leaf_id"]).json()["entries"][0][
            "prediction"
        ]
        self.assertEqual("held", saved["guarded"]["status"])
        self.assertEqual([5, 10, 90, 100], saved["region"]["box"])

    def test_credentials_and_private_reads(self):
        self.assertEqual(401, self.user.get(BASE + "leaves").status_code)
        self.assertEqual(
            422,
            self.user.post(
                BASE + "register", json=dict(self.credentials, password="short")
            ).status_code,
        )
        self.register()
        self.assertEqual(
            409, self.user.post(BASE + "register", json=self.credentials).status_code
        )
        response = self.client().post(
            BASE + "login", json=dict(self.credentials, password="wrong")
        )
        self.assertEqual(401, response.status_code)
        blocked = self.user.post(
            BASE + "places", json={"farm": "campus"}, headers={"X-Leaf-Journal": "0"}
        )
        self.assertEqual(403, blocked.status_code)
