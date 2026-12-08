"""Route full-frame and cropped-leaf inference without using the known answer."""

from .leaf_roi import locate_leaves


def analysis_input(photo, detector=locate_leaves):
    regions = detector(photo, limit=1)
    if not regions:
        return photo, None, "no_leaf"
    # 자동으로 잘라 넣으면 정확도가 떨어졌다(단순 배경 96%→37%, 밭 50%→36%).
    # 검출은 잎이 있는지 확인하고 직접 영역을 고를 때의 시작 상자로만 쓴다.
    return photo, regions[0], "whole_closeup"

