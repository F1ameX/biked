FROM python:3.12-slim
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 YOLO_CONFIG_DIR=/tmp/ultralytics MPLCONFIGDIR=/tmp/matplotlib
RUN apt-get update && apt-get install -y --no-install-recommends libgl1 libglib2.0-0 libgomp1 && rm -rf /var/lib/apt/lists/*
WORKDIR /worker
COPY ml/bikefitting/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY ml/bikefitting/*.py .
USER 65532:65532
CMD ["python", "server.py"]
