"""Find visible leaf regions from the photograph, then crop original pixels."""

from dataclasses import dataclass
from math import hypot, sqrt

import numpy as np
from PIL import Image
from scipy import ndimage


@dataclass(frozen=True)
class LeafRegion:
    box: tuple[int, int, int, int]
    score: float

    def crop(self, photo: Image.Image) -> Image.Image:
        return photo.crop(self.box)


def box_iou(a, b):
    left, top = max(a[0], b[0]), max(a[1], b[1])
    right, bottom = min(a[2], b[2]), min(a[3], b[3])
    overlap = max(0, right - left) * max(0, bottom - top)
    size_a = (a[2] - a[0]) * (a[3] - a[1])
    size_b = (b[2] - b[0]) * (b[3] - b[1])
    union = size_a + size_b - overlap
    return overlap / union if union else 0.0


def _centers(foreground, distance):
    height, width = foreground.shape
    side = min(height, width)
    radius = max(4.0, side * 0.016)
    width_filter = 2 * max(4, round(side * 0.018)) + 1
    peaks = (distance >= radius) & (distance == ndimage.maximum_filter(distance, size=width_filter))
    plateaus, count = ndimage.label(peaks)
    if count == 0:
        return []
    coords = ndimage.maximum_position(distance, labels=plateaus, index=list(range(1, count + 1)))
    ordered = sorted(coords, key=lambda p: float(distance[p]), reverse=True)
    chosen = []
    for y, x in ordered:
        if all(hypot(y - cy, x - cx) >= max(9, 1.25 * distance[y, x]) for cy, cx in chosen):
            chosen.append((y, x))
        if len(chosen) == 48:
            break
    return chosen


def _parts(foreground, distance, rgb):
    seeds = _centers(foreground, distance)
    if not seeds:
        return []
    markers = np.zeros(foreground.shape, dtype=np.int32)
    markers[~foreground] = -1
    for index, (y, x) in enumerate(seeds, 1):
        markers[y, x] = index
    heightmap = 255 - np.rint(distance / distance.max() * 254).astype(np.uint8)
    segments = ndimage.watershed_ift(heightmap, markers)
    segments[~foreground] = 0
    rgb = ndimage.gaussian_filter(rgb.astype(np.float32), sigma=(1.2, 1.2, 0))
    edge = np.hypot(ndimage.sobel(rgb, axis=0), ndimage.sobel(rgb, axis=1)).mean(axis=-1)
    edge_cost = np.minimum(edge / max(1, np.quantile(edge, 0.93)), 1) * 254
    terrain = np.rint(0.9 * edge_cost + 0.1 * heightmap).astype(np.uint8)
    terrain[~foreground] = 255
    colored = ndimage.watershed_ift(terrain, markers)
    colored[~foreground] = 0
    components, _ = ndimage.label(foreground)
    groups = [(p, ndimage.find_objects(p)) for p in (segments, colored, components)]
    # Thick leaf cores separate where nearby leaves are linked by a narrow stem.
    short = min(foreground.shape)
    for factor in (0.020, 0.033, 0.046):
        radius = max(3, round(short * factor))
        cores, count = ndimage.label(distance >= radius)
        if count == 0:
            continue
        sizes = np.bincount(cores.ravel())
        cores[sizes[cores] < max(8, radius)] = 0
        if not cores.any():
            continue
        gaps, nearest = ndimage.distance_transform_edt(cores == 0, return_indices=True)
        partition = cores[tuple(nearest)]
        partition[~foreground | (gaps > 2.1 * radius)] = 0
        groups.append((partition, ndimage.find_objects(partition)))
    return groups


def locate_leaves(photo: Image.Image, limit: int = 3):
    """Return candidates ordered using visible shape and position, without a crop or disease label."""
    if limit < 1:
        raise ValueError("잎 후보 개수는 1 이상이어야 합니다.")
    width, height = photo.size
    if min(width, height) < 24:
        return []
    reduced = photo.convert("RGB")
    reduced.thumbnail((384, 384), Image.Resampling.BILINEAR)
    rw, rh = reduced.size
    hue, saturation, value = np.moveaxis(np.asarray(reduced.convert("HSV")), -1, 0)
    # A broad yellow-to-green range preserves yellowed leaves along with green leaves.
    plant = (hue >= 38) & (hue <= 113) & (saturation >= 39) & (value >= 45)
    plant |= (hue >= 26) & (hue < 38) & (saturation >= 46) & (value >= 109)
    foreground = ndimage.binary_opening(plant, iterations=1)
    foreground = ndimage.binary_closing(foreground, iterations=2) | foreground
    # Padding yields a finite boundary even for a nearly solid-colored image.
    distance = ndimage.distance_transform_edt(np.pad(foreground, 1))[1:-1, 1:-1]
    frame = rw * rh
    band = max(2, round(min(rw, rh) * 0.04))
    touch = (
        foreground[:band, :], foreground[-band:, :],
        foreground[:, :band], foreground[:, -band:],
    )
    wide_scene = sum(side.mean() > 0.20 for side in touch) >= 2
    proposed = []
    groups = _parts(foreground, distance, np.asarray(reduced))
    for brightness in (93, 120, 148, 173):
        bright = foreground & (value >= brightness)
        bright = ndimage.binary_closing(ndimage.binary_opening(bright), iterations=2)
        parts, _ = ndimage.label(bright)
        groups.append((parts, ndimage.find_objects(parts)))
    for segments, objects in groups:
        for i, region in enumerate(objects, 1):
            if region is None:
                continue
            ys, xs = region
            w, h = xs.stop - xs.start, ys.stop - ys.start
            box_fraction = w * h / frame
            if not 0.012 <= box_fraction <= 0.73 or min(w, h) / max(w, h) < 0.26:
                continue
            at_edge = sum([xs.start < 3, ys.start < 3, xs.stop > rw - 3, ys.stop > rh - 3])
            if box_fraction > 0.40 and at_edge >= 2:
                continue
            selected = segments[region] == i
            covered = int(selected.sum())
            fill = covered / (w * h)
            if fill < 0.30 or covered / frame < 0.008:
                continue
            midx, midy = (xs.start + xs.stop) / (2 * rw), (ys.start + ys.stop) / (2 * rh)
            center = max(0.0, 1.0 - 1.45 * hypot(midx - 0.50, midy - 0.53))
            internal_radius = float(distance[region][selected].max())
            thickness = min(1.0, internal_radius / (min(rw, rh) * 0.085))
            area_score = min(1.0, sqrt(covered / frame) / 0.27)
            shape_score = 1.0 - min(1.0, abs(fill - 0.68) / 0.68)
            score = 0.39 * center + 0.24 * thickness + 0.23 * area_score + 0.14 * shape_score
            score -= max(0, box_fraction - 0.32) * 0.32
            if wide_scene:
                aspect = min(w, h) / max(w, h)
                score += 0.11 * (1.0 - min(1.0, abs(aspect - 0.55) / 0.55))
                score -= max(0, box_fraction - 0.065) * 1.75
            pad = round(0.055 * max(w, h))
            box = (
                max(0, round((xs.start - pad) * width / rw)),
                max(0, round((ys.start - pad) * height / rh)),
                min(width, round((xs.stop + pad) * width / rw)),
                min(height, round((ys.stop + pad) * height / rh)),
            )
            proposed.append(LeafRegion(box, float(score)))

    result = []
    for region in sorted(proposed, key=lambda r: r.score, reverse=True):
        if all(box_iou(region.box, other.box) < 0.45 for other in result):
            result.append(region)
        if len(result) == limit:
            break
    return result

