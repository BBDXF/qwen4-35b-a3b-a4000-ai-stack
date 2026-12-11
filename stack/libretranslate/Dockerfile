FROM docker.io/library/debian:bookworm-slim

ENV PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_INDEX_URL=https://pypi.tuna.tsinghua.edu.cn/simple

# 基础镜像用本地缓存的 debian，自行安装 Python 3.11
RUN apt-get update && apt-get install -y --no-install-recommends \
        python3 python3-venv python3-pip ca-certificates \
        curl libmagic1 \
    && rm -rf /var/lib/apt/lists/*

RUN python3 -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"

WORKDIR /app
RUN pip install -U pip \
 && pip install libretranslate

# 语言包不在此处下载（libretranslate --load-only 是常驻服务会卡死构建），
# 首次运行时按 LT_LOAD_ONLY 自动下载，持久化到 lt_languages volume

EXPOSE 5000
HEALTHCHECK --interval=30s --timeout=10s --retries=6 \
  CMD curl -fsS http://127.0.0.1:5000/languages || exit 1

CMD ["libretranslate", "--host", "0.0.0.0", "--port", "5000"]
