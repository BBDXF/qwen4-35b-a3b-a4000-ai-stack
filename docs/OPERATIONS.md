# 运维手册

## 1. 网关鉴权（9100）

全站（页面 / OCR / ASR / 翻译 / LLM / 系统信息）都要带 Key：

- 浏览器：Basic 登录，用户名固定 `admin`，密码 = 网关 Key
- API 客户端：`Authorization: Bearer <网关 Key>`（OpenAI SDK 的 `api_key` 填它）
- OpenAI base URL：`http://<HOST>:9100/v1`（或 `/llm/v1`）

`stack/gateway/nginx.conf.template` 里是占位符，用 `scripts/render-gateway-conf.sh` 渲染出真实 `nginx.conf`（已被 `.gitignore`）：

```bash
HOST_IP=<宿主 IP> GATEWAY_KEY=$(openssl rand -hex 16) \
STRATA_KEY=$(cat /opt/strata/apikey) SYSINFO_KEY=$(cat /opt/ai-stack/sysinfo/key) \
  scripts/render-gateway-conf.sh
```

换 Key：重新渲染 → 同步到服务器 → `podman exec ai-gateway nginx -s reload`。
注意 compose 单文件 bind mount：用 `cat new > old` 就地改（保留 inode），`sed -i` 会让容器看不到变化。
**所有人共用一个 Key，没有按用户区分**；需要的话在 `map` 里加多条 Key 并在日志里区分。

## 2. 统一对外模型名

不管后端是 llama.cpp 还是 Strata（真实名字不同），网关 `/v1/` 与 `/llm/` 用 `sub_filter` 把响应里的后端真实名改成 `qwen4-35b-a3b`
（`/models` 的 id、非流式响应与 SSE 流里的 `model` 字段都会改写），前端和各类客户端永远用这一个名字。
换后端/变体时：在 `nginx.conf.template` 两处 location 各加一行 `sub_filter '<后端真实名>' 'qwen4-35b-a3b';` 并 reload。
（Strata 自定义配置的 `model_name` **不要**直接改成 `qwen4-35b-a3b`，会触发引擎丢 `--pack`，见 DEPLOY_LESSONS。）

## 3. 后端切换 / 回滚（GPU 只有一块，三个后端互斥）

| 后端 | 启动 | 停止 |
|---|---|---|
| llama.cpp（`ai-llm`，9104） | `podman start ai-llm` | `podman stop ai-llm` |
| Strata 有审核官方版（`strata-test`，9105） | `bash strata/run_official.sh` | `podman stop strata-test` |
| Strata 无审核版（`strata-unc`，9105） | `bash strata/run_uncensored.sh` | `podman stop strata-unc` |

切换步骤：停掉占 GPU 的那个 → 启动目标 → 把网关 `/llm/`、`/v1/` 的 `proxy_pass` 指到对应端口（llama.cpp 用容器网络 `llm:9104`，
Strata 用 `http://<HOST_IP>:9105`，并带 `proxy_set_header Authorization "Bearer <Strata Key>"`）→ reload。
重建 llama.cpp 镜像要**先删 gateway 再删 llm**，再 `podman-compose up -d llm gateway`（compose 依赖链）。

## 4. GPU 功耗上限（散热）

A4000 满载 88°C 且顶着 140W；限制到 125W 后 ≈84°C、速度基本不变：

```bash
sudo install -m644 strata/gpu-power-limit.service /etc/systemd/system/   # 先把 GPU-REPLACE-WITH-YOUR-UUID 换成 `nvidia-smi -L` 的 UUID
sudo systemctl daemon-reload && sudo systemctl enable --now gpu-power-limit
```

注意：unit 里**不要**写 `After=multi-user.target`（与 `WantedBy=multi-user.target` 成环，会被 systemd 静默丢弃）。

## 5. 系统信息页（/sysinfo）

`stack/sysinfo/sysinfo.py`（仅标准库）+ `ai-sysinfo.service`：读 `/proc`、`/sys/class/hwmon`、`nvidia-smi`，输出 CPU/内存/GPU/磁盘/温度 JSON；
只接受网关注入的 `X-Sysinfo-Key`（直连返回 403）。网页「系统信息」tab 每次打开都会请求一次。

## 6. Token 用量统计

Strata 自带 `GET /metrics`（需 Strata Key）：累计请求数、输入/输出 token、缓存复用、草稿接受数、每请求明细（最近若干条）、GPU/CPU/内存实时数据。
**仅存内存，容器重启清零，也不区分用户**。需要长期统计可定时拉取 `/metrics` 落盘（未内置）。

## 7. 公网暴露（可选，示例）

用 frp 之类把 9100 转出去时：**务必先开网关鉴权**（第 1 节）并走 HTTPS；示例（占位符）：

```ini
[common]
server_addr = <frp 服务器>
server_port = <端口>
user = <你的用户标识>

[ai_gateway]
type = tcp
local_ip = 127.0.0.1
local_port = 9100
remote_port = <分配的远程端口>
```

部分托管型 frp（如 Sakura）要求**先在面板创建隧道**，且开启"自动 HTTPS"时只能用 https 访问（http 会 501）。

## 8. 已知限制（有意不做）

- **没有图像生成**：Qwen4-35B-A3B 只能"看图"。Strata 可选接 Qwen-Image-2.1-Turbo + stable-diffusion.cpp（官方文档 A4000 上 1024² ≈27 秒），
  但需源码编译 `sd-cli`、再占约 10GB 显存，在本机 15.4GB 已占用的情况下每次生图都要卸载并重载 LLM，因此**暂未接入，仅记录**。
- 并发是排队；上下文越大越慢（见 BENCHMARKS）；swap 偏高时留意内存压力。
