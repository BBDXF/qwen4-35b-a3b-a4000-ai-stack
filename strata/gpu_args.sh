#!/usr/bin/env bash
# 输出 podman 的 GPU 设备直通参数（不用 CDI：podman 4.9.3 读不了新版 nvidia-ctk 生成的 CDI spec）。
# 用法: GPU=$(bash gpu_args.sh); podman run $GPU ...
# 前提：宿主驱动库已打包到 $NV_LIBS（默认 /opt/nvidia-host-libs，里面放 libcuda.so.1 / libnvidia-ml.so.1 /
# libnvidia-ptxjitcompiler.so.1 / libnvidia-nvvm.so.4 及 nvidia-smi 的真实文件或链接，版本必须与宿主驱动一致）。
set -euo pipefail
NV_LIBS=${NV_LIBS:-/opt/nvidia-host-libs}
LIB=/usr/lib/x86_64-linux-gnu
args=(--device /dev/nvidia0 --device /dev/nvidiactl --device /dev/nvidia-uvm --device /dev/nvidia-uvm-tools)
for lib in libcuda libnvidia-ml libnvidia-ptxjitcompiler libnvidia-nvvm; do
  for so in "$NV_LIBS/$lib.so.1" "$NV_LIBS/$lib.so.4"; do
    [ -e "$so" ] && args+=(-v "$(readlink -f "$so"):$LIB/$(basename "$so"):ro")
  done
done
[ -e "$NV_LIBS/nvidia-smi" ] && args+=(-v "$NV_LIBS/nvidia-smi:/usr/bin/nvidia-smi:ro")
echo "${args[@]}"
