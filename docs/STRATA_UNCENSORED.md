# 在 Strata 上跑无审核 Qwen4-35B-A3B（AtomicChat AD-IQ3_S）

> 配方来自 Strata issue #8110（作者 eSPiYa）并在 RTX A4000 16GB 上复现、调整。
> **模型权重不随本仓库分发**，请自行从 Hugging Face 获取并遵守其许可证（Qwen 为 Apache-2.0；无审核版的使用责任在使用者）。

## 为什么要自己转换

Strata 的 Qwen4 GGUF 路径（形态 `q4_lite`）不能直接读 llama.cpp 布局的 GGUF，它需要：

| 需要的东西 | 原因 |
|---|---|
| 主干视图（`--native` / `--native-dense-gguf`） | llama.cpp 布局是 41 块（含 MTP 块 `blk.40`）且张量是融合的；引擎要 40 块主干、融合张量拆开、不含 MTP 与 PLE |
| pack（`--pack`） | 小张量的引擎浮点形式 + 分词器 |
| PLE 表（`--ple-gguf`） | 引擎只认 **IQ4_NL 或 Q8_0**；AtomicChat 存的是 **Q4_0** → 本仓库借用 Unsloth shard2（同一张表，IQ4_NL） |
| MTP 运行时（`--mtp`） | 引擎读 `dense.bin`+`experts.bin` 目录，可由文件自带的 `blk.40.*` 生成，无需下载 |
| 专家 profile | 合成的均匀 40×256 路由表，不是模型数据 |

## 所需文件

一键下载：`HF_ENDPOINT=https://hf-mirror.com DEST=/opt/strata/unc scripts/download-models.sh uncensored`（≈43GB；断点续传、精确字节数校验；`--list` 仅列清单；`censored`/`vision` 模式见脚本头部；llama.cpp 路线不推荐，脚本中默认注释）。文件明细：

- `AtomicChat/Qwen4-35B-A3B-Uncensored-GGUF`：`...-AD-IQ3_S-00001-of-00002.gguf`（19,568,091,424 字节）、`...-00002-of-00002.gguf`（11,520,258,240 字节）、`mmproj-Qwen4-35B-A3B-F16.gguf`（899,283,104 字节，视觉）
- PLE 替代：Unsloth `Qwen4-35B-A3B-UD-IQ3_XXS-00002-of-00002.gguf`（11,520,258,240 字节；与 AtomicChat shard2 同尺寸，内容为 IQ4_NL 的同一张表）
- 国内网络用 `https://hf-mirror.com/...resolve/main/...` 下载并**校验精确字节数**（`curl -C -` 断点续传）

## 步骤

```bash
# 1) 目录
sudo mkdir -p /opt/strata/unc/src /opt/strata/unc_data
#    把 AD-IQ3_S 两个分卷硬链接成规范名放进 /opt/strata/unc/src（llama 风格分卷名；硬链接而非软链）
#    PLE：ln -f <Unsloth shard2> /opt/strata/unc/ple-UD-IQ4_NL.gguf

# 2) 拉官方镜像（注意是 0.2.29，不是 latest）
podman pull ghcr.io/niko1221/strata:0.2.29-cuda13

# 3) 生成主干视图 / pack / MTP / profile（纯 CPU，约 1 分钟，可重复运行）
sudo install -m755 strata/prepare.sh /opt/strata/unc/prepare.sh
podman run --rm --memory 8g --cpus 3 --entrypoint sh -v /opt/strata/unc:/work \
  ghcr.io/niko1221/strata:0.2.29-cuda13 -c 'sh /work/prepare.sh'

# 4) 视觉编码文件放到 /opt/strata/unc/mmproj-Qwen4-35B-A3B-F16.gguf
# 5) 配置：strata/strata-unc.json.example → /opt/strata/unc/cfg/strata-unc.json
#    （补上 "vision" 块，见下）；Strata API Key 写进 /opt/strata/apikey（600）
# 6) 启动
sudo bash strata/run_uncensored.sh
```

`vision` 块与 `--vision` 参数（视觉跑 CPU，不占显存）：

```json
"vision": {"exe": "/opt/strata/components/shapes/q4_lite/engine/0.1.77-linux-x86_64-cuda-cuda13/strata-vision",
           "mmproj": "/unc/mmproj-Qwen4-35B-A3B-F16.gguf", "model": "/unc/trunk40-AD-IQ3_S.gguf",
           "gpu": false, "max_tokens": 300, "threads": 6}
```

## 关键参数（16GB 卡的安全值）

`--kv int8 --kv-resident 32768 --prefill 4096 --vram-reserve-mib 512 --spec 3 --spec-min-p 0.5 --expert-cache auto --max-context 262144`

- `--kv-resident` **别调大**：社区实测 65536 会把显存挤满、专家缓存归零，速度崩 20 倍以上。
- `--mtp ... --spec ...` 必须写进 `args`（自定义构建不会自动启用）。
- 上下文 128K 与 256K 速度几乎相同，直接用 256K。

## 验证

```bash
curl -s -H "Authorization: Bearer $STRATA_KEY" http://127.0.0.1:9105/health   # images:true / loaded:true
python3 strata/bench_quick.py            # 速度（读 /opt/ai-stack/gateway/api_key.txt，经网关）
python3 strata/vision_test.py            # 四色块视觉自检（需先改好 URL/Key 路径）
```

## 已知限制 / 注意

- 引擎一次一个序列：**多人并发是排队**。
- `model_name` 不能直接写成 `qwen4-35b-a3b`（会撞已知家族名、丢 `--pack`），对外名字用网关 `sub_filter` 统一。
- 无审核抽查要给足 `max_tokens`（≥5000），否则思考吃光会得到空 content。
- 这是社区配方 + 第三方引擎：版本变化快，升级前先在测试容器里验证。
