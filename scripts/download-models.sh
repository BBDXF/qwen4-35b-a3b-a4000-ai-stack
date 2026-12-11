#!/usr/bin/env bash
# 下载模型文件（断点续传 + 精确字节数校验 + flock 防并发）。本仓库不分发权重，请遵守各模型的许可证。
#
# 用法:
#   scripts/download-models.sh --list                    # 只列出将下载的文件与大小
#   DEST=/opt/strata/unc scripts/download-models.sh uncensored   # 无审核版（Strata 路线，默认）≈ 43 GB
#   （llama.cpp 路线已不推荐：速度仅 Strata 的 1/3~1/2。如确需，取消下方 llamacpp 分支的注释：
#     只需 AD-IQ3_S 两个分卷 ≈ 31 GB，DEST=/opt/ai-stack/llm/models）
#   DEST=/opt/strata/models_ud scripts/download-models.sh censored      # 官方有审核 UD-IQ3_XXS ≈ 29 GB
#   scripts/download-models.sh vision                                  # 仅视觉编码 mmproj ≈ 0.9 GB
#
# 环境变量:
#   HF_ENDPOINT  默认 https://huggingface.co ；国内网络用 https://hf-mirror.com
#   DEST         落盘目录（默认 ./models）
#   CURL_OPTS    额外 curl 参数（如代理 -x http://127.0.0.1:7890）
#   HF_TOKEN     可选，访问受限仓库时使用
#
# 目录结果（以 uncensored 为例）:
#   $DEST/src/Qwen4-35B-A3B-Uncensored-AD-IQ3_S-0000{1,2}-of-00002.gguf     主模型（无审核，AtomicChat）
#   $DEST/mmproj-Qwen4-35B-A3B-F16.gguf                                      视觉编码（AtomicChat）
#   $DEST/ple-UD-IQ4_NL.gguf                                                 PLE 表（Unsloth shard2，IQ4_NL；Strata 只认 IQ4_NL/Q8_0）
set -euo pipefail

HF=${HF_ENDPOINT:-https://huggingface.co}
DEST=${DEST:-./models}
MODE=${1:-uncensored}
AC="AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF"
UN="unsloth/Qwen4-35B-A3B-GGUF"

# 名称|仓库|仓库内路径|字节数|落盘相对路径
AD1="ad1|$AC|Qwen4-35B-A3B-Uncensored-AD-IQ3_S-00001-of-00002.gguf|19568091424|src/Qwen4-35B-A3B-Uncensored-AD-IQ3_S-00001-of-00002.gguf"
AD2="ad2|$AC|Qwen4-35B-A3B-Uncensored-AD-IQ3_S-00002-of-00002.gguf|11520258240|src/Qwen4-35B-A3B-Uncensored-AD-IQ3_S-00002-of-00002.gguf"
MMP="mmproj|$AC|mmproj-Qwen4-35B-A3B-F16.gguf|899283104|mmproj-Qwen4-35B-A3B-F16.gguf"
PLE="ple|$UN|UD-IQ3_XXS/Qwen4-35B-A3B-UD-IQ3_XXS-00002-of-00002.gguf|11520258240|ple-UD-IQ4_NL.gguf"
UD1="ud1|$UN|UD-IQ3_XXS/Qwen4-35B-A3B-UD-IQ3_XXS-00001-of-00002.gguf|17214963808|Qwen4-35B-A3B-UD-IQ3_XXS-00001-of-00002.gguf"
UD2="ud2|$UN|UD-IQ3_XXS/Qwen4-35B-A3B-UD-IQ3_XXS-00002-of-00002.gguf|11520258240|Qwen4-35B-A3B-UD-IQ3_XXS-00002-of-00002.gguf"

case "$MODE" in
  --list)       FILES=("$AD1" "$AD2" "$MMP" "$PLE" "$UD1" "$UD2"); LIST_ONLY=1 ;;
  uncensored)   FILES=("$AD1" "$AD2" "$MMP" "$PLE") ;;
  # llamacpp)   FILES=("$AD1" "$AD2") ;;   # 不推荐，默认停用
  censored)     FILES=("$UD1" "$UD2") ;;
  vision)       FILES=("$MMP") ;;
  *) echo "未知模式: $MODE（uncensored | censored | vision | --list）" >&2; exit 2 ;;
esac
LIST_ONLY=${LIST_ONLY:-0}

if [ "$LIST_ONLY" = 1 ]; then
  printf '%-8s %-14s %s\n' NAME BYTES "SOURCE"
  for f in "${FILES[@]}"; do IFS='|' read -r n repo path size rel <<<"$f"
    printf '%-8s %-14s %s/%s/resolve/main/%s\n' "$n" "$size" "$HF" "$repo" "$path"; done
  exit 0
fi

mkdir -p "$DEST"
exec 9>"$DEST/.download.lock"
flock -n 9 || { echo "已有另一个下载进程在写 $DEST（flock）" >&2; exit 1; }

auth=(); [ -n "${HF_TOKEN:-}" ] && auth=(-H "Authorization: Bearer $HF_TOKEN")
for f in "${FILES[@]}"; do
  IFS='|' read -r n repo path size rel <<<"$f"
  out="$DEST/$rel"; mkdir -p "$(dirname "$out")"
  cur=$(stat -c %s "$out" 2>/dev/null || echo 0)
  if [ "$cur" = "$size" ]; then echo "[skip] $n 已完整 ($size)"; continue; fi
  echo "[get ] $n -> $out  ($size bytes)"
  # shellcheck disable=SC2086
  curl -fL --progress-bar --retry 8 --retry-delay 10 -C - "${auth[@]}" ${CURL_OPTS:-} -o "$out.part" "$HF/$repo/resolve/main/$path"
  got=$(stat -c %s "$out.part")
  if [ "$got" != "$size" ]; then echo "[FAIL] $n 大小不符: $got != $size（保留 .part，重跑可续传）" >&2; exit 1; fi
  mv "$out.part" "$out"; echo "[ ok ] $n"
done
echo "全部完成：$DEST"
