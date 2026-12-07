"""Serve the trained model and a built Flutter web app from one local origin."""

import base64
import io
import json
import os
from pathlib import Path
from threading import Lock

from fastapi import FastAPI, File, Form, HTTPException, UploadFile
from fastapi.concurrency import run_in_threadpool
from fastapi.exceptions import RequestValidationError
from fastapi.exception_handlers import request_validation_exception_handler
from fastapi.responses import JSONResponse, FileResponse
from fastapi.middleware.cors import CORSMiddleware
from fastapi.staticfiles import StaticFiles
from PIL import Image
from .model_files import ROOT, RUN_DIR, model_assets, read_labels
from .photo_input import MAX_BYTES, decode_photo
from .journal import router as journal_router, prediction_receipt

from .decision import CROPS_KO, DEFAULT_THRESHOLD, care_guide, crop_of, display_name, rank, verdict
from .learned_leaf import LearnedLeafLocator
from .leaf_roi import locate_leaves
from .photo_route import analysis_input


app = FastAPI(title="3조 식물 병해 진단")
app.add_middleware(
    CORSMiddleware,
    allow_origins=["http://localhost:8766", "http://127.0.0.1:8766"],
    allow_credentials=True,
    allow_methods=["GET", "POST", "PATCH", "DELETE"],
    allow_headers=["Content-Type", "X-Leaf-Journal"],
)
app.include_router(journal_router)


@app.exception_handler(RequestValidationError)
async def invalid_fields(request, exc):
    if request.url.path in {'/api/journal/login', '/api/journal/register'}:
        return JSONResponse(status_code=422, content={'detail': '이메일과 비밀번호의 입력 형식을 확인해 주세요.'})
    return await request_validation_exception_handler(request, exc)


@app.middleware('http')
async def journal_privacy(request, call_next):
    response = await call_next(request)
    if request.url.path.startswith('/api/journal/'):
        response.headers['Cache-Control'] = 'private, no-store'
        response.headers.append('Vary', 'Cookie')
    return response


_lock = Lock()
_locator_lock = Lock()
_loaded = None
_loaded_locator = None


@app.get("/api/status")
def status():
    assets = model_assets()
    if assets is None or not all(p.is_file() for p in assets):
        return {"model_ready": False, "roi_ready": True, "crops": {}}
    labels = read_labels(assets[1])
    crops = sorted({crop_of(label) for label in labels})
    return {"model_ready": True, "roi_ready": True,
            "crops": {name: CROPS_KO.get(name, name) for name in crops},
            "class_count": len(labels), "threshold": DEFAULT_THRESHOLD}


@app.get('/api/journal/catalog')
def leaf_catalog():
    assets = model_assets()
    if not assets or not assets[1].is_file():
        raise HTTPException(503, '도감에 연결할 모델 분류표를 찾을 수 없어요.')
    labels = read_labels(assets[1])
    photos_path = ROOT / 'assets' / 'catalog' / 'photos.json'
    photos = json.loads(photos_path.read_text(encoding='utf-8')) if photos_path.is_file() else {}
    photo_attribution = photos.get('attribution', '')
    photo_license = photos.get('license', '')
    photo_license_url = photos.get('license_url', '')
    photo_entries = photos.get('photos', {})
    return [
        {
            'label': label,
            'name': display_name(label),
            'crop': CROPS_KO.get(crop_of(label), crop_of(label)),
            'guide': care_guide({'status': 'shown', 'first': {'label': label}}),
            'photo_asset': photo_entries.get(label, {}).get('asset', ''),
            'photo_source_url': photo_entries.get(label, {}).get('source_url', ''),
            'photo_attribution': photo_attribution,
            'photo_license': photo_license,
            'photo_license_url': photo_license_url,
        }
        for label in labels
    ]


@app.get("/api/evaluation")
def evaluation():
    path = RUN_DIR / "evaluation.json"
    if not path.is_file():
        raise HTTPException(status_code=404, detail="평가 결과 파일을 확인해 주세요.")
    return json.loads(path.read_text(encoding="utf-8"))


