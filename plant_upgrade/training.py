"""Train controlled MobileNetV2 experiments on one fixed leaf-level split."""

from collections import Counter
import argparse
import csv
from dataclasses import asdict, dataclass
import hashlib
import json
from pathlib import Path
import statistics
import tempfile
import time

import numpy as np
import tensorflow as tf

from .metrics import display_metrics, performance, weights_from_training


@dataclass(frozen=True)
class Variant:
    size: int = 224
    resize: str = "stretch"
    weighted: bool = False
    tune_layers: int = 30
    extra_field: bool = False


VARIANTS = {
    "baseline": Variant(),
    "D_class_weight": Variant(weighted=True),
    "C_letterbox": Variant(resize="letterbox"),
    "E_resolution_320": Variant(size=320),
    "E_finetune_60": Variant(tune_layers=60),
    "A_extra_field_data": Variant(extra_field=True),
}


def read_split(path):
    with path.open(encoding="utf-8", newline="") as handle:
        rows = list(csv.DictReader(handle))
    labels = sorted({r["label"] for r in rows})
    sets = {split: [r for r in rows if r["split"] == split] for split in ("train", "val", "test")}
    ids = [{r["leaf_id"] for r in sets[k]} for k in sets]
    if any(not rows for rows in sets.values()) or any(
        ids[a] & ids[b] for a, b in ((0, 1), (0, 2), (1, 2))
    ):
        raise ValueError("학습·검증·테스트에 잎 번호가 중복되었거나 사진이 없습니다.")
    return labels, sets


def resize_image(image, size, method):
    image = tf.cast(image, tf.float32)
    if method == "letterbox":
        return tf.image.resize_with_pad(image, size, size)
    if method == "stretch":
        return tf.image.resize(image, (size, size))
    raise ValueError(f"Unknown resize method: {method}")


def image_dataset(rows, repo, labels, variant, batch, *, training=False, seed=42):
    index = {label: i for i, label in enumerate(labels)}
    paths = [str(repo / row["path"]) for row in rows]
    truth = np.array([index[row["label"]] for row in rows], dtype=np.int32)
    ds = tf.data.Dataset.from_tensor_slices((paths, truth))
    if training:
        ds = ds.shuffle(min(len(rows), 10000), seed=seed, reshuffle_each_iteration=True)

    def load(path, label):
        decoded = tf.io.decode_image(tf.io.read_file(path), channels=3, expand_animations=False)
        image = resize_image(decoded, variant.size, variant.resize)
        image.set_shape((variant.size, variant.size, 3))
        return image, label

    return ds.map(load, num_parallel_calls=tf.data.AUTOTUNE).batch(batch).prefetch(tf.data.AUTOTUNE)


def build_model(variant, n_classes):
    L = tf.keras.layers
    shape = (variant.size, variant.size, 3)
    backbone = tf.keras.applications.MobileNetV2(input_shape=shape, weights="imagenet", include_top=False)
    backbone.trainable = False
    augment = tf.keras.Sequential(
        [L.RandomFlip("horizontal"), L.RandomRotation(0.1), L.RandomZoom(0.1)],
        name="train_augmentation",
    )
    inputs = tf.keras.Input(shape=shape, dtype=tf.float32)
    x = L.Rescaling(1 / 127.5, offset=-1)(augment(inputs))
    x = L.GlobalAveragePooling2D()(backbone(x, training=False))
    outputs = L.Dense(n_classes, activation="softmax")(L.Dropout(0.2)(x))
    return tf.keras.Model(inputs, outputs), backbone


def fit_model(model, backbone, training, validation, class_weight, head_epochs, fine_epochs, tune_layers):
    def fit(epochs, rate):
        model.compile(
            optimizer=tf.keras.optimizers.Adam(rate),
            loss="sparse_categorical_crossentropy",
            metrics=["accuracy"],
        )
        callback = tf.keras.callbacks.EarlyStopping(
            monitor="val_loss", patience=2, restore_best_weights=True
        )
        return model.fit(
            training, validation_data=validation, epochs=epochs, class_weight=class_weight,
            callbacks=[callback], verbose=2,
        ).history

    head = fit(head_epochs, 1e-3)
    backbone.trainable = True
    for layer in backbone.layers[:-tune_layers]:
        layer.trainable = False
    fine = fit(fine_epochs, 1e-5)
    return {"head": head, "fine_tune": fine}


