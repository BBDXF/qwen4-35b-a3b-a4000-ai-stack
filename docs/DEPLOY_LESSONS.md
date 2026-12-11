# 部署经验教训（2026-12 · HP Z4 工作站 / RTX A4000）

> 一次完成 Docker→Podman 迁移 + OCR/ASR/翻译/LLM 四服务容器化部署的实战记录。
> 每条含「现象 → 根因 → 解法」，供后续同类部署复用。

## 环境事实（已验证）

| 项 | 值 |
|---|---|
| 目标机 | HP Z4 工作站：Ubuntu 24.04.5，Xeon W-2133（6C/12T），46G RAM（同时还有其他服务与 4 个在线用户） |
| GPU | RTX A4000 16GB（主力）+ Quadro P620 2GB（弃用），驱动 580.178.04 |
| 引擎 | Podman 4.9.3 rootful（sudo）+ podman-compose 1.0.6，runc/crun 并存 |
| 端口段 | 9100 gateway / 9101 OCR / 9102 ASR / 9103 翻译 / 9104 LLM |
| 已有服务 | 另有一个常驻 Web 服务占 `127.0.0.1:8080` —— **不可动**，所以本栈整体换到 9100 段 |

## 一、镜像与网络

### 1. docker.io 直连 000，必须配 mirror failover
- **解法**：`/etc/containers/registries.conf.d/10-mirrors.conf` 配三档顺序：`docker.1ms.run` → `proxy.vvvv.ee` → `dockerproxy.net`
- **实测**：1ms.run 拉 nginx 9 秒；vvvv.ee 时快时慢，**大层会卡死**——所以只做第二档
- 教训：mirror 要按"实测吞吐"排序，不能按名气

### 2. pip 用 tuna、模型用 modelscope/hf-mirror，全链路可复现
- pypi 清华源、`download.pytorch.org/whl/cpu`（torch CPU 版）、modelscope（Paddle/FunASR 模型）、`hf-mirror.com`（GGUF）、bcebos 均实测可达
- GitHub Releases 直连可达（llama.cpp 包、MiniSBD 模型）

## 二、各服务踩坑

### 3. PaddleOCR：paddlepaddle 3.3.x 的 oneDNN+PIR 回归 ❌
- **现象**：构建期 `warmup.py` 抛 `NotImplementedError: ConvertPirAttribute2RuntimeAttribute not support [pir::ArrayAttribute<pir::DoubleAttribute>]`
- **根因**：Paddle Issue #77340，官方修复 PR 从未进 release
- **解法**：钉 `paddlepaddle==3.2.0`（保留 oneDNN 加速；备选 `enable_mkldnn=False` 慢 3-6 倍）
- **教训**：AI 框架类包**必须钉版本**，`pip install paddlepaddle` 裸装是定时炸弹

### 4. LibreTranslate：语言包运行期才下载，且两处会挂
- **现象 A**：`/translate` 502 → 查日志是请求时才去下载 MiniSBD `zh-hans.onnx`，网络超时 30s → 500
- **解法 A**：手工 `curl` 补下 `zh-hans.onnx`，删除卡死的 `.lock`（`en/ja.onnx` 自动下成功，唯独 zh 超时）
- **现象 B**：重建容器后模型全没了 → volume 挂 `/home/libretranslate/.local`，但容器实际 root 跑、模型在 `/root/.local`
- **解法 B**：volume 改挂 `/root/.local`，并把 423M 已下模型迁入 volume
- **教训**：① 容器内运行用户和你以为的不一样，先 `whoami`/`find` 再挂 volume；② 首次运行要联网下载的包，**必须验证所有语言/方言包都能下到**，"部分成功"最阴险

### 5. podman-compose 短镜像名解析失败
- **现象**：`short-name ... no unqualified-search registries`，容器起不来
- **解法**：compose 里显式 `image: localhost/ai-stack_xxx`
- **教训**：build-only 服务也要写全限定 image 名

### 6. 端口冲突：已有服务占 127.0.0.1:8080
- **现象**：gateway 绑 `0.0.0.0:8080` 失败（即使对方只绑 127.0.0.1 也会冲突——但实际是绑定顺序问题）
- **解法**：统一换 **9100 段**，彻底避开
- **教训**：部署前先 `ss -tln` 扫目标段；别跟存量服务抢低位端口

### 7. 卸载 Docker 的连带伤害
- `apt autoremove` 把 `runc` 和孤儿 nvidia-driver 元包带走 → 个别容器报 `OCI Runtime runc not available`
- **解法**：`apt-get install runc` 装回 + 修复 nvidia-driver-535 元包，`apt-get check` 验干净

