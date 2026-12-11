#!/bin/sh
# 在 strata 镜像内运行；仅用 CPU/磁盘，不碰 GPU
set -e
PY=/opt/strata/terminal/python/bin/python3
T=/opt/strata/terminal/tools
W=/work
SRC=$W/src/Qwen4-35B-A3B-Uncensored-AD-IQ3_S-00001-of-00002.gguf
ts(){ date '+%F %T'; }
echo "$(ts) [1/5] trunk view"; [ -f $W/trunk40-AD-IQ3_S.gguf ] || nice -n 19 $PY $T/qwen4_split_gguf.py --gguf $SRC --out $W/trunk40-AD-IQ3_S.gguf.part && mv $W/trunk40-AD-IQ3_S.gguf.part $W/trunk40-AD-IQ3_S.gguf
echo "$(ts) [2/5] pack";       [ -f $W/pack/.done ] || { nice -n 19 $PY $T/iq_pack.py --gguf $W/trunk40-AD-IQ3_S.gguf --out $W/pack --compat-bf16 && touch $W/pack/.done; }
echo "$(ts) [3/5] MTP runtime"; [ -f $W/mtp-rt/.done ] || { nice -n 19 $PY $T/qwen4_mtp_rt.py --gguf $SRC --out $W/mtp-rt --experts native && cp /opt/strata/terminal/data/draft_vocab.bin $W/mtp-rt/ && touch $W/mtp-rt/.done; }
echo "$(ts) [4/5] expert profile"; [ -f $W/expert-profile-40x256.bin ] || $PY -c "import sys; sys.path.insert(0,'/opt/strata/terminal'); from strata_control import qwen4_family as q; q.write_uniform_profile('$W/expert-profile-40x256.bin')"
echo "$(ts) [5/5] sizes"; du -sh $W/* 2>/dev/null; ls -l $W
touch $W/.prepare_done; echo "$(ts) DONE"
