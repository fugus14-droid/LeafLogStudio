"""Route full-frame and cropped-leaf inference without using the known answer."""

from .leaf_roi import locate_leaves


def analysis_input(photo, detector=locate_leaves):
    regions = detector(photo, limit=1)
    if not regions:
        return photo, None, "no_leaf"
    region = regions[0]
    left, top, right, bottom = region.box
    width, height = photo.size
    span_x = (right - left) / width
    span_y = (bottom - top) / height
    # Keep the full photo when one leaf already occupies most of both dimensions.
    mode = "whole_closeup" if span_x >= 0.62 and span_y >= 0.67 else "leaf_crop"
    return (region.crop(photo) if mode == "leaf_crop" else photo), region, mode

