# Qwen4-35B-A3B on a single RTX A4000 (16 GB) — 自托管 AI 服务栈

**OCR + ASR + 翻译 + 带视觉的 256K 上下文 LLM（含无审核版）+ 带鉴权的统一网关与系统信息页**，全部用 Podman 容器化，跑在一台老工作站上。
本仓库是完整的部署过程、脚本、踩坑记录与实测数据。

> **TL;DR (English)** — A podman-compose stack (PaddleOCR, FunASR SenseVoice, LibreTranslate, Qwen4-35B-A3B) behind an nginx gateway
> (Bearer/Basic auth, OpenAI-compatible `/v1`, stable model name, tabbed web UI with a live system-info page) on one **RTX A4000 16 GB**
> (448 GB/s, PCIe 3.0). Measured: llama.cpp 29–57 tok/s → **Strata + MTP 95–133 tok/s** at **256K context**, prefill ≈2,200–2,600 tok/s,
> vision input working, 15.4 GB VRAM used. Docs are in Chinese; scripts and benchmark tables are easy to follow without it.

## 实测亮点（RTX A4000 16GB · Xeon W-2133 · 46GB RAM · PCIe 3.0 x16）

| 方案 | 上下文 | 生成速度 | 读入速度 | 说明 |
|---|---|---|---|---|
| llama.cpp b13070（UD-IQ3_XXS） | 8K | 57 tok/s | ≈290 tok/s | 初版部署 |
| llama.cpp（AD-IQ3_S 无审核，4 槽） | 256K | 29 ~ 35 tok/s | ≈290 tok/s | 上下文越大越慢：1M 时仅 11.5 tok/s |
| Strata 0.2.29（官方 UD-IQ3_XXS，无 MTP） | 64K / 200K | 81 ~ 95 tok/s | ≈2,700 ~ 2,900 tok/s | 有审核 |
| **Strata + MTP（AD-IQ3_S 无审核 + 视觉）← 现行** | **256K** | **95 ~ 133 tok/s** | **≈2,200 ~ 2,600 tok/s** | 并发为排队；21 万 token 提示 97 s |

资源占用（持续推理）：显存 **15.4 / 16 GB**、GPU 99 ~ 100%、核心温度 88°C（140W）→ **84°C（限 125W，速度基本不变）**、
主机内存用 23 ~ 33 / 46 GiB（swap 观察到 5 ~ 6 GiB，需留意）。完整数据与方法见 **[docs/BENCHMARKS.md](docs/BENCHMARKS.md)**。

## 架构

```
浏览器 / OpenAI 客户端 ──► :9100 nginx 网关（Basic/Bearer 鉴权 · /v1 OpenAI 别名 · 统一模型名 · 多 tab Web UI）
                              ├─ /ocr/        → PaddleOCR (PP-OCRv5)          :9101
                              ├─ /asr/        → FunASR SenseVoiceSmall        :9102
                              ├─ /translate   → LibreTranslate (en/zh/ja)     :9103
                              ├─ /llm/ 与 /v1/→ LLM 后端（三选一，GPU 互斥）：
                              │                   · llama.cpp (ai-llm)         :9104
                              │                   · Strata 官方有审核版          :9105
                              │                   · Strata 无审核版 + MTP + 视觉 :9105
                              └─ /sysinfo     → 宿主 ai-sysinfo 服务（CPU/内存/GPU/温度）:9107
```

Web 页面（`/`）：OCR / ASR / 翻译 / 大模型对话 / **系统信息** 五个 tab（hash 路由，系统信息每次打开都会刷新）。

## 仓库结构

| 路径 | 内容 |
|---|---|
| `stack/` | podman-compose 编排：网关、OCR、ASR、翻译、（llama.cpp 服务在 compose 中默认注释，`llm/` 保留作对照）、`sysinfo/`，以及一键部署脚本 `deploy.sh` |
| `strata/` | Strata 运行时脚本：GPU 直通参数、无审核版启动/准备脚本、基准测试脚本、功耗限制 unit |
| `scripts/` | `download-models.sh`：模型下载（断点续传、字节数校验）；`render-gateway-conf.sh`：渲染含密钥的 nginx.conf（密钥不入库） |
| `docs/BENCHMARKS.md` | **上下文大小 / token 速度 / 硬件占用**的全部实测数据 |
| `docs/DEPLOY_LESSONS.md` | 每条「现象 → 根因 → 解法」的踩坑记录（镜像源、Paddle/LibreTranslate、GPU 直通、GGUF 分卷、nginx、systemd…） |
| `docs/STRATA_UNCENSORED.md` | 在 Strata 上跑无审核 Qwen4-35B-A3B 的转换与部署配方 |
| `docs/OPERATIONS.md` | 鉴权、统一模型名、后端切换/回滚、功耗限制、用量统计、公网暴露、已知限制 |