def locate_photo(image):
    global _loaded_locator
    path = Path(os.environ.get("LEAF_DETECTOR", RUN_DIR / "leaf_detector.pt"))
    if path.is_file():
        key = path.resolve(), path.stat().st_mtime_ns
        with _locator_lock:
            if _loaded_locator is None or _loaded_locator[0] != key:
                _loaded_locator = key, LearnedLeafLocator(path)
            selected, region, mode = analysis_input(image, _loaded_locator[1])
        method = "trained_yolo"
    else:
        selected, region, mode = analysis_input(image, locate_leaves)
        method = "color_shape_preview"
    summary = {"method": method, "route": mode, "source_size": list(image.size),
               "box": list(region.box) if region else None}
    if mode == "leaf_crop":
        thumbnail = selected.copy()
        thumbnail.thumbnail((480, 480), Image.Resampling.LANCZOS)
        encoded = io.BytesIO()
        thumbnail.save(encoded, format="JPEG", quality=88)
        summary["preview_jpeg"] = base64.b64encode(encoded.getvalue()).decode("ascii")
        summary["crop_size"] = list(selected.size)
    return selected, summary


def predict_photo(image, expected_crop):
    global _loaded
    assets = model_assets()
    if assets is None or not all(p.is_file() for p in assets):
        raise HTTPException(status_code=503, detail="아직 학습 모델이 연결되지 않았어요.")
    import numpy as np
    import tensorflow as tf
    from .training import resize_image

    leaf_input, localization = locate_photo(image)
    route = localization["route"]
    use_crop = route == "leaf_crop" and localization["method"] == "trained_yolo"
    images = [image, leaf_input] if use_crop else [image]
    version = tuple((p.resolve(), p.stat().st_mtime_ns) for p in assets)
    with _lock:
        if _loaded is None or _loaded[0] != version:
            meta = json.loads(assets[1].read_text(encoding="utf-8"))
            if isinstance(meta, list):
                meta = {"labels": meta, "size": 224, "resize": "stretch", "variant": "original_38"}
            model = tf.keras.models.load_model(assets[0], compile=False)
            if model.output_shape[-1] != len(meta["labels"]):
                raise ValueError("모델의 출력과 클래스 이름표가 맞지 않아요.")
            _loaded = version, model, meta
        _, model, meta = _loaded
        if expected_crop and expected_crop not in {crop_of(label) for label in meta["labels"]}:
            raise ValueError("이 모델에서 지원하는 작물을 선택해 주세요.")
        pixels = tf.stack([resize_image(np.asarray(photo), int(meta["size"]), meta["resize"])
                           for photo in images])
        probabilities = model(pixels, training=False).numpy()

    original = rank(meta["labels"], probabilities[0])
    candidates = rank(
        meta["labels"],
        probabilities[-1],
        selected_crop=expected_crop,
    )
    selected = verdict(candidates, selected_crop=expected_crop)
    if route == "no_leaf" or (route == "leaf_crop" and not use_crop):
        preview = route == "leaf_crop"
        selected.update({
            "status": "held", "reason": "needs_leaf_locator" if preview else "no_leaf",
            "message": ("이 넓은 사진을 분석하려면 학습한 잎 탐지 모델을 연결해 주세요." if preview
                        else "잎 한 장의 윤곽이 잘 보이도록 가까이 찍어 주세요."),
            "first": None, "candidates": [],
        })
    return {
        "source": "live_model", "variant": meta["variant"],
        "original": verdict(original),
        "guarded": selected, "guide": care_guide(selected), "localization": localization,
    }


async def read_photo(photo):
    data = await photo.read(MAX_BYTES + 1)
    await photo.close()
    if not data or len(data) > MAX_BYTES:
        raise HTTPException(status_code=413, detail="10MB 이하의 사진을 올려 주세요.")
    return data, await run_in_threadpool(decode_photo, data)


@app.post("/api/locate")
async def locate(photo: UploadFile = File(...)):
    try:
        _, image = await read_photo(photo)
        _, result = await run_in_threadpool(locate_photo, image)
        return result
    except (ValueError, ImportError) as exc:
        raise HTTPException(status_code=422, detail="사진이나 잎 탐지 모델을 확인해 주세요.") from exc


