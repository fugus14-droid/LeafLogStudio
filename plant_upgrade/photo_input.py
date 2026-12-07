import io
from PIL import Image, ImageOps, UnidentifiedImageError
from PIL.Image import open as open_upload_image

MAX_BYTES = 10 * 1024 * 1024
MAX_PIXELS = 30_000_000


def decode_photo(raw):
    try:
        with open_upload_image(
            io.BytesIO(raw), formats=("JPEG", "PNG", "WEBP")
        ) as opened:
            if opened.width * opened.height > MAX_PIXELS:
                raise ValueError("사진 크기를 줄여서 다시 올려 주세요.")
            return ImageOps.exif_transpose(opened).convert("RGB")
    except (UnidentifiedImageError, OSError, Image.DecompressionBombError) as exc:
        raise ValueError(
            "사진을 읽을 수 없어요. JPG, PNG 또는 WebP 파일을 선택해 주세요."
        ) from exc
