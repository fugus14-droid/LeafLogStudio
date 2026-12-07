"""Locate the active classification model and read its original class order."""

import json
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RUN_DIR = Path(os.environ.get("PLANT_RUN_DIR", ROOT / "results"))


def model_assets():
    configured = os.environ.get("PLANT_MODEL")
    if configured:
        model = Path(configured)
        meta = Path(os.environ.get("PLANT_METADATA", str(model.with_suffix(".json"))))
        return model, meta
    summary = RUN_DIR / "compare.json"
    if summary.is_file():
        run = json.loads(summary.read_text(encoding="utf-8"))
        name = run["selection"]["selected"]
        return RUN_DIR / f"{name}.keras", RUN_DIR / f"{name}.json"
    return None


def read_labels(metadata):
    data = json.loads(metadata.read_text(encoding="utf-8"))
    return data if isinstance(data, list) else data["labels"]