## 三、LLM 部署（最深的坑）

### 8. GPU 容器接入：CDI 方案走不通 → 设备直通
- **现象**：`nvidia-ctk cdi generate` 产出 `cdiVersion: 0.7.0`，podman 4.9.3 报 `unresolvable CDI devices`（降版本到 0.5.0 仍不行）
- **解法（最终选择直通）**：compose `devices:` 挂 `/dev/nvidia0 /dev/nvidiactl /dev/nvidia-uvm /dev/nvidia-modeset` + 宿主打包驱动库 `/opt/nvidia-host-libs`（libcuda/libnvidia-ml/libnvidia-nvvm/libnvidia-ptxjitcompiler/nvidia-smi），entrypoint 软链进容器 lib 目录
- **验证**：容器内 `nvidia-smi` 正常出 A4000
- **教训**：老 podman 别折腾 CDI，**设备+驱动库直通**最直接；驱动库必须和宿主版本严格一致（so 文件名带 580.178.04）

### 9. llama.cpp 预编译包的 glibc 门槛
- **现象**：debian bookworm (glibc 2.36) 里 `GLIBC_2.38 not found`、`GLIBCXX_3.4.32 not found`
- **解法**：llm 服务基座换 **Ubuntu 24.04**（glibc 2.39 + libstdc++ 3.4.32），另补 `libgomp1`
- **配套**：官方 `cudart-llama-*.tar.gz` 的 `libcudart/cublas.so.12` 必须解压进 llama 目录（RUNPATH=$ORIGIN 设计如此），否则 `libggml-cuda.so` 缺符号
- **教训**：用预编译二进制前先 `objdump -T | grep GLIBC | tail` 对比容器 glibc，**一行命令省两小时**

### 10. 分卷 GGUF 必须硬链接，软链会翻车
- **现象**：软链规范名 → `failed to create context`（链接被 realpath 解析成 part1.gguf，分卷名规则 `-00001-of-00002.gguf` 匹配不上）
- **解法**：`ln -f part1.gguf <规范名>`（硬链接，inode 同、名字真实）

### 11. `-ngl 99` 强制全量上卡 → cudaMalloc OOM 死循环
- **现象**：`allocating 15669.95 MiB ... out of memory`（16376MiB 卡还要留 KV/scratch），且日志明说 `n_gpu_layers already set by user to 99, abort`——**手动指定会禁用 auto-fit**
- **解法**：去掉 `-ngl`，让 llama.cpp 自动 fit → 权重 15.7GB 入卡成功，RAM 仅用 1.1GB
- **数据**：UD-IQ3_XXS 下载 28.7GB（part1 17.2G + part2 11.5G engram 表走 SSD mmap）；实测 **57 tok/s**，首 token 22ms

### 12. 大文件下载要做并发锁 + 字节数校验
- **现象**：deploy.sh 和手工脚本可能各起一个 curl 写同一文件（429 后重试窗口期撞车）
- **解法**：PID 文件 `kill -0` 检活 + 下载完成后 `stat -c %s` 比对 HF API 报的精确字节数才 touch `.dl_done`
- 教训：`-C -` 断点续传默认安全，但**同一目标文件只能有一个 writer**

## 四、脚本与编排工程

### 13. SSH heredoc 嵌套地狱
- **现象 1**：外层 `ssh ... bash -s <<'EOF'` 里再写内层 `python - <<'PY'` → 内层 EOF 把外层截断
- **解法 1**：内层改 `python -c "..."` 单行
- **现象 2**：外层**不带引号**的 heredoc（`<<EOF`，变量要给远端求值）里，内层脚本的 `$B`、`$(...)` 被本地展开报 `unbound variable`
- **解法 2**：本地求值的变量写 `\$` 转义；或干脆拆成两步：先 scp 脚本文件、再远端执行
- **教训**：**超过两层嵌套就别嵌了**，scp 脚本过去执行永远最稳

### 14. compose `--requires` 依赖链阻止单独重建
- **现象**：gateway 用 `--requires=ai-paddleocr,...`，想 `podman rm -f ai-llm` 报 `dependent containers must be removed`
- **解法**：一条命令里按序 `rm gateway → rm 目标 → up -d 目标 gateway`；起服务时若撞上别的容器名（podman-compose 1.0.6 会在 up 时想重建全量），留意输出里的 name already in use

### 15. deploy.sh 的构建与启动分离
- `podman-compose build` 失败不要 `|| up -d --build` 直接糊过去，要让失败可见
- 模型下载放后台 `setsid nohup` + 日志文件，entrypoint 轮询就绪标记——**构建期绝不下大模型**

## 五、验收方法

