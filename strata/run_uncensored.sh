#!/usr/bin/env bash
# 启动 Strata 无审核版（AtomicChat AD-IQ3_S + MTP + 视觉，256K 上下文）。
# 目录约定：/opt/strata/unc（模型衍生文件，见 prepare.sh）、/opt/strata/unc_data（容器 /data）、
#           /opt/strata/apikey（Strata API Key，600）。
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
GPU=$(bash "$HERE/gpu_args.sh")
IMG=${STRATA_IMAGE:-ghcr.io/niko1221/strata:0.2.29-cuda13}   # 注意：latest-cuda13 是 0.2.20，不认识 Qwen4
podman rm -f strata-unc >/dev/null 2>&1 || true
# shellcheck disable=SC2086
podman run -d --name strata-unc --restart unless-stopped $GPU -p 9105:8080 \
  --ulimit memlock=-1:-1 --shm-size 2g --stop-timeout 120 \
  -v /opt/strata/unc:/unc -v /opt/strata/unc_data:/data \
  --entrypoint sh "$IMG" -c \
  "cd /opt/strata/terminal && exec /opt/strata/terminal/python/bin/python3 serve/server.py \
   --engine strata --config /unc/cfg/strata-unc.json --host 0.0.0.0 --port 8080 --parallel 1 \
   --api-key $(cat /opt/strata/apikey)"
