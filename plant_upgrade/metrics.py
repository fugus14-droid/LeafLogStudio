"""Measure classification quality and mistakes shown to a user."""

from collections import Counter
from .decision import candidate, crop_of, verdict


EARLY = "Tomato___Early_blight"
SEPTORIA = "Tomato___Septoria_leaf_spot"


def ratio(count, total):
    return count / total if total else None


def performance(truths, guesses, labels, top5=None):
    if not truths or len(truths) != len(guesses):
        raise ValueError("정답과 예측을 같은 수의 사진으로 제공하세요.")
    truth_count = Counter(truths)
    guess_count = Counter(guesses)
    pairs = Counter(zip(truths, guesses, strict=True))
    per_class = {}
    for label in labels:
        hits = pairs[label, label]
        support = truth_count[label]
        predicted = guess_count[label]
        per_class[label] = {
            "support": support, "correct": hits,
            "recall": ratio(hits, support), "precision": ratio(hits, predicted),
            "f1": ratio(2 * hits, support + predicted),
        }
    supported_f1 = [v["f1"] for v in per_class.values() if v["support"]]
    wrong_pairs = [(pair, n) for pair, n in pairs.most_common() if pair[0] != pair[1]]
    wrong = sum(n for _, n in wrong_pairs)
    report = {
        "n": len(truths),
        "crop_accuracy": sum(crop_of(a) == crop_of(b) for a, b in pairs.elements()) / len(truths),
        "correct": len(truths) - wrong,
        "wrong": wrong,
        "top1_accuracy": 1 - wrong / len(truths),
        "top1_error_rate": wrong / len(truths),
        "macro_f1": sum(supported_f1) / len(supported_f1),
        "macro_f1_classes": len(supported_f1),
        "early_blight": per_class.get(EARLY),
        "early_to_septoria": pairs[EARLY, SEPTORIA],
        "confusions_top10": [{"true": a, "predicted": b, "count": n} for (a, b), n in wrong_pairs[:10]],
        "per_class": per_class,
    }
    if top5 is not None:
        report["top5_accuracy"] = sum(
            label in candidates for label, candidates in zip(truths, top5, strict=True)
        ) / len(truths)
    return report


def weights_from_training(labels, train_labels):
    counts = Counter(train_labels)
    if any(counts[label] == 0 for label in labels):
        raise ValueError("학습 세트에 없는 클래스를 확인하세요.")
    # Square-root inverse frequency limits how strongly sparse classes dominate.
    raw = [counts[label] ** -0.5 for label in labels]
    mean = sum(counts[label] * raw[i] for i, label in enumerate(labels)) / len(train_labels)
    return {i: weight / mean for i, weight in enumerate(raw)}


def display_metrics(rows, threshold, use_crop):
    """Crop in this evaluation is explicitly assumed to have been entered correctly."""
    if not rows:
        raise ValueError("평가할 사진이 없습니다.")
    outcomes = Counter()
    for row in rows:
        leading = candidate(row["predicted"], row["score"])
        crop = crop_of(row["truth"]) if use_crop else None
        decision = verdict([leading], threshold, selected_crop=crop)
        if decision["status"] == "held":
            outcomes["held"] += 1
            outcomes[decision["reason"]] += 1
        else:
            outcomes["answered"] += 1
            outcomes["correct" if row["predicted"] == row["truth"] else "wrong"] += 1
    return {
        "threshold": threshold, "known_crop_supplied": use_crop, "n": len(rows),
        "shown": outcomes["answered"], "correct_shown": outcomes["correct"],
        "wrong_shown": outcomes["wrong"], "held": outcomes["held"],
        "crop_holds": outcomes["crop_mismatch"],
        "shown_accuracy": ratio(outcomes["correct"], outcomes["answered"]),
        "wrong_display_rate": outcomes["wrong"] / len(rows),
        "hold_rate": outcomes["held"] / len(rows),
    }