@app.post("/api/predict")
async def predict(photo: UploadFile = File(...), crop: str = Form("")):
    try:
        raw, image = await read_photo(photo)
        result = await run_in_threadpool(predict_photo, image, crop or None)
        try:
            result['journal_receipt'] = await run_in_threadpool(prediction_receipt, raw, result)
        except HTTPException as exc:
            if exc.status_code != 503:
                raise
        return result
    except ImportError as exc:
        raise HTTPException(status_code=503, detail="서버의 TensorFlow 환경을 확인해 주세요.") from exc
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc


@app.post("/api/predict-region")
async def predict_region(
    photo: UploadFile = File(...),
    crop: str = Form(""),
    left: int = Form(...),
    top: int = Form(...),
    right: int = Form(...),
    bottom: int = Form(...),
):
    global _loaded
    try:
        raw, image = await read_photo(photo)
        width, height = image.size
        left = max(0, min(width - 1, left))
        top = max(0, min(height - 1, top))
        right = max(left + 1, min(width, right))
        bottom = max(top + 1, min(height, bottom))
        selected = image.crop((left, top, right, bottom))
        assets = model_assets()
        if assets is None or not all(p.is_file() for p in assets):
            raise HTTPException(status_code=503, detail="아직 학습 모델이 연결되지 않았어요.")

        import numpy as np
        import tensorflow as tf
        from .training import resize_image

        version = tuple((p.resolve(), p.stat().st_mtime_ns) for p in assets)
        with _lock:
            if _loaded is None or _loaded[0] != version:
                meta = json.loads(assets[1].read_text(encoding="utf-8"))
                if isinstance(meta, list):
                    meta = {"labels": meta, "size": 224, "resize": "stretch", "variant": "original_38"}
                model = tf.keras.models.load_model(assets[0], compile=False)
                if model.output_shape[-1] != len(meta["labels"]):
                    raise ValueError("모델의 출력과 클래스 이름표가 맞지 않아요.")
                _loaded = version, model, meta
            _, model, meta = _loaded
            if crop and crop not in {crop_of(label) for label in meta["labels"]}:
                raise ValueError("이 모델에서 지원하는 작물을 선택해 주세요.")
            pixels = tf.stack([
                resize_image(np.asarray(selected), int(meta["size"]), meta["resize"])
            ])
            probabilities = model(pixels, training=False).numpy()

        candidates = rank(
            meta["labels"],
            probabilities[-1],
            selected_crop=crop or None,
        )
        selected_verdict = verdict(candidates, selected_crop=crop or None)
        result = {
            "source": "live_model",
            "variant": meta["variant"],
            "original": verdict(rank(meta["labels"], probabilities[0])),
            "guarded": selected_verdict,
            "guide": care_guide(selected_verdict),
            "localization": {
                "method": "manual_leaf_crop",
                "route": "leaf_crop",
                "source_size": [width, height],
                "box": [left, top, right, bottom],
            },
        }
        try:
            result["journal_receipt"] = await run_in_threadpool(prediction_receipt, raw, result)
        except HTTPException as exc:
            if exc.status_code != 503:
                raise
        return result
    except ImportError as exc:
        raise HTTPException(status_code=503, detail="서버의 TensorFlow 환경을 확인해 주세요.") from exc
    except ValueError as exc:
        raise HTTPException(status_code=422, detail=str(exc)) from exc


@app.get("/leaflogstudio.html")
def leaflogstudio_html():
    html = ROOT / "leaflogstudio.html"
    if not html.is_file():
        raise HTTPException(status_code=404, detail="HTML 앱 파일을 찾을 수 없어요.")
    return FileResponse(html, media_type="text/html")


_compiled = ROOT / "build" / "web"
_default_website = _compiled if (_compiled / "index.html").is_file() else ROOT / "web_preview"
_website = Path(os.environ.get("PLANT_WEB_BUILD", _default_website))
if (_website / "index.html").is_file():
    app.mount("/", StaticFiles(directory=_website, html=True), name="flutter")

