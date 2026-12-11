FROM docker.io/library/debian:bookworm-slim

ENV PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_INDEX_URL=https://pypi.tuna.tsinghua.edu.cn/simple

# 基础镜像用本地缓存的 debian，自行安装 Python 3.11
RUN apt-get update && apt-get install -y --no-install-recommends \
        python3 python3-venv python3-pip ca-certificates \
        libsndfile1 ffmpeg curl \
    && rm -rf /var/lib/apt/lists/*

RUN python3 -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

WORKDIR /app

# CPU 版 torch 优先安装（避免 pypi 默认拉入数 GB 的 CUDA 依赖）
RUN pip install -U pip \
 && pip install torch torchaudio --index-url https://download.pytorch.org/whl/cpu \
 && pip install funasr modelscope fastapi "uvicorn[standard]" python-multipart soundfile

COPY server.py warmup.py /app/
RUN python /app/warmup.py

EXPOSE 9102
HEALTHCHECK --interval=30s --timeout=10s --retries=5 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:9102/health', timeout=5)"

CMD ["uvicorn", "server:app", "--host", "0.0.0.0", "--port", "9102", "--workers", "1"]
