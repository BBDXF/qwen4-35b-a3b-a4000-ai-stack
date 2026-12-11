# 基础镜像用 Ubuntu 24.04 而非 debian bookworm：
# llama.cpp b13070 官方预编译包要求 glibc>=2.38、GLIBCXX>=3.4.32，
# bookworm(2.36/3.4.30) 跑不起来；Ubuntu 24.04 = glibc 2.39 + libstdc++ GLIBCXX_3.4.32
FROM docker.io/library/ubuntu:24.04

# llama.cpp CUDA 官方预编译包（b13070 >= Qwen4 支持门槛 b12969）
# 构建前 deploy.sh 会把 llama.tar.gz 解压到 build/（远端准备）
# 驱动库不打进镜像：运行时由 compose 挂 /opt/nvidia-host-libs 并在 entrypoint 软链
COPY build/llama-b13070/ /opt/llama/

RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      ca-certificates curl libgomp1 \
 && rm -rf /var/lib/apt/lists/*

COPY entrypoint.sh /entrypoint.sh
RUN chmod +x /entrypoint.sh

EXPOSE 9104
ENV LD_LIBRARY_PATH=/usr/lib/x86_64-linux-gnu
ENTRYPOINT ["/entrypoint.sh"]
