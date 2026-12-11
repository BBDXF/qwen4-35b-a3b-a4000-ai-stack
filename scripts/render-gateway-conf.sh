#!/usr/bin/env bash
# 由模板生成真实的 nginx.conf（含密钥，已被 .gitignore 忽略，别提交！）
#   HOST_IP            网关容器能访问到的宿主机 IP（Strata:9105 / sysinfo:9107 在宿主上）
#   GATEWAY_KEY        对外 Key（浏览器 Basic admin:<key>，API 客户端 Authorization: Bearer <key>）
#   STRATA_KEY         Strata 的 API Key（网关到 Strata 之间用）
#   SYSINFO_KEY        sysinfo 服务的内部密钥
# 用法: HOST_IP=10.0.0.5 GATEWAY_KEY=$(openssl rand -hex 16) ... ./render-gateway-conf.sh
set -euo pipefail
: "${HOST_IP:?}" "${GATEWAY_KEY:?}" "${STRATA_KEY:?}" "${SYSINFO_KEY:?}"
HERE=$(cd "$(dirname "$0")" && pwd)
T="$HERE/../stack/gateway/nginx.conf.template"; OUT="$HERE/../stack/gateway/nginx.conf"
B64=$(printf 'admin:%s' "$GATEWAY_KEY" | base64 -w0)
sed -e "s#__HOST_IP__#${HOST_IP}#g" -e "s#__GATEWAY_KEY_BASIC_B64__#${B64}#g" \
    -e "s#__GATEWAY_KEY__#${GATEWAY_KEY}#g" -e "s#__STRATA_KEY__#${STRATA_KEY}#g" \
    -e "s#__SYSINFO_KEY__#${SYSINFO_KEY}#g" "$T" > "$OUT"
chmod 640 "$OUT"; echo "wrote $OUT"
