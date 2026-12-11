#!/usr/bin/env bash
# 官方一键镜像跑有审核的 Unsloth UD-IQ3_XXS（做对比/回退用）。
# 要点：① 镜像必须 0.2.29-cuda13；② FAMILY=qwen4-35b-a3b（别用 qwen/unsloth，会匹配到别的模型）；
#       ③ 服务器访问不了 huggingface.co 时加 HF_ENDPOINT 镜像；④ MODEL_PATH 目录里只能有一套 GGUF 分卷。
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
GPU=$(bash "$HERE/gpu_args.sh")
MODELS=${MODELS_DIR:-/opt/strata/models_ud}      # 内含 Qwen4-35B-A3B-UD-IQ3_XXS-0000{1,2}-of-00002.gguf
podman rm -f strata-test >/dev/null 2>&1 || true
# shellcheck disable=SC2086
podman run -d --name strata-test --restart unless-stopped $GPU -p 9105:8080 \
  --ulimit memlock=-1:-1 --shm-size 2g --stop-timeout 120 \
  -v /opt/strata/data:/data -v "$MODELS":/models:ro \
  -e FAMILY=qwen4-35b-a3b -e MODEL=UD-IQ3_XXS -e MODEL_PATH=/models -e CONTEXT=200k -e PARALLEL=1 -e VISION=off \
  -e HF_ENDPOINT=${HF_ENDPOINT:-https://hf-mirror.com} -e API_KEY="$(cat /opt/strata/apikey)" \
  ghcr.io/niko1221/strata:0.2.29-cuda13
