"""Export measured split, classification, and field results for the Flutter app."""

import argparse
import csv
import json
from pathlib import Path


NAMES = {
    "baseline": "기준 MobileNetV2",
    "C_letterbox": "C · 비율 유지",
    "D_class_weight": "D · 클래스 가중치",
    "E_resolution_320": "E · 320×320 입력",
    "E_finetune_60": "E · 끝 60층 조정",
    "A_extra_field_data": "A · 현장 학습 사진 추가",
}


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8")) if path.is_file() else {}


def write_json(path, report):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(report, ensure_ascii=False, indent=2, allow_nan=False) + "\n", encoding="utf-8")


def summarize(audit_path, run, output, detector_result=None):
    audit = read_json(audit_path)
    counts = audit["grouped_photos"]
    comparison = read_json(run / "compare.json")
    field = read_json(run / "field_compare.json") or read_json(run / "color_field_compare.json")
    report = {
        "split": {
            "classes": audit["compared_classes"],
            "train": counts["train"],
            "validation": counts["val"],
            "test": counts["test"],
            "shared_leaf_ids": audit["grouped_shared_leaf_ids"],
        },
        "test": [],
        "field": [],
    }
    if comparison.get("test"):
        trained = comparison["split_counts"]
        cfg = comparison["config"]
        title = "전체 평가" if trained["train"] == counts["train"] else "단축 평가"
        report["mode"] = "full" if title == "전체 평가" else "short"
        report["schedule"] = (
            f'{title} · 학습 {trained["train"]:,}장 · 검증 {trained["val"]:,}장 · '
            f'테스트 {trained["test"]:,}장 · 에폭 {cfg["head_epochs_max"]}+{cfg["fine_tune_epochs_max"]}'
        )
        report["selected"] = comparison["selection"]["selected"]
        for variant in NAMES:
            if variant not in comparison["test"]:
                continue
            row = comparison["test"][variant]
            early = row.get("early_blight") or {}
            report["test"].append({
                "variant": variant,
                "name": NAMES.get(variant, variant),
                "count": row["n"],
                "wrong": row["wrong"],
                "accuracy": row["top1_accuracy"],
                "error": row["top1_error_rate"],
                "top5_accuracy": row.get("top5_accuracy"),
                "crop_accuracy": row.get("crop_accuracy"),
                "macro_f1": row["macro_f1"],
                "early_recall": early.get("recall"),
                "early_correct": early.get("correct"),
                "early_total": early.get("support"),
                "early_to_septoria": row["early_to_septoria"],
                "median_single_photo_ms": comparison["validation"][variant]["performance"].get("median_single_photo_ms"),
            })
    detection = field or (read_json(detector_result) if detector_result else {})
    if detection:
        method = detection.get("locator", detection.get("scope"))
        trained_detector = read_json(run / "detector_training_plan.json")
        if field and trained_detector:
            size = trained_detector["training_input_size"]
            method = f'YOLO · 단축 {trained_detector["epochs_completed"]}에폭 · 학습 {size}×{size}'
        report["detector"] = {
            "count": detection["n"],
            "matched": detection["first_box_iou_at_least_0.50"],
            "method": method,
        }
        if "localization_rows" in detection:
            report["detector"]["cropped"] = sum(row["route"] == "leaf_crop" for row in detection["localization_rows"])
    for variant, modes in field.get("models", {}).items():
        report["field"].append({
            "variant": variant,
            "name": NAMES.get(variant, variant),
            "count": field["n"],
            "whole_accuracy": modes["original"]["performance"]["top1_accuracy"],
            "leaf_accuracy": modes["automatic"]["performance"]["top1_accuracy"],
            "annotated_accuracy": modes["largest_leaf_box"]["performance"]["top1_accuracy"],
            **modes["changed"],
        })
    write_json(output, report)
    if report["test"]:
        with (run / "test_summary.csv").open("w", newline="", encoding="utf-8-sig") as handle:
            writer = csv.DictWriter(handle, fieldnames=list(report["test"][0]))
            writer.writeheader()
            writer.writerows(report["test"])
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("audit", "run", "out"):
        parser.add_argument(f"--{name}", type=Path, required=True)
    parser.add_argument("--detector-result", type=Path)
    args = parser.parse_args()
    summarize(args.audit, args.run, args.out, args.detector_result)
