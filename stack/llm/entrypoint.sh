#!/bin/bash
# llama.cpp LLM 服务 entrypoint：
# 1) 把宿主驱动库软链进 /usr/lib/x86_64-linux-gnu（容器内 libcuda 与驱动 580.178.04 匹配）
# 2) 启动 llama-server，Qwen4-35B-A3B-Uncensored AD-IQ3_S（无审核版），PLE/n-gram 分卷放 SSD 懒加载
set -e

# --- GPU 驱动库软链（compose 挂载 /host-libs） ---
if [ -d /host-libs ]; then
  cd /usr/lib/x86_64-linux-gnu
  for f in /host-libs/lib*.so*; do
    [ -e "$f" ] && ln -sf "$f" "./$(basename "$f")"
  done
  [ -x /host-libs/nvidia-smi ] && cp -f /host-libs/nvidia-smi /usr/bin/nvidia-smi 2>/dev/null || true
fi

MODEL_DIR="${MODEL_DIR:-/llm/models}"
LOG_DIR="${LOG_DIR:-/var/log/llm}"
mkdir -p "$LOG_DIR"

# 等待模型下载完成（远端脚本校验字节数后 touch .dl_done；此处再兜底校验一次）
# AtomicChat AD-IQ3_S：part1=19568091424 part2=11520258240（PLE/n-gram 表）
DONE_FLAG="${DONE_FLAG:-/llm/.dl_done}"
EXPECT1=${EXPECT1:-19568091424}
EXPECT2=${EXPECT2:-11520258240}
until [ -f "$DONE_FLAG" ]; do
  echo "[entrypoint] waiting for model download... (have: $(ls "$MODEL_DIR" 2>/dev/null | tr '\n' ' '))"
  sleep 20
done
s1=$(stat -c %s "$MODEL_DIR/part1.gguf" 2>/dev/null || echo 0)
s2=$(stat -c %s "$MODEL_DIR/part2.gguf" 2>/dev/null || echo 0)
if [ "$s1" != "$EXPECT1" ] || [ "$s2" != "$EXPECT2" ]; then
  echo "[entrypoint] FATAL: size mismatch part1=$s1(expect $EXPECT1) part2=$s2(expect $EXPECT2)"
  sleep 30; exit 1
fi
echo "[entrypoint] model OK: part1=$s1 part2=$s2"

# llama.cpp 按 "-00001-of-00002.gguf" 命名规则自动拼分卷。
# 必须用硬链接而非软链：llama 会 realpath 解析链接，看到 part1.gguf 就拼不上分卷名
ln -f "$MODEL_DIR/part1.gguf" "$MODEL_DIR/Qwen4-35B-A3B-Uncensored-AD-IQ3_S-00001-of-00002.gguf" 2>/dev/null || true
ln -f "$MODEL_DIR/part2.gguf" "$MODEL_DIR/Qwen4-35B-A3B-Uncensored-AD-IQ3_S-00002-of-00002.gguf" 2>/dev/null || true

exec /opt/llama/llama-server \
  -m "$MODEL_DIR/Qwen4-35B-A3B-Uncensored-AD-IQ3_S-00001-of-00002.gguf" \
  --port 9104 --host 0.0.0.0 \
  -c 262144 -np 4 -kvu -ctk q8_0 -ctv q8_0 -fa on \
  --alias qwen4-35b-a3b \
  --jinja \
  --no-webui \
  "$@"
