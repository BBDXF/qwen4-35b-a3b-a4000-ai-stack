#!/bin/bash
# 无审核版 Strata 测试：128K / 256K。结束后恢复原 strata-test。
set -u
KEY=$(cat /opt/strata/apikey); GPU=$(bash /opt/strata/gpu_args.sh)
IMG=ghcr.io/niko1221/strata:0.2.29-cuda13
mkdir -p /opt/strata/unc/cfg /opt/strata/unc/logs
mkcfg(){ # $1 = max-context
python3 - "$1" <<'PY'
import json,sys
ctx=int(sys.argv[1])
c=json.load(open('/opt/strata/data/install/strata-qwen4-35b-a3b-ud-iq3_xxs.json'))
U='/unc'
c['args']=["--pack",U+"/pack","--native",U+"/trunk40-AD-IQ3_S.gguf","--native-dense-gguf",U+"/trunk40-AD-IQ3_S.gguf",
 "--ple-gguf",U+"/ple-UD-IQ4_NL.gguf","--expert-profile",U+"/expert-profile-40x256.bin","--expert-cache","auto",
 "--prefill","4096","--vram-reserve-mib","512","--kv","int8","--mtp",U+"/mtp-rt","--spec","3","--spec-min-p","0.5",
 "--max-context",str(ctx),"--kv-resident","32768"]
c['args_written']=c['args']
c['tokenizer']=U+"/pack/tokenizer"
c['model_name']="qwen4-35b-a3b"
c['drafting']="auto"; c['qwen4_mtp_spec']=3
c['log']="/unc/logs/engine.log"
c.pop('own_gguf_dir',None)
json.dump(c,open('/opt/strata/unc/cfg/strata-unc.json','w'),indent=1)
PY
}
start(){ # $1 = ctx
  podman rm -f strata-unc >/dev/null 2>&1
  mkcfg $1
  podman run -d --name strata-unc $GPU -p 9106:8080 --ulimit memlock=-1:-1 --shm-size 2g --stop-timeout 120 \
    -v /opt/strata/unc:/unc -v /opt/strata/unc_data:/data --entrypoint sh $IMG -c \
    "cd /opt/strata/terminal && exec /opt/strata/terminal/python/bin/python3 serve/server.py --engine strata --config /unc/cfg/strata-unc.json --host 0.0.0.0 --port 8080 --parallel 1 --api-key $KEY" >/dev/null
  for i in $(seq 1 90); do sleep 5
    c=$(curl -s -o /dev/null -w '%{http_code}' -m 5 -H "Authorization: Bearer $KEY" http://127.0.0.1:9106/v1/models); [ "$c" = 200 ] && { echo "ready after $((i*5))s"; return 0; }
    podman ps -q -f name=strata-unc | grep -q . || { echo "CONTAINER EXITED"; podman logs strata-unc 2>&1 | tail -30; return 1; }
  done; echo "TIMEOUT"; podman logs strata-unc 2>&1 | tail -30; return 1
}
bench(){ python3 /opt/strata/unc/bench.py "$@"; }   # 仓库里的 bench_full.py 安装为 /opt/strata/unc/bench.py
echo "##### stop production strata-test"; podman stop strata-test >/dev/null; sleep 3
for CTX in 131072 262144; do
  echo; echo "################ CONTEXT $CTX ################"
  if start $CTX; then
    nvidia-smi --query-gpu=memory.used --format=csv,noheader | head -1; free -g | sed -n 2p
    podman exec strata-unc sh -c 'grep -hE "engine started|mtp|MTP" /unc/logs/engine.log 2>/dev/null | head -5' | cut -c1-400
    bench $CTX
    podman exec strata-unc sh -c 'grep -hE "drafts accepted" /unc/logs/engine.log | tail -3' 2>/dev/null | cut -c1-240
  fi
done
podman rm -f strata-unc >/dev/null 2>&1
echo; echo "##### restore production strata-test"; podman start strata-test >/dev/null
for i in $(seq 1 60); do sleep 5; c=$(curl -s -o /dev/null -w '%{http_code}' -m 5 http://127.0.0.1:9100/llm/v1/models -H "Authorization: Bearer $(cat /opt/ai-stack/gateway/api_key.txt)"); [ "$c" = 200 ] && break; done; echo "gateway=$c"
echo ALLDONE
