#!/usr/bin/env bash
# =============================================================
# deploy.sh — 在目标主机上部署 OCR/ASR/翻译 三件套 + Web 入口
# 容器引擎: Podman (rootful, sudo) + podman-compose
# 用法:
#   ./deploy.sh up             # 传输 + 构建 + 启动
#   ./deploy.sh status         # 查看状态
#   ./deploy.sh verify         # 端到端验证（OCR/ASR/翻译）
#   ./deploy.sh logs [svc]     # 查看日志
#   ./deploy.sh down           # 停止
# 环境变量: HOST / TARGET_USER / SSHPASS 必填
#           WITH_LLAMACPP=1  额外准备 llama.cpp（二进制 + ~31GB 模型 + GPU 库）；默认不做，LLM 走 Strata（见 strata/）
# =============================================================
set -euo pipefail

HOST=${HOST:?请先 export HOST=<目标主机 IP>}
TARGET_USER=${TARGET_USER:?请先 export TARGET_USER=<有 sudo 权限的 SSH 用户>}
PASS=${SSHPASS:?请先 export SSHPASS=<SSH/sudo 密码>（建议改用密钥 + NOPASSWD 并改写 run_root）}
STACK_DIR_LOCAL=$(cd "$(dirname "$0")" && pwd)
STACK_DIR_REMOTE=/opt/ai-stack
export SSHPASS="$PASS"

SSH=(sshpass -e ssh -o StrictHostKeyChecking=no -o ConnectTimeout=10 "${TARGET_USER}@${HOST}")
SCP=(sshpass -e scp -o StrictHostKeyChecking=no)

# 在目标机以 root（sudo -i 风格，stdin 提供密码与脚本）执行
run_root() {
  local script
  script=$(cat)
  printf '%s\n%s\n' "$PASS" "$script" | "${SSH[@]}" "sudo -S -p '' bash -s"
}

cmd_up() {
  echo "==> 传输编排文件到 ${HOST}:${STACK_DIR_REMOTE}"
  run_root <<EOF
mkdir -p ${STACK_DIR_REMOTE}/llm
chown -R ${TARGET_USER}:${TARGET_USER} ${STACK_DIR_REMOTE}
EOF
  "${SCP[@]}" -r "${STACK_DIR_LOCAL}/gateway" "${STACK_DIR_LOCAL}/paddleocr" \
                "${STACK_DIR_LOCAL}/funasr" "${STACK_DIR_LOCAL}/libretranslate" \
                "${STACK_DIR_LOCAL}/llm" \
                "${STACK_DIR_LOCAL}/docker-compose.yml" \
                "${TARGET_USER}@${HOST}:${STACK_DIR_REMOTE}/"

  echo "==> 构建并启动（rootful podman-compose，首次约 10-20 分钟，含模型预热）"
  run_root <<EOF
set -e
if [ "${WITH_LLAMACPP:-0}" = 1 ]; then
cd ${STACK_DIR_REMOTE}/llm
# 准备 llama.cpp 二进制（b13070 CUDA 官方包，构建 context 需要 build/llama-b13070/）
if [ ! -d build/llama-b13070 ]; then
  [ -f build/llama.tar.gz ] || curl -fL --retry 5 -o build/llama.tar.gz \\
    "https://github.com/ggml-org/llama.cpp/releases/download/b13070/llama-b13070-bin-ubuntu-cuda-12.8-x64.tar.gz"
  [ -f build/cudart.tar.gz ] || curl -fL --retry 5 -o build/cudart.tar.gz \\
    "https://github.com/ggml-org/llama.cpp/releases/download/b13070/cudart-llama-b13070-bin-ubuntu-cuda-12.8-x64.tar.gz"
  mkdir -p build/_x && tar xzf build/llama.tar.gz -C build/_x && tar xzf build/cudart.tar.gz -C build/_x
  cp -a build/_x/llama-b13070 build/llama-b13070
  find build/_x -name '*.so*' -exec cp -a {} build/llama-b13070/ \;
  rm -rf build/_x
fi
# GPU 驱动库（容器直通用）
if [ ! -d /opt/nvidia-host-libs ]; then
  mkdir -p /opt/nvidia-host-libs
  cd /usr/lib/x86_64-linux-gnu
  for f in libcuda.so* libnvidia-ml.so* libnvidia-nvvm.so* libnvidia-nvvm70.so* libnvidia-ptxjitcompiler.so* libcudadebugger.so*; do
    [ -e "\$f" ] && cp -a "\$f" /opt/nvidia-host-libs/
  done
  cp -a /usr/bin/nvidia-smi /opt/nvidia-host-libs/ || true
fi
# 模型（AtomicChat AD-IQ3_S 无审核版，分卷约 31.1GB；已下过则跳过；PID 文件防并发下载）
cd ${STACK_DIR_REMOTE}/llm
mkdir -p models
cat > /tmp/llm_download.sh <<'DLSCRIPT'
#!/bin/bash
set -x
cd /opt/ai-stack/llm
B="https://hf-mirror.com/AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF/resolve/main"
curl -fL --retry 8 --retry-delay 10 -C - -o models/part1.gguf "$B/Qwen4-35B-A3B-Uncensored-AD-IQ3_S-00001-of-00002.gguf" &&
curl -fL --retry 8 --retry-delay 10 -C - -o models/part2.gguf "$B/Qwen4-35B-A3B-Uncensored-AD-IQ3_S-00002-of-00002.gguf" &&
[ "$(stat -c %s models/part1.gguf)" = "19568091424" ] &&
[ "$(stat -c %s models/part2.gguf)" = "11520258240" ] &&
touch /opt/ai-stack/llm/.dl_done
DLSCRIPT
chmod +x /tmp/llm_download.sh
if [ ! -f .dl_done ]; then
  if [ -f /tmp/llm_dl.pid ] && kill -0 "$(cat /tmp/llm_dl.pid)" 2>/dev/null; then
    echo "    模型下载已在运行，跳过"
  else
    setsid nohup /tmp/llm_download.sh > /var/log/llm_dl.log 2>&1 &
    echo $! > /tmp/llm_dl.pid
    echo "    模型下载已启动（后台 pid $(cat /tmp/llm_dl.pid)，日志 /var/log/llm_dl.log）"
  fi
fi
fi
cd ${STACK_DIR_REMOTE}
podman-compose build 2>&1 | tail -40 || podman-compose up -d --build
podman-compose up -d
podman ps --format '{{.Names}}\t{{.Status}}'
EOF
  echo "==> 完成。入口: http://${HOST}:9100"
}

