FROM python:3.12-slim-bookworm

ENV PYTHONUNBUFFERED=1 \
    PYTHONDONTWRITEBYTECODE=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_NO_CACHE_DIR=1 \
    HOME=/tmp \
    YOLO_CONFIG_DIR=/tmp/ipsalpim-yolo \
    MPLCONFIGDIR=/tmp/ipsalpim-mpl \
    OPENBLAS_NUM_THREADS=2 \
    OMP_NUM_THREADS=2 \
    TF_NUM_INTRAOP_THREADS=2 \
    TF_NUM_INTEROP_THREADS=1

WORKDIR /app
RUN apt-get update \
    && apt-get install -y --no-install-recommends libgl1 libglib2.0-0 libgomp1 \
    && rm -rf /var/lib/apt/lists/*

COPY requirements_server.txt ./
RUN python -m pip install --index-url https://download.pytorch.org/whl/cpu \
        torch==2.15.0+cpu torchvision==0.29.2+cpu \
    && python -m pip install -r requirements_server.txt tensorflow-cpu==2.22.0 ultralytics==8.4.226 "scipy>=1.13,<2" \
    && python -m pip check

# Both local and hosted runs prefer a freshly compiled build/web over web_preview.
COPY . .
USER 10001:10001
EXPOSE 7860
CMD ["sh", "-c", "exec python -m uvicorn plant_upgrade.api:app --host 0.0.0.0 --port \"${PORT:-7860}\" --workers 1"]