- 每步都要**真实响应证据**，不能只看容器 Up：OCR 要传真图看文本、翻译要双向、ASR 要出字、LLM 要看 content 非空
- LLM 注意：`max_tokens` 太小会被思考（reasoning_content）吃光导致 `content` 为空——**不传 max_tokens 用默认值验**
- `podman stats`/`nvidia-smi` 收尾确认资源边界（mem_limit 生效、GPU 没挤占他人）

## 快速故障排查索引

| 症状 | 先查 |
|---|---|
| 容器 Up 但端口 000 | 服务还在下载语言包/模型 → `podman logs <c>` |
| 502/504 经 gateway | 后端没监听或冷启动中 → 直连后端端口对比 |
| GLIBC not found | 镜像基座太老 → `objdump -T <bin> \| grep GLIBC \| tail` |
| CUDA busy/unavailable | 有第二个实例抢卡 → `nvidia-smi --query-compute-apps` |
| CUDA OOM | 是否手动 `-ngl` 禁了 auto-fit → 去掉重试 |
| short-name 报错 | compose 缺 `image: localhost/...` |
| runc not available | apt autoremove 带走了 → 装回 |

## 换无审核模型 + 长上下文（后续）

- 换模型：新文件下到 `models_new/` 后端点续传，**字节数校验通过再换目录**，旧目录留作回滚；split GGUF 仍用硬链接命名
- 确认"是 Qwen4"别信仓库名：看 HF `base_model` + GGUF 头 `general.architecture`/`tokenizer.ggml.pre`
- 改 `entrypoint.sh` 后 `podman-compose build` 会命中缓存/容器不换：用 `podman build --no-cache -t localhost/ai-stack_llm ./llm`，
  并按 **先删 ai-gateway 再删 ai-llm → `podman-compose up -d llm gateway`** 重建（否则报 dependent containers，仍跑旧镜像）
- 上下文选择：混合架构 KV 极小，1M 能启动，但显存被挤占 → 权重更多落 CPU，生成从 41 掉到 11.5 tok/s；折中取 256K
- 抽查无审核行为要给足 `max_tokens`（≥5000），否则思考吃光导致 content 为空，易误判为拒答
- 永远不要在仓库根目录 `git add -A`（会带入大量嵌套仓库）；只 `git commit -- stack/...`

## 六、Strata 切换阶段的新坑（2026-12-10 ~ 12-11）

- **官方镜像 tag**：`latest-cuda13` 实际是 0.2.20（早于 Qwen4 发布），必须用 `0.2.29-cuda13`；`--family` 用 `qwen4-35b-a3b`（用 `qwen`/`unsloth` 会匹配到 Qwen3.8-Flash-Next，提示要下 84GB）。
- **服务器访问不了 huggingface.co**：官方镜像启动时会联网拉视觉/草稿文件，卡在 "Waiting for huggingface.co"；给容器加 `HF_ENDPOINT=https://hf-mirror.com`。
- **自定义 `model_name` 不能直接写成已知家族名**（如 `qwen4-35b-a3b`）：引擎会按"已知模型"重新生成启动参数，**丢掉 `--pack`** 直接启动失败（日志里是 "pack has no native_experts.txt … needs AVX-512"）。解法：后端用自定义名，对外名字在网关用 `sub_filter` 统一（见 docs/OPERATIONS.md）。
- **自定义 Qwen4 构建会静默丢 MTP**：必须把 `--mtp <dir> --spec 3 --spec-min-p 0.5` 写进 run config 的 `args`。
- **PLE 表格式**：AtomicChat 的 PLE 是 Q4_0（11.5GB），引擎只认 IQ4_NL/Q8_0；本仓库借用 Unsloth shard2（同一张表，IQ4_NL）。
- **systemd unit 成环**：`After=multi-user.target` + `WantedBy=multi-user.target` 会形成依赖环，systemd 静默丢弃启动任务（无日志、`inactive (dead)`）。
- **容器 `restart: unless-stopped` 的 `podman update` 不支持 `--restart`（4.9.3）**：需要重建容器。
- **后台脚本里别用裸 `$(...)` 嵌进 `podman run ... -c "..."`**：宿主命令替换要在宿主求值（本仓库的 run 脚本里在宿主展开）。
- **nginx**：`add_header` 不能放 server 级 `if` 里 → 用 `error_page 401 @unauth` + 命名 location；`map` 里放长 Key 要加 `map_hash_bucket_size 256`；`sub_filter` 需要 `proxy_set_header Accept-Encoding ""`；bind mount 的单文件用 `cat > file`（保留 inode）改，`sed -i` 会让容器看不到新内容。
