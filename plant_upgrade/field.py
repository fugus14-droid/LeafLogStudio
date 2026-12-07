"""Compare original and annotated-leaf photos on PlantDoc's tomato test subset."""

from collections import defaultdict
import argparse
import csv
import hashlib
import json
from pathlib import Path

import numpy as np
from PIL import Image
import tensorflow as tf

from .learned_leaf import LearnedLeafLocator
from .leaf_roi import box_iou, locate_leaves
from .metrics import display_metrics, performance
from .photo_route import analysis_input
from .training import read_split, resize_image, save_json


TOMATO_LABELS = {
    "tomato early blight leaf": "Tomato___Early_blight",
    "tomato septoria leaf spot": "Tomato___Septoria_leaf_spot",
    "tomato leaf": "Tomato___healthy",
    "tomato leaf bacterial spot": "Tomato___Bacterial_spot",
    "tomato leaf late blight": "Tomato___Late_blight",
    "tomato leaf yellow virus": "Tomato___Tomato_Yellow_Leaf_Curl_Virus",
    "tomato mold leaf": "Tomato___Leaf_Mold",
}


def digest(path):
    return hashlib.sha256(path.read_bytes()).digest()


def read_field(plantdoc, expected_labels, seen):
    by_photo = defaultdict(list)
    with (plantdoc / "test_labels.csv").open(encoding="utf-8-sig", newline="") as handle:
        for row in csv.DictReader(handle):
            by_photo[row["filename"]].append(row)
    for name, annotations in sorted(by_photo.items()):
        classes = {row["class"].strip().lower() for row in annotations}
        if len(classes) != 1:
            continue
        label = TOMATO_LABELS.get(next(iter(classes)))
        photo = plantdoc / "TEST" / Path(name).name
        if label not in expected_labels or not photo.is_file():
            continue
        checksum = digest(photo)
        if checksum in seen:
            continue
        seen.add(checksum)
        with Image.open(photo) as opened:
            image = opened.convert("RGB")
        width, height = image.size
        boxes = []
        for row in annotations:
            try:
                left, top, right, bottom = (int(row[key]) for key in ("xmin", "ymin", "xmax", "ymax"))
                dimensions = int(row["width"]), int(row["height"])
            except (ValueError, TypeError):
                continue
            if dimensions != image.size:
                continue
            left, top, right, bottom = max(0, left), max(0, top), min(width, right), min(height, bottom)
            if right > left and bottom > top:
                boxes.append((left, top, right, bottom))
        if boxes:
            area = lambda box: (box[2] - box[0]) * (box[3] - box[1])
            crop = max(boxes, key=area)
            yield name, label, image, crop, boxes


def field_test(model_dir, plantdoc, plantvillage, split, out, leaf_weights=None):
    for gpu in tf.config.list_physical_devices("GPU"):
        tf.config.experimental.set_memory_growth(gpu, True)
    run = json.loads((model_dir / "compare.json").read_text(encoding="utf-8"))
    labels, sets = read_split(split)
    # Exclude identical file bytes present in any part of the PlantVillage trial.
    seen = {digest(plantvillage / row["path"]) for group in sets.values() for row in group}
    examples = list(read_field(plantdoc, set(labels), seen))
    if not examples:
        raise ValueError("PlantDoc TEST에서 라벨과 잎 상자가 연결된 토마토 사진이 없습니다.")
    detector = LearnedLeafLocator(leaf_weights) if leaf_weights else locate_leaves
    routed = []
    for name, label, photo, annotated, boxes in examples:
        alternate, region, mode = analysis_input(photo, detector)
        iou = max(box_iou(region.box, box) for box in boxes) if region else 0.0
        routed.append({
            "path": name, "truth": label, "original": photo, "automatic": alternate,
            "largest_leaf_box": photo.crop(annotated), "route": mode,
            "auto_box": list(region.box) if region else None, "iou": iou,
        })
    result = {
        "scope": "PlantDoc TEST의 단일 토마토 라벨 사진, 동일 바이트 제외",
        "locator": "PlantDoc TRAIN YOLO" if leaf_weights else "색상·모양 시제품",
        "automatic_input": "검출한 잎을 확대하고, 근접 사진과 검출 실패에는 원본을 사용",
        "n": len(routed), "models": {},
        "first_box_iou_at_least_0.50": sum(r["iou"] >= 0.5 for r in routed),
        "localization_rows": [
            {k: r[k] for k in ("path", "truth", "auto_box", "route", "iou")} for r in routed
        ],
    }
    field_models = ["baseline", run["selection"]["selected"]]
    if "A_extra_field_data" in run["test"]:
        field_models.append("A_extra_field_data")
    for name in dict.fromkeys(field_models):
        model = tf.keras.models.load_model(model_dir / f"{name}.keras", compile=False)
        info = json.loads((model_dir / f"{name}.json").read_text(encoding="utf-8"))
        by_mode = {}
        model_labels = info["labels"]
        label_ids = {label: index for index, label in enumerate(model_labels)}
        for kind in ("original", "automatic", "largest_leaf_box"):
            rows = []
            for i in range(0, len(routed), 16):
                part = routed[i:i + 16]
                pixels = tf.stack([resize_image(np.asarray(r[kind]), info["size"], info["resize"])
                                   for r in part])
                scores = model(pixels, training=False).numpy()
                for row, probabilities in zip(part, scores, strict=True):
                    order = np.argsort(-probabilities, kind="stable")[:5]
                    rows.append({
                        "path": row["path"], "truth": row["truth"], "route": row["route"],
                        "predicted": model_labels[order[0]], "score": float(probabilities[order[0]]),
                        "true_label_score": float(probabilities[label_ids[row["truth"]]]),
                        "top5": [model_labels[j] for j in order],
                    })
            stats = performance([row["truth"] for row in rows], [row["predicted"] for row in rows],
                                model_labels, [row["top5"] for row in rows])
            by_mode[kind] = {"performance": stats,
                             "display_policy": [display_metrics(rows, t, False) for t in (0.50, 0.60, 0.70)],
                             "rows": rows}
        pairs = list(zip(by_mode["original"]["rows"], by_mode["automatic"]["rows"], strict=True))
        result["models"][name] = {
            **by_mode,
            "paired_predictions": [{
                "path": raw["path"], "truth": raw["truth"], "route": leaf["route"],
                "whole_first": raw["predicted"], "leaf_first": leaf["predicted"],
                "whole_truth_score": raw["true_label_score"], "leaf_truth_score": leaf["true_label_score"],
                "truth_score_change": leaf["true_label_score"] - raw["true_label_score"],
            } for raw, leaf in pairs],
            "changed": {
                "wrong_to_correct": sum(
                    raw["truth"] != raw["predicted"] and crop["truth"] == crop["predicted"]
                    for raw, crop in pairs
                ),
                "correct_to_wrong": sum(
                    raw["truth"] == raw["predicted"] and crop["truth"] != crop["predicted"]
                    for raw, crop in pairs
                ),
            },
        }
    save_json(out, result)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for field in ("models", "plantdoc", "plantvillage", "split", "out"):
        parser.add_argument(f"--{field}", type=Path, required=True)
    parser.add_argument("--leaf-weights", type=Path)
    args = parser.parse_args()
    field_test(args.models, args.plantdoc, args.plantvillage, args.split, args.out, args.leaf_weights)