cmd_status() {
  run_root <<EOF
cd ${STACK_DIR_REMOTE} && podman-compose ps 2>/dev/null || podman ps
EOF
}

cmd_logs() {
  run_root <<EOF
cd ${STACK_DIR_REMOTE} && podman-compose logs -f --tail=100 ${1:-}
EOF
}

cmd_down() {
  run_root <<EOF
cd ${STACK_DIR_REMOTE} && podman-compose down
EOF
}

cmd_verify() {
  echo "==> 1. gateway 页面"
  curl -fsS -m 10 -H "Authorization: Bearer ${AI_GW_KEY:-}" "http://${HOST}:9100/" -o /dev/null && echo "  OK" || echo "  FAIL"

  echo "==> 2. OCR"
  "${SSH[@]}" 'bash -s' <<'REMOTE'
printf 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==' | base64 -d > /tmp/ocr_test.png
code=$(curl -s -m 60 -o /tmp/ocr_res.json -w "%{http_code}" -F "file=@/tmp/ocr_test.png" "http://127.0.0.1:9101/ocr")
echo "  HTTP $code -> $(head -c 300 /tmp/ocr_res.json)"
REMOTE

  echo "==> 3. 翻译"
  if out=$(curl -fsS -m 30 -H "Authorization: Bearer ${AI_GW_KEY:-}" -X POST "http://${HOST}:9100/translate" \
      -H 'Content-Type: application/json' \
      -d '{"q":"你好，世界","source":"zh","target":"en","format":"text"}'); then
    echo "  OK: $out"
  else
    echo "  FAIL: $out"
  fi

  echo "==> 4. ASR"
  "${SSH[@]}" 'bash -s' <<'REMOTE'
python3 - <<'PY'
import struct, math, wave
with wave.open('/tmp/asr_test.wav','w') as w:
    w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000)
    for i in range(16000):
        w.writeframes(struct.pack('<h', int(12000*math.sin(2*math.pi*440*i/16000))))
PY
code=$(curl -s -m 120 -o /tmp/asr_res.json -w "%{http_code}" -F "audio=@/tmp/asr_test.wav" "http://127.0.0.1:9102/paraformer")
echo "  HTTP $code -> $(head -c 300 /tmp/asr_res.json)"
REMOTE

  echo "==> 5. LLM（走网关当前 LLM 后端；后端未启动时会 FAIL）"
  if out=$(curl -fsS -m 600 -H "Authorization: Bearer ${AI_GW_KEY:-}" -X POST "http://${HOST}:9100/llm/v1/chat/completions" \
      -H 'Content-Type: application/json' \
      -d '{"model":"qwen4-35b-a3b","messages":[{"role":"user","content":"你好，请用一句话介绍你自己"}],"max_tokens":100}'); then
    echo "  OK: $(echo "$out" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["choices"][0]["message"]["content"][:200])' 2>/dev/null || echo "$out" | head -c 300)"
  else
    echo "  FAIL/等待: $out"
  fi
}

case "${1:-}" in
  up)     cmd_up ;;
  status) cmd_status ;;
  logs)   shift || true; cmd_logs "${1:-}" ;;
  down)   cmd_down ;;
  verify) cmd_verify ;;
  *) sed -n '3,13p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
