FROM docker.io/library/debian:bookworm-slim

ENV PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_INDEX_URL=https://pypi.tuna.tsinghua.edu.cn/simple

# 基础镜像用本地缓存的 debian，自行安装 Python 3.11 + OpenCV 运行时依赖
RUN apt-get update && apt-get install -y --no-install-recommends \
        python3 python3-venv python3-pip ca-certificates \
        libgl1 libglib2.0-0 libgomp1 curl \
    && rm -rf /var/lib/apt/lists/*

RUN python3 -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

WORKDIR /app
# paddlepaddle 钉 3.2.0：3.3.x 的 oneDNN+PIR 有回归
# (Paddle Issue #77340 ConvertPirAttribute2RuntimeAttribute 崩溃，修复未进 release)。
# 3.2.x + oneDNN 是社区验证可用且保留加速的组合。
RUN pip install -U pip \
 && pip install "paddlepaddle==3.2.0" paddleocr fastapi "uvicorn[standard]" python-multipart pillow

COPY server.py warmup.py /app/

# 构建期预热：下载 PP-OCR 模型（bcebos 已验证可达）
RUN python /app/warmup.py

EXPOSE 9101
HEALTHCHECK --interval=30s --timeout=10s --retries=5 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:9101/health', timeout=5)"

CMD ["uvicorn", "server:app", "--host", "0.0.0.0", "--port", "9101", "--workers", "1"]
