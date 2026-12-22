# 14 · Antigravity 社区远控实现调研（复测 #11）

> 调研方式：GitHub API/网页直抓（本网络 antigravity.google.com 与
> raw.githubusercontent.com 不可达，官方文档站未能访问；结论由 ≥4 个互相
> 独立的社区代码库三角验证，缺官方背书）。日期：2026-12-23。

## 1. 线索纠偏

- **agy-remote 不是单一项目**，是同名家族（≥4 个）。没有任何一个同时具备
  「AES-256-GCM WebSocket + tmux + Tailscale ASCII QR」。最接近的加密实现是
  NarYuki 版：iroh **QUIC + ChaCha20-Poly1305**（推送通知），不是 AES-GCM。
- **premote 在 GitHub 不存在**。功能最接近的真实项目：
  `monthop-gmail/poc-antigravity-headless`（Docker noVNC）。

## 2. 已验证的真实项目

| 项目 | 仓库 | 形态 | 对接机制 |
|---|---|---|---|
| agy-remote（NarYuki） | github.com/NarYuki/agy-remote（AGPL-3.0） | iOS/Android 原生 + Rust 连接器 | **ACP over `agy acp`**（stdio JSON-RPC）+ iroh QUIC P2P |
| agy-remote（kunkunandtutu） | github.com/kunkunandtutu/agy-remote | Android WebView 壳 + 零依赖 PWA | **官方 Sidecar 注入**：装进 `~/.gemini/config/sidecars/`，桌面 IDE 拉起并向环境注入 `ANTIGRAVITY_LS_ADDRESS` + `ANTIGRAVITY_CSRF_TOKEN`，然后 POST `http://{addr}/product.v1.ConversationService/{method}`（Connect 协议） |
| agy-pilot（donileong） | github.com/donileong/agy-pilot（MIT） | Telegram Bot 守护进程 | 进程探测 LS 地址/CSRF + Hub ConnectRPC（`HandleCascadeUserInteraction` 审批），`agy agentapi` 子进程 |
| poc-antigravity-headless | monthop-gmail | Docker noVNC | Xvfb→x11vnc→noVNC 全栈 GUI（KVM 路线） |
| （参考）lesserafim4ever0502/agy-remote | Node | PWA | 直连本地 LanguageServerService Connect + WS 多路复用 |

## 3. 四条真实对接通道（全部有源码证据）

1. **ACP over stdio（最干净）**：`agy acp` 子进程，换行分隔 JSON-RPC 2.0。
   `initialize`（clientCapabilities.elicitation.form）→ `session/new` /
   `session/load`（断线重连即重放）→ `session/update`（流式）→
   `session/request_permission`（审批，effect: allow_once/allow_always/
   deny_once/deny_always）→ `elicitation/create`（问答）。
2. **官方 Sidecar 注入（零逆向）**：桌面 IDE 拉起 sidecar 并注入 LS 地址+CSRF。
3. **进程探测 + Hub ConnectRPC（侵入性最强）**：`ps -wwE` 找环境变量；
   审批 POST `exa.language_server_pb.LanguageServerService/HandleCascadeUserInteraction`
   （`x-codeium-csrf-token` 头 —— Antigravity 源自 Codeium/Windsurf）。
4. **Lifecycle Hooks（急停/拦截）**：`~/.gemini/config/hooks.json`，
   `PreInvocation`/`PreToolUse`/`Stop`，stdin/stdout JSON。

## 4. 关键事实澄清

- **tmux 不需要**：agent 会话原生持久化（`~/.gemini/antigravity-cli/`、
  `conversation_summaries.db`、`transcript.jsonl`）；断线续聊 =
  `session/load` 重放。长驻进程的 `session/list` 会过期，列表须用短命进程刷新。
- **工具审批捕获**：ACP 路线捕 `session/request_permission`（10 分钟超时自动
  cancelled，绝不静默放行）。
- `agy` CLI 是随桌面版安装的 Go 二进制，**自带独立 Google OAuth**（可无 GUI
  登录）；`agy -p "/quota"`、`agy usage --json` 零 token 消耗。
- `language_server` 脱离 GUI 即 401（token 经 `--extension_server_port` 注入）
  → 手机端永远拿不到 LS 直连凭据。

## 5. Flutter App 内可落地清单（按成本）

1. **【已实现 → 本轮】连接器客户端**：PC 侧薄连接器（自研，封装 `agy acp`）
   + App 侧 WebSocket/Tailscale 客户端。协议见 §6；App 内实现
   `AgyConnectorClient` + AG Shell 连接器卡（URL+token、会话列表、流式、
   审批转发）。**PC 侧连接器是硬边界**：App 无法在 PC 上启动进程。
2. **配对**：`agyremote://connect?url=&token=` 深链 + SAS 数字比对
   （HMAC-SHA256 mod 10⁶，三错即焚）。
3. **额度看板**：PC 侧定期 `agy usage --json`，App 纯展示（3 分钟缓存）。
4. **不建议**：Hub 探测路线移植进 App（Android 无 ps/环境变量读取能力，
   且 exa.* proto 随版本漂移）。

## 6. App ↔ 连接器线协议（本轮实现）

PC 连接器职责（外部组件，唯一硬边界）：spawn/管理 `agy acp`，把 ACP 事件
翻成 JSON 帧经 WebSocket 推给 App；App 直连 Tailscale/LAN。

```
ws://<host>:<port>/agy          （HTTP 升级，首帧鉴权）
→ {"type":"auth","token":"<随机 token>"}      # 连接器启动时生成/展示
← {"type":"auth_ok"}
→ {"type":"list"}                              # 短命 agy acp session/list
← {"type":"sessions","items":[{id,title,updatedAt}]}
→ {"type":"open","sessionId":"…"}              # session/load 重放
← {"type":"turn","sessionId":"…","kind":"text|thinking|step","text":"…"}
← {"type":"turn_end","sessionId":"…"}
← {"type":"approval","id":"…","title":"…","body":"…",
   "options":[{"id":"allow_once","label":"允许"},…]}
→ {"type":"approval_answer","id":"…","optionId":"allow_once"}
→ {"type":"prompt","sessionId":"…","text":"…"}
→ {"type":"interrupt","sessionId":"…"}
← {"type":"usage","fiveHourPct":12,"weekPct":34}
```

## 7. 必须外部依赖的边界（纯 App 内做不到）

1. PC 侧常驻组件不可省（四选一：官方 Sidecar / 自研 ACP 连接器 / Node 桥 /
   Docker noVNC）。
2. `agy` CLI 与 language_server 无 Android 构建。
3. LS 直连凭据只在 PC 进程环境里存在。
4. 本地数据文件（db/transcript/Artifacts）只能由 PC 组件经接口暴露。
5. 组网：Tailscale/LAN 任选（App 能连 IP 即可）；公网需自托管穿透。
6. Android 后台保活是 App 自身难点（社区普遍 2-6s 自动重连 + 前台服务）。
