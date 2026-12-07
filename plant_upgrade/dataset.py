"""Build a reproducible split using PlantVillage's published leaf numbers."""

from collections import Counter, defaultdict
import argparse
import csv
from itertools import accumulate
import json
from pathlib import Path, PurePosixPath
import random
import re
import subprocess
import unicodedata

import numpy as np


IMAGE_SUFFIXES = {".jpg", ".jpeg", ".png"}
UUID_PREFIX = re.compile(r"^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}___", re.IGNORECASE)
SPLITS = ("train", "val", "test")


def match_name(name):
    name = PurePosixPath(name.replace("\\", "/")).name.strip()
    return unicodedata.normalize("NFC", UUID_PREFIX.sub("", name)).casefold()


def image_paths(repo, git_tree=False):
    if git_tree:
        data = subprocess.check_output(
            ["git", "-C", str(repo), "ls-tree", "-rz", "--name-only", "HEAD", "raw/color"]
        )
        candidates = data.decode("utf-8").split("\0")
    else:
        candidates = (
            p.relative_to(repo).as_posix()
            for p in (repo / "raw/color").glob("*/*")
            if p.is_file()
        )
    return sorted(
        p for p in candidates
        if len(PurePosixPath(p).parts) == 4 and PurePosixPath(p).suffix.lower() in IMAGE_SUFFIXES
    )


def read_leaf_ids(paths, leafmaps):
    classes = defaultdict(list)
    for path in paths:
        _, _, label, name = PurePosixPath(path).parts
        classes[label].append((path, match_name(name)))

    id_by_path = {}
    map_info = []
    for map_path in sorted(leafmaps.glob("*.csv")):
        by_name = defaultdict(set)
        with map_path.open(encoding="utf-8-sig", errors="strict", newline="") as handle:
            for row in csv.DictReader(handle):
                name = row.get("File Name", "")
                value = row.get("Leaf #", "").strip()
                if name and value.lower() not in {"", "nan", "na", "n/a", "#n/a"}:
                    value = re.sub(r"\.0+$", "", value)
                    by_name[match_name(name)].add(value)

        label = map_path.stem
        if label not in classes:
            overlaps = Counter(
                {cls: sum(name in by_name for _, name in items) for cls, items in classes.items()}
            )
            leading = overlaps.most_common(2)
            # Accept the legacy CSV name only with unique filename evidence.
            if len(leading) < 2 or leading[0][1] == 0 or leading[1][1] != 0:
                continue
            label = leading[0][0]

        matched = 0
        ambiguous = 0
        for path, name in classes[label]:
            options = by_name.get(name, set())
            if len(options) > 1:
                ambiguous += 1
            if len(options) == 1:
                id_by_path[path] = f"{label}/{next(iter(options))}"
                matched += 1
        map_info.append(
            {"csv": map_path.name, "class": label, "matched": matched, "ambiguous": ambiguous}
        )
    return classes, id_by_path, map_info


def take_group_prefix(groups, target, reserve):
    candidates = list(accumulate(len(items) for _, items in groups))[:len(groups) - reserve]
    size = min(range(1, len(candidates) + 1), key=lambda i: abs(candidates[i - 1] - target))
    return groups[:size], groups[size:]


def split_leaf_ids(classes, id_by_path, seed):
    rows = []
    excluded_labels = []
    rng = random.Random(seed)
    for label, members in sorted(classes.items()):
        by_leaf = defaultdict(list)
        for path, _ in members:
            if path in id_by_path:
                by_leaf[id_by_path[path]].append(path)
        if len(by_leaf) < 3:
            excluded_labels.append(label)
            continue
        groups = sorted(by_leaf.items())
        rng.shuffle(groups)
        target = len([path for paths in by_leaf.values() for path in paths]) / 10
        test, remaining = take_group_prefix(groups, target, reserve=2)
        val, train = take_group_prefix(remaining, target, reserve=1)
        for split, subset in zip(SPLITS, (train, val, test), strict=True):
            for leaf_id, items in subset:
                rows.extend({"path": path, "label": label, "leaf_id": leaf_id, "split": split}
                            for path in sorted(items))

    seen = defaultdict(set)
    for row in rows:
        seen[row["leaf_id"]].add(row["split"])
    if any(len(splits) != 1 for splits in seen.values()):
        raise ValueError("동일한 잎이 여러 세트에 들어갔습니다.")
    return rows, excluded_labels


def simulated_file_split(paths, id_by_path, seed):
    order = np.random.default_rng(seed).permutation(len(paths))
    n_train, n_val = int(len(paths) * 0.8), int(len(paths) * 0.1)
    parts = np.split(order, [n_train, n_train + n_val])
    ids = [[id_by_path.get(paths[i]) for i in part] for part in parts]
    train_ids, val_ids, test_ids = [set(part) - {None} for part in ids]

    return {
        "input_order": "sorted repository paths",
        "seed": seed,
        "photos": dict(zip(SPLITS, (len(part) for part in parts), strict=True)),
        "mapped_test_photos": sum(x is not None for x in ids[2]),
        "test_photos_sharing_train_leaf": sum(x in train_ids for x in ids[2]),
        "test_photos_sharing_train_or_val_leaf": sum(x in train_ids | val_ids for x in ids[2]),
        "shared_leaf_ids_train_test": len(train_ids & test_ids),
        "shared_leaf_ids_train_val": len(train_ids & val_ids),
        "shared_leaf_ids_val_test": len(val_ids & test_ids),
    }


def make_manifest(repo, out, seed=42, leafmaps=None, git_tree=False):
    out.mkdir(parents=True, exist_ok=True)
    maps = leafmaps or (repo / "leaf_grouping/filtered_leafmaps")
    paths = image_paths(repo, git_tree)
    if not paths or not maps.is_dir():
        raise ValueError("PlantVillage raw/color 경로와 공개 leafmaps를 확인하세요.")
    classes, id_by_path, map_info = read_leaf_ids(paths, maps)
    rows, excluded_labels = split_leaf_ids(classes, id_by_path, seed)
    if not rows:
        raise ValueError("공개 잎 번호와 연결된 사진이 부족합니다.")

    with (out / "split.csv").open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=("path", "label", "leaf_id", "split"))
        writer.writeheader()
        writer.writerows(rows)
    audit = {
        "source_photos": len(paths),
        "source_classes": len(classes),
        "matched_leaf_number": len(id_by_path),
        "compared_classes": len(classes) - len(excluded_labels),
        "excluded_classes": excluded_labels,
        "expected_photos_by_class": {cls: len(items) for cls, items in classes.items()},
        "included_photos": len(rows),
        "excluded_photos": len(paths) - len(rows),
        "grouped_photos": dict(Counter(row["split"] for row in rows)),
        "grouped_leaf_ids": {
            split: len({row["leaf_id"] for row in rows if row["split"] == split})
            for split in SPLITS
        },
        "grouped_shared_leaf_ids": 0,
        "simulated_file_split": simulated_file_split(paths, id_by_path, seed),
        "leafmaps": map_info,
    }
    (out / "split_audit.json").write_text(json.dumps(audit, ensure_ascii=False, indent=2) + "\n",
                                         encoding="utf-8")
    return audit


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--leafmaps", type=Path)
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--git-tree", action="store_true", help="audit filenames without decoding photos")
    args = parser.parse_args()
    audit = make_manifest(args.repo, args.out, args.seed, args.leafmaps, args.git_tree)
    print(json.dumps({k: v for k, v in audit.items() if k not in {"leafmaps", "expected_photos_by_class"}},
                     indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main()

