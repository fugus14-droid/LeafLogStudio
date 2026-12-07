"""Train a one-class leaf locator from PlantDoc boxes and use it on new photos."""

import argparse
from collections import defaultdict
import csv
from hashlib import sha256
import json
from pathlib import Path
import shutil

from PIL import Image, UnidentifiedImageError

from .leaf_roi import LeafRegion


def annotations(root, split):
    grouped = defaultdict(list)
    with (root / f"{split.lower()}_labels.csv").open(encoding="utf-8-sig", newline="") as source:
        for row in csv.DictReader(source):
            if row["filename"]:
                grouped[Path(row["filename"]).name].append(row)
    return grouped


def read_boxes(rows, size):
    width, height = size
    boxes = []
    for row in rows:
        try:
            if (int(row["width"]), int(row["height"])) != size:
                continue
            x0, y0, x1, y1 = (int(row[name]) for name in ("xmin", "ymin", "xmax", "ymax"))
        except (TypeError, ValueError):
            continue
        box = max(0, x0), max(0, y0), min(width, x1), min(height, y1)
        if box[2] > box[0] and box[3] > box[1]:
            boxes.append(box)
    return boxes


def prepare_yolo(plantdoc, out):
    out = out.resolve()
    seen = {
        sha256(path.read_bytes()).hexdigest()
        for path in (plantdoc / "TEST").iterdir()
        if path.suffix.lower() in {".jpg", ".jpeg", ".png"} and path.is_file()
    }
    counts = {"train": 0, "val": 0}
    for part in counts:
        for folder in ("images", "labels"):
            (out / folder / part).mkdir(parents=True, exist_ok=True)

    for filename, rows in sorted(annotations(plantdoc, "TRAIN").items()):
        source = plantdoc / "TRAIN" / filename
        if not source.is_file() or source.suffix.lower() not in {".jpg", ".jpeg", ".png"}:
            continue
        checksum = sha256(source.read_bytes()).hexdigest()
        if checksum in seen:
            continue
        try:
            with Image.open(source) as photo:
                width, height = photo.size
                boxes = read_boxes(rows, photo.size)
        except (OSError, UnidentifiedImageError):
            continue
        if not boxes:
            continue
        seen.add(checksum)
        part = "val" if int(checksum[:8], 16) % 100 < 15 else "train"
        output = out / "images" / part / (checksum + source.suffix.lower())
        if not output.exists():
            shutil.copyfile(source, output)
        lines = []
        for left, top, right, bottom in boxes:
            values = (
                (left + right) / (2 * width), (top + bottom) / (2 * height),
                (right - left) / width, (bottom - top) / height,
            )
            lines.append("0 " + " ".join(f"{value:.7f}" for value in values))
        (out / "labels" / part / f"{checksum}.txt").write_text(
            "\n".join(lines) + "\n", encoding="ascii"
        )
        counts[part] += 1
    if min(counts.values()) == 0:
        raise ValueError("PlantDoc TRAIN의 사진과 잎 위치 라벨을 확인하세요.")
    yaml = out / "leaf.yaml"
    yaml.write_text(json.dumps({"path": out.as_posix(), "train": "images/train",
                               "val": "images/val", "names": {0: "leaf"}}, indent=2),
                    encoding="utf-8")
    print("잎 위치 학습 사진", counts)
    return yaml


def train_locator(plantdoc, run_dir, *, epochs=20, batch=8):
    import torch
    from ultralytics import YOLO

    run_dir = run_dir.resolve()
    run_dir.mkdir(parents=True, exist_ok=True)
    detector = YOLO("yolo11n.pt")
    # Recoverable source for the train/validation manifest and model logs.
    config = prepare_yolo(plantdoc, run_dir / "leaf_dataset")
    detector.train(
        data=str(config), project=str(run_dir / "detector_runs"), name="leaf",
        epochs=epochs, imgsz=640, batch=batch, seed=42, workers=2,
        device=0 if torch.cuda.is_available() else "cpu",
    )
    checkpoint = run_dir / "leaf_detector.pt"
    shutil.copyfile(Path(detector.trainer.best), checkpoint)
    return checkpoint


class LearnedLeafLocator:
    def __init__(self, weights):
        from ultralytics import YOLO
        self.detector = YOLO(str(Path(weights)))

    def __call__(self, photo, limit=3):
        width, height = photo.size
        first = self.detector.predict(photo.convert("RGB"), imgsz=640, conf=0.25,
                                      max_det=max(8, limit), verbose=False)[0]
        result = []
        for corners, confidence in zip(first.boxes.xyxy.cpu().tolist(),
                                       first.boxes.conf.cpu().tolist(), strict=True):
            x0, y0, x1, y1 = corners
            pad = 0.045 * max(x1 - x0, y1 - y0)
            box = (max(0, int(x0 - pad)), max(0, int(y0 - pad)),
                   min(width, round(x1 + pad)), min(height, round(y1 + pad)))
            if min(box[2] - box[0], box[3] - box[1]) >= 16:
                result.append(LeafRegion(box, float(confidence)))
        return sorted(result, key=lambda region: region.score, reverse=True)[:limit]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--plantdoc", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--epochs", type=int, default=20)
    parser.add_argument("--batch", type=int, default=8)
    args = parser.parse_args()
    print(train_locator(args.plantdoc, args.out, epochs=args.epochs, batch=args.batch))

