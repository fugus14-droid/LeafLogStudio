"""Replay the two recorded Gradio predictions through both display rules."""

from pathlib import Path
import argparse
import csv
import json

from .decision import candidate, care_guide, crop_of, verdict
from .metrics import display_metrics


def write_replay(cases_source, out):
    cases = json.loads(cases_source.read_text(encoding="utf-8"))
    rows = [{"truth": c["truth"], "predicted": c["candidates"][0]["label"],
             "score": c["candidates"][0]["score"]} for c in cases]
    table = [display_metrics(rows, threshold, guard)
             for threshold in (0.50, 0.60, 0.70) for guard in (False, True)]
    examples = []
    for case in cases:
        ranked = [candidate(c["label"], c["score"]) for c in case["candidates"]]
        guarded = verdict(ranked, selected_crop=crop_of(case["truth"]))
        examples.append({
            **case, "candidates": ranked,
            "original": verdict(ranked, 0.60),
            "guarded": guarded, "guide": care_guide(guarded),
        })
    out.mkdir(parents=True, exist_ok=True)
    summary = {
        "scope": "기존 Gradio 화면 두 건의 표시값을 재적용한 시연 시험",
        "score_precision": "화면에 표시된 정수 퍼센트",
        "changes": "모델 점수와 후보 순서를 고정하고 결과 표시 규칙만 변경",
        "conditions": table,
        "examples": examples,
    }
    (out / "replay_results.json").write_text(
        json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    with (out / "replay_metrics.csv").open("w", encoding="utf-8-sig", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=table[0].keys())
        writer.writeheader()
        writer.writerows(table)
    return summary


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--cases", type=Path, required=True)
    cli.add_argument("--out", type=Path, required=True)
    args = cli.parse_args()
    result = write_replay(args.cases, args.out)
    for item in result["conditions"]:
        print(f"threshold={item['threshold']:.2f}, crop_guard={item['known_crop_supplied']}: "
              f"wrong_shown={item['wrong_shown']}/{item['n']}, held={item['held']}/{item['n']}")