def evaluate_model(model, ds, rows, labels):
    probabilities = model.predict(ds, verbose=0)
    order = np.argsort(-probabilities, axis=1, kind="stable")[:, :5]
    truth = [r["label"] for r in rows]
    predicted = [labels[i] for i in order[:, 0]]
    top5 = [[labels[i] for i in group] for group in order]
    stats = performance(truth, predicted, labels, top5)
    scored = [{"path": row["path"], "truth": actual, "predicted": guess,
               "score": float(probabilities[i, order[i, 0]])}
              for i, (row, actual, guess) in enumerate(zip(rows, truth, predicted, strict=True))]
    return stats, scored


def inference_ms(model, dataset):
    image, _ = next(iter(dataset))
    first = image[:1]
    model(first, training=False).numpy()
    observations = []
    for _ in range(10):
        start = time.perf_counter()
        model(first, training=False).numpy()
        observations.append((time.perf_counter() - start) * 1000)
    return statistics.median(observations)


def save_json(path, value):
    contents = json.dumps(value, ensure_ascii=False, indent=2, allow_nan=False) + "\n"
    with tempfile.NamedTemporaryFile("w", dir=path.parent, encoding="utf-8", delete=False) as handle:
        handle.write(contents)
        temporary = Path(handle.name)
    try:
        temporary.replace(path)
    finally:
        temporary.unlink(missing_ok=True)


def upload_ready_metadata(path, labels, variant, name):
    save_json(path, {
        "labels": labels, "size": variant.size, "resize": variant.resize,
        "variant": name, "pixel_input": "RGB 0-255", "output": "softmax",
    })


