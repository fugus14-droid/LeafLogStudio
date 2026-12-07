"""Fetch the pinned public dataset revisions needed by the experiments."""

from pathlib import Path
import subprocess
import tempfile


PLANTVILLAGE = (
    "PlantVillage", "https://github.com/spMohanty/PlantVillage-Dataset.git",
    "7f7ecc7e1eaca78107e3affe7cb5abd9427e139a",
    ["/raw/color/", "/leaf_grouping/filtered_leafmaps/"],
)
PLANTDOC = (
    "PlantDoc", "https://github.com/pratikkayal/PlantDoc-Object-Detection-Dataset.git",
    "4730a233a555b30ee98e0879c63ad25d82407455",
    ["/TRAIN/", "/TEST/", "/train_labels.csv", "/test_labels.csv"],
)


def checkout_public(root, name, url, revision, patterns):
    root.mkdir(parents=True, exist_ok=True)
    target = root / name
    stamp = target / ".checkout_complete"
    if stamp.is_file() and stamp.read_text().strip() == revision:
        return target
    if target.exists():
        raise FileExistsError(f"다른 데이터 폴더를 선택해 주세요. 기존 데이터를 보존했습니다. {target}")
    with tempfile.TemporaryDirectory(prefix="plantdata_", dir=root) as temp:
        staging = Path(temp) / "repo"
        subprocess.run(["git", "init", "-q", str(staging)], check=True)
        prefix = ["git", "-C", str(staging)]
        for command in (
            ["remote", "add", "origin", url],
            ["config", "remote.origin.promisor", "true"],
            ["config", "remote.origin.partialclonefilter", "blob:none"],
            ["fetch", "-q", "--depth=1", "--filter=blob:none", "origin", revision],
            ["sparse-checkout", "set", "--no-cone", *patterns],
            ["checkout", "-q", "--detach", "FETCH_HEAD"],
        ):
            subprocess.run(prefix + command, check=True)
        (staging / ".checkout_complete").write_text(revision + "\n", encoding="ascii")
        staging.rename(target)
    return target