## 快速开始

前提：Linux + Podman（rootful）+ podman-compose；NVIDIA 驱动已装；一块 16GB 左右的 NVIDIA 卡。

```bash
# 1) OCR / ASR / 翻译 / 网关（默认不含 LLM，LLM 见第 3 步；需 llama.cpp 对照时：取消 compose 中 llm 注释，
#    并 WITH_LLAMACPP=1 ./stack/deploy.sh up，会额外下载约 31GB）
export HOST=<目标主机 IP> TARGET_USER=<有 sudo 的用户> SSHPASS=<密码>   # 建议改成密钥登录
./stack/deploy.sh up && ./stack/deploy.sh status

# 2) 渲染网关配置（含密钥，生成后同步到目标机 /opt/ai-stack/gateway/nginx.conf）
HOST_IP=<目标主机 IP> GATEWAY_KEY=$(openssl rand -hex 16) STRATA_KEY=<Strata Key> SYSINFO_KEY=$(openssl rand -hex 24) \
  scripts/render-gateway-conf.sh

# 2.5) 下载模型（不随仓库分发；国内加 HF_ENDPOINT=https://hf-mirror.com；--list 只看清单）
HF_ENDPOINT=https://hf-mirror.com DEST=/opt/strata/unc scripts/download-models.sh uncensored   # ≈ 43GB

# 3) 想要更快 + 无审核 + 视觉：按 docs/STRATA_UNCENSORED.md 准备文件并 `bash strata/run_uncensored.sh`
# 4) 系统信息服务：stack/sysinfo/ → /opt/ai-stack/sysinfo/，装 ai-sysinfo.service
# 5) 验证：export AI_GW_KEY=<网关 Key>; ./stack/deploy.sh verify
```

OpenAI 兼容调用：

```bash
curl http://<HOST>:9100/v1/chat/completions -H "Authorization: Bearer <GATEWAY_KEY>" -H "Content-Type: application/json" \
  -d '{"model":"qwen4-35b-a3b","messages":[{"role":"user","content":"你好"}],"max_tokens":300}'
```

## 重要结论（踩出来的）

1. **16GB 卡跑 35B-A3B 的关键是 MoE 专家调度，而不是更大的显存**：同一块卡，Strata + MTP 比 llama.cpp 快 2 ~ 3 倍、读入快约 10 倍。
2. **上下文不是越大越好**：llama.cpp 上 1M 上下文能启动，但速度跌到 11.5 tok/s；256K 是速度与长度的折中。
3. **llama.cpp 的 MTP 在这块卡上没有净收益**（显存已被权重占满）；Strata 的 MTP 接受率 ≈73 ~ 80%，收益明显。
4. **不要手写 `-ngl 99`**：会禁用 llama.cpp 的 auto-fit，直接 OOM。
5. **官方 Strata 镜像 `latest` 太旧**，要用 `0.2.29-cuda13`；服务器上不了 huggingface.co 要设 `HF_ENDPOINT`。
6. 网关层统一模型名，前端/客户端配置永远不用跟着后端变。

## 已知限制 / 免责声明

- **没有图像生成**（只有图像理解）；视频需先抽帧。详见 `docs/OPERATIONS.md` 第 8 节。
- Strata 一次一个序列，**并发是排队**；内存/swap 偏紧时要关注。
- 无审核模型输出不受常规安全对齐约束，**请自行承担使用责任、遵守当地法律，不要在无鉴权的情况下暴露到公网**（本栈默认全站鉴权，但共用单一 Key）。
- 数据来自一台具体机器的一次性测量，不是严格基准；社区报告里的"16GB 卡 200 tok/s+"多来自带宽更高的卡与 PCIe 4/5 平台。
- 模型权重与第三方引擎（llama.cpp、Strata、PaddleOCR、FunASR、LibreTranslate 等）各有其许可证，本仓库只含脚本与文档。
- 配方依赖的社区工作：Strata（Niko1221/Strata）与其 issue #8110 的转换配方（eSPiYa）、AtomicChat / Unsloth 的 GGUF。

## 许可证

[MIT](LICENSE)（仅限本仓库中的脚本与文档）。
