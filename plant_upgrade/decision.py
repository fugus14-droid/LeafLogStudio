"""Decide whether the leading candidate can be shown as a diagnosis."""

import json
import re
from math import isfinite
from pathlib import Path

DEFAULT_THRESHOLD = 0.80

CROPS_KO = {
    "Apple": "사과", "Blueberry": "블루베리", "Cherry_(including_sour)": "체리",
    "Corn_(maize)": "옥수수", "Grape": "포도", "Orange": "감귤", "Peach": "복숭아",
    "Pepper,_bell": "피망", "Potato": "감자", "Raspberry": "라즈베리", "Soybean": "콩",
    "Squash": "호박", "Strawberry": "딸기", "Tomato": "토마토",
}


def guide_key(label):
    # PlantVillage labels may use a space and the original Gradio guide an underscore.
    return re.sub(r"[^a-z0-9]", "", label.lower())


with Path(__file__).with_name("disease_guides.json").open(encoding="utf-8") as source:
    GUIDES = {guide_key(label): guide for label, guide in json.load(source).items()}

REASON_TEXT = {
    "crop_mismatch": "선택한 작물과 첫 후보의 작물이 달라요. 작물을 확인한 뒤 잎 한 장이 잘 보이도록 다시 찍어 주세요.",
    "low_score": "첫 후보 점수가 낮아요. 밝은 곳에서 대상 잎 한 장을 가까이 찍어 주세요.",
    "shown": "첫 후보를 확인했어요. 사진과 실제 증상을 함께 비교해 주세요.",
}


def crop_of(label):
    return label.split("___", 1)[0]


def display_name(label):
    crop, _, condition = label.partition("___")
    if condition.lower() == "healthy":
        return f"{CROPS_KO.get(crop, crop)} 정상"
    guide = GUIDES.get(guide_key(label))
    return guide["name_ko"] if guide else f"{CROPS_KO.get(crop, crop)} {condition.replace('_', ' ')}".strip()


def care_guide(decision):
    if decision["status"] != "shown" or not decision["first"]:
        return None
    label = decision["first"]["label"]
    if label.partition("___")[2].lower() == "healthy":
        return {"kind": "healthy", "label": label, "name_ko": display_name(label),
                "message": "사진에서 정상 잎과 비슷한 특징이 보였어요. 실제 잎에 새 반점이나 변색이 생기는지 살펴보세요."}
    guide = GUIDES.get(guide_key(label))
    if guide is None:
        return {"kind": "unlisted", "label": label, "name_ko": display_name(label),
                "message": "이 후보의 상세 안내는 아직 준비되지 않았어요."}
    return {"kind": "disease", "label": label, **guide}


def candidate(label, score):
    return {"label": label, "name": display_name(label), "score": float(score)}


def rank(labels, probabilities, limit=3, selected_crop=None):
    scores = [float(value) for value in probabilities]
    if len(scores) != len(labels) or not scores or any(
        not isfinite(x) or x < 0 or x > 1 for x in scores
    ):
        raise ValueError("클래스 이름과 모델 점수를 확인하세요.")
    if selected_crop:
        indices = list(range(len(scores)))
        indices.sort(
            key=lambda index: (
                crop_of(labels[index]) != selected_crop,
                -scores[index],
            )
        )
    else:
        indices = sorted(range(len(scores)), key=scores.__getitem__, reverse=True)
    order = indices[:limit]
    return [candidate(labels[i], scores[i]) for i in order]


def verdict(candidates, threshold=DEFAULT_THRESHOLD, selected_crop=None):
    if not candidates or not 0 <= threshold <= 1:
        raise ValueError("예측 후보와 보류 기준을 확인하세요.")
    leading = candidates[0]
    reason = "shown"
    if selected_crop and crop_of(leading["label"]) != selected_crop:
        reason = "crop_mismatch"
    elif leading["score"] < threshold:
        reason = "low_score"
    return {
        "status": "shown" if reason == "shown" else "held",
        "reason": reason,
        "message": REASON_TEXT[reason],
        "first": leading if reason == "shown" else None,
        "candidates": candidates,
        "threshold": threshold,
    }

