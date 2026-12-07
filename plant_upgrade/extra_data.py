"""Import explicitly labelled tomato images as additional training-only examples."""

import csv
import hashlib
from pathlib import Path
import re

from PIL import Image, UnidentifiedImageError


SOURCE = "https://doi.org/10.17632/jttrv2w27r.1"
ALIASES = {
    "yellowleafcurlvirus": "Tomato___Tomato_Yellow_Leaf_Curl_Virus",
    "tomatoyellowleafcurlvirus": "Tomato___Tomato_Yellow_Leaf_Curl_Virus",
    "earlyblight": "Tomato___Early_blight",
    "tomatoearlyblight": "Tomato___Early_blight",
    "lateblight": "Tomato___Late_blight",
    "tomatolateblight": "Tomato___Late_blight",
    "bacterialspot": "Tomato___Bacterial_spot",
    "tomatobacterialspot": "Tomato___Bacterial_spot",
    "healthy": "Tomato___healthy",
    "healthyleaf": "Tomato___healthy",
    "tomatohealthy": "Tomato___healthy",
}
EXTS = {".jpg", ".jpeg", ".png"}


def picture_key(path):
    with Image.open(path) as photo:
        values = list(photo.convert("L").resize((9, 8), Image.Resampling.LANCZOS).getdata())
    key = 0
    for y in range(8):
        for x in range(8):
            index = y * 9 + x
            key = (key << 1) | int(values[index] > values[index + 1])
    return key


def labelled_directory(path, root):
    for folder in path.relative_to(root).parts[:-1][::-1]:
        compact = re.sub(r"[^a-z]", "", folder.casefold())
        if compact in ALIASES:
            return ALIASES[compact]
    return None


def make_extra_manifest(folder, pv, pd, split_file, out):
    """Use extra pictures in training only; exclude similar evaluation views."""
    with split_file.open(encoding="utf-8", newline="") as f:
        split = list(csv.DictReader(f))
    evaluation = [pv / row["path"] for row in split if row["split"] in {"val", "test"}]
    evaluation.extend(p for p in (pd / "TEST").iterdir()
                      if p.is_file() and p.suffix.lower() in EXTS)
    known = {row["label"] for row in split}
    held_out = set()
    comparison = set()
    for path in evaluation:
        try:
            held_out.add(hashlib.sha256(path.read_bytes()).digest())
            comparison.add(picture_key(path))
        except (OSError, UnidentifiedImageError):
            continue

    records = []
    seen = set()
    for path in sorted(folder.rglob("*")):
        if not path.is_file() or path.suffix.lower() not in EXTS:
            continue
        label = labelled_directory(path, folder)
        if label not in known:
            continue
        try:
            digest = hashlib.sha256(path.read_bytes()).digest()
            signature = picture_key(path)
        except (OSError, UnidentifiedImageError):
            continue
        if digest in held_out or digest in seen or any(
            (signature ^ other).bit_count() <= 3 for other in comparison
        ):
            continue
        seen.add(digest)
        records.append({"path": str(path.resolve()), "label": label, "source": SOURCE})
    if not records:
        raise ValueError("추가 데이터의 병명 폴더와 지원 클래스가 연결되는지 확인해 주세요.")
    with out.open("w", encoding="utf-8", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=("path", "label", "source"))
        writer.writeheader()
        writer.writerows(records)
    return len(records)