def run(repo, manifest, out, names, batch=32, seed=42, head_epochs=5, fine_epochs=3,
        extra_train=None, resume=False):
    labels, sets = read_split(manifest)
    out.mkdir(parents=True, exist_ok=True)
    report = {
        "scope": "PlantVillage 공개 잎 번호 확인 표본과 고정 잎 단위 분할",
        "config": {"seed": seed, "batch_size": batch, "head_epochs_max": head_epochs,
                   "fine_tune_epochs_max": fine_epochs},
        "split_counts": {k: len(v) for k, v in sets.items()},
        "classes": labels, "train_counts": dict(Counter(r["label"] for r in sets["train"])),
        "validation": {},
    }
    report["run_spec"] = {
        "split_sha256": hashlib.sha256(manifest.read_bytes()).hexdigest(),
        "extra_sha256": hashlib.sha256(extra_train.read_bytes()).hexdigest() if extra_train else None,
        "variants": {name: asdict(VARIANTS[name]) for name in names},
        "config": report["config"],
    }
    progress_path = out / "experiment_progress.json"
    if resume and progress_path.is_file():
        saved = json.loads(progress_path.read_text(encoding="utf-8"))
        if saved.get("run_spec") != report["run_spec"]:
            raise ValueError("훈련 조건이 바뀌었습니다. 같은 설정을 쓰거나 새 실행 폴더를 선택해 주세요.")
        report["validation"] = saved["validation"]
    weight_map = weights_from_training(labels, [r["label"] for r in sets["train"]])
    extra = []
    if extra_train:
        with extra_train.open(encoding="utf-8", newline="") as handle:
            extra = list(csv.DictReader(handle))
    if "A_extra_field_data" in names and not extra:
        raise ValueError("A 추가 데이터 시험에는 학습용 추가 사진 목록이 필요합니다.")
    report["extra_field_training_count"] = len(extra)
    save_json(out / "class_weights.json", {label: weight_map[i] for i, label in enumerate(labels)})
    for name in names:
        if name in report["validation"] and all(
            (out / filename).is_file()
            for filename in (f"{name}.keras", f"{name}.json", f"{name}_history.json")
        ):
            print(f"{name}: 저장된 학습 결과를 사용합니다.", flush=True)
            continue
        tf.keras.backend.clear_session()
        tf.keras.utils.set_random_seed(seed)
        variant = VARIANTS[name]
        model, backbone = build_model(variant, len(labels))
        training_rows = sets["train"] + extra if variant.extra_field else sets["train"]
        train = image_dataset(training_rows, repo, labels, variant, batch, training=True, seed=seed)
        val = image_dataset(sets["val"], repo, labels, variant, batch)
        print(f"\n{name}: {asdict(variant)}")
        history = fit_model(model, backbone, train, val, weight_map if variant.weighted else None,
                            head_epochs, fine_epochs, variant.tune_layers)
        stats, scored = evaluate_model(model, val, sets["val"], labels)
        stats["median_single_photo_ms"] = inference_ms(model, val)
        stats["display_policy"] = [display_metrics(scored, threshold, guard)
                                   for threshold in (0.50, 0.60, 0.70) for guard in (False, True)]
        report["validation"][name] = {"variant": asdict(variant), "performance": stats}
        temporary_model = out / f"{name}.partial.keras"
        model.save(temporary_model)
        temporary_model.replace(out / f"{name}.keras")
        upload_ready_metadata(out / f"{name}.json", labels, variant, name)
        save_json(out / f"{name}_history.json", history)
        save_json(progress_path, report)
        print(f"검증 Macro F1 {stats['macro_f1']:.4f}")

    # Select with validation scores before accessing held-out test predictions.
    winner = max(names, key=lambda name: report["validation"][name]["performance"]["macro_f1"])
    report["selection"] = {"criterion": "validation Macro F1", "selected": winner}
    report["test"] = {}
    for name in names:
        variant = VARIANTS[name]
        model = tf.keras.models.load_model(out / f"{name}.keras", compile=False)
        test = image_dataset(sets["test"], repo, labels, variant, batch)
        stats, scored = evaluate_model(model, test, sets["test"], labels)
        stats["display_policy"] = [
            display_metrics(scored, 0.60, guard) for guard in (False, True)
        ]
        report["test"][name] = stats
        with (out / f"{name}_test_predictions.csv").open("w", encoding="utf-8-sig", newline="") as handle:
            writer = csv.DictWriter(handle, fieldnames=scored[0].keys())
            writer.writeheader()
            writer.writerows(scored)
    fields = ("top1_error_rate", "macro_f1", "early_to_septoria")
    old = report["test"]["baseline"]
    report["test_delta_from_baseline"] = {}
    for name, candidate in report["test"].items():
        delta = {key: candidate[key] - old[key] for key in fields}
        recalls = [(item["early_blight"] or {}).get("recall") for item in (old, candidate)]
        delta["early_recall"] = recalls[1] - recalls[0] if None not in recalls else None
        report["test_delta_from_baseline"][name] = delta
    save_json(out / "compare.json", report)
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, required=True)
    parser.add_argument("--split", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--variants", nargs="+", choices=tuple(VARIANTS), default=["baseline", "D_class_weight"])
    parser.add_argument("--batch", type=int, default=32)
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--head-epochs", type=int, default=5)
    parser.add_argument("--fine-epochs", type=int, default=3)
    parser.add_argument("--extra-train", type=Path)
    parser.add_argument("--resume", action="store_true")
    args = parser.parse_args()
    if min(args.batch, args.head_epochs, args.fine_epochs) < 1:
        parser.error("배치와 학습 횟수는 1 이상이어야 합니다.")
    order = tuple(dict.fromkeys(("baseline", *args.variants)))
    run(args.repo, args.split, args.out, order, args.batch, args.seed, args.head_epochs,
        args.fine_epochs, args.extra_train, args.resume)


if __name__ == "__main__":
    main()

