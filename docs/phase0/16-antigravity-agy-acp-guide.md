# 16 · Antigravity CLI 与 agy 系使用指南（复测 #14 项 4）

> 调研方式：官方文档站（antigravity.google/docs）+ PyPI 页面直抓验证；
> GitHub 仓库页两次 ECONNRESET 未验证（归属取自 PyPI 元数据）。
> 本篇回答三个问题：**`agy acp` 是什么、agy-remote 是什么、agy-acp 是什么**，
> 以及**在守岸人 App 里怎么用、边界在哪**。日期：2026-12-28；复测 #17（2027-01-01）更新：固定 token、ACP config options（模型/思考/模式）、附件上传、Custom Tabs 路线移除。

## 1. 三者是什么（一句话 + 关系）

| 对象 | 一句话 | 性质 | 来源验证 |
|---|---|---|---|
| **`agy acp`** | Antigravity CLI 官方子命令：启动 **ACP（Agent Client Protocol）v1 stdio 服务器**——编辑器以子进程方式拉起它，通过 **JSON-RPC 2.0 over stdin/stdout** 通信，**不是网络服务**（自标识 "Antigravity ACP Server"） | 官方 | antigravity.google/docs/cli/reference + /docs/ide/extensions/acp ✅ |
| **agy-remote** | **自托管加密移动 Web 远程/PWA**：把手机桥接到本机**已在运行的 agy 终端会话**（PTY/tmux 终端镜像层），与 ACP 无关 | 第三方开源 | pypi.org/project/agy-remote ✅（github.com/ollisulopuisto/agy-remote，仓库页未验证） |
| **agy-acp** | 第三方（Kcrong）**安全导向的 ACP v1 stdio 适配器**：包一层本地已认证的 `agy`，给任意 ACP 客户端用；无遥测、非网络服务 | 第三方 | pypi.org/project/agy-acp ✅ |

关系：`agy acp` 是官方协议入口；`agy-acp` 是它的第三方替代封装（同样 stdio，
但仅 ACP v1、**不支持 session/load 与 HTTP/SSE MCP**、仅 Linux/macOS、
Python 3.13–3.14）；`agy-remote` 走 **PTY/tmux 终端镜像**路线给手机用。

## 2. `agy acp`（编辑器接入官方路线）

```bash
curl -fsSL https://antigravity.google/cli/install.sh | bash   # 安装 CLI
agy --version && agy login                                    # 认证（OAuth/API key）
```

编辑器配置（ACP Registry 一键安装默认用 `agy acp --process-per-session`）：

- **Zed**：`"command": "agy", "args": ["acp"]`
- **JetBrains / Xcode**：`which agy` 取绝对路径填入
- **VS Code**：无原生 ACP，装社区扩展 "ACP Client"

JSON-RPC 方法面（ACP v1）：`initialize` / `authenticate` / `session/new` /
`session/prompt` / `session/load`（断线重连即重放）/ `session/cancel` /
`session/request_permission`（审批，allow_once/allow_always/deny_once/
deny_always）/ `session/set_mode`（执行模式）。错误码：-32000 未认证、
-32002 会话不存在。

## 3. agy-remote（手机接管官方会话的社区路线）

```bash
uv tool install agy-remote            # 或 pip install agy-remote（Python ≥ 3.13）
agy-remote run                        # PTY 监管模式；持久会话加 --tmux
agy-remote setup-hooks                # 装 PreToolUse 审批钩子
agy-remote attach --wait              # 接管已在 tmux 里跑的 agy
agy-remote --rotate-token             # 吊销已发设备
```

手机侧：连同一 **Tailscale/LAN** → 浏览器打开终端里的 **ASCII 二维码 URL**
（密钥在 URL hash，30 天令牌）→ 安装 PWA 到主屏。能力：AES-256-GCM 加密
WebSocket（含重放保护）、VAPID Web Push 锁屏通知、一键 Allow/Deny 工具审批、
Shift+Tab 执行模式切换、语音听写、传截图。

## 4. agy-acp（第三方 ACP 适配器）

```bash
pipx install agy-acp
agy --version && agy models           # 前置验证
```

编辑器配置：`{"command": "agy-acp", "args": []}`（或免装
`{"command":"pipx","args":["run","agy-acp"]}`），重启客户端。
模型/effort 经 ACP 会话选项协商（无 --model 标志）。

## 5. 守岸人 App 内怎么落地（本轮边界说明）

App 已落地的路线 = **自研连接器**（doc 14 §6 线协议 + `AgyConnectorClient`）：
PC 侧跑一个薄连接器 spawn `agy acp`，把 ACP 事件翻成 JSON 帧经 WebSocket+token
推给 App（Tailscale/LAN 直连）。AG Shell「连接器」卡就是它的手机端。

**可以内化的（agy-remote 已给出成熟先例，四项均有对应实现位）**：

| 能力 | 先例实现 | App 内落点 |
|---|---|---|
| 加密传输 | AES-256-GCM WebSocket | 连接器首帧 token 鉴权（`AgyConnectorClient`） |
| 审批转发 | PreToolUse 钩子 → 推送 Allow/Deny | 连接器 `approval`/`approval_answer` 帧 → 审批卡 |
| 会话状态映射 | pyte 终端镜像 | 连接器 `turn`/`turn_end` 帧 → 会话流（session/load 重放） |
| 执行模式切换 | 白名单按键通道模拟 Shift+Tab | 可扩展连接器 `set_mode` → ACP `session/set_mode` |

**必须依赖 PC 侧伴生进程（纯 App 内做不到，唯一硬边界）**：

1. tmux/PTY 进程托管、`agy` 二进制与凭据只在 PC 上存在（无 Android 构建）；
2. 本地文件系统（conversation_summaries.db / transcript.jsonl / Artifacts）
   只能由 PC 组件经接口暴露；
3. stdio MCP 服务器、`agy --hub` 本地 Web UI 均为 PC 本地面；
4. App 无法在 PC 上启动进程——连接器/agy-remote 必须先在 PC 跑起来。

## 6. 用户使用步骤（推荐顺序）

**路线 A：守岸人 App 内操作（本 App 原生；复测 #15 项 6 起 PC 侧连接器已随仓库提供）**

1. PC：安装 Antigravity CLI 并 `agy login`；
2. PC：启动守岸人连接器——仓库内 **`tooling/agy_connector.js`**
   （零依赖 Node ≥16 单文件；spawn `agy acp`，把 ACP 事件翻成 WebSocket 帧）：

   ```bash
   node tooling/agy_connector.js --cwd D:\你的项目
   # 控制台打印 ws://…:9471/agy 入口与 token；
   # 可选：--port / --host / --agy <agy路径> / --token <自定义token>
   # 可选：--secret <口令> → AES-256-GCM 加密（App 侧填同一 secret）
   ```

3. 手机（同一 Tailscale/LAN）：AG Shell → 连接器卡 → 填
   `ws://<PC 的 Tailscale IP>:9471/agy` + token（+ secret）→ 连接 →
   侧栏会话列表 / 新会话 / 流式回复 / 审批卡 / 附件上传 / 模型·思考·模式
   切换 / 发言（含语音输入）在 App 内操作。**token 固定**：首次启动生成后
   持久化到 `~/.shorekeeper/agy-connector.json`，PC 重启不变——App 记住一次
   即自动重连，无需重输；只有显式 `--rotate-token` 吊销后才需要重输
   （App 会显式提示，不会静默失败）。复测 #17 起 Custom Tabs 远控页面/
   探测操作台已整体移除——AG 唯一路径 = 本连接器。

   连接器实现细节与线协议逐帧说明见 `tooling/agy_connector.js` 头注释；
   契约原文 = doc 14 §6。已实现能力：会话列表（session/list，失败退回
   短命 agy acp 进程刷新——长命进程的列表会过期——再退回
   `~/.gemini/antigravity-cli` 目录扫描）、`new` = session/new（App 侧
   「新会话」）、open = session/load 历史重放（user/text 块原样转发 +
   history_end 收束）、流式 turn 帧（user/text/thinking/step）、
   审批转发（绝不代答）、`set_mode` 执行模式切换、interrupt、usage 上报、
   AES-GCM 可选加密。复测 #16 端到端冒烟（假 agy + 真 WS 客户端）：
   auth_ok→list→session_new→open 重放→prompt 流式全链路通过。
   未验证点：真 `agy acp`（Windows 官方未记载，连接器会给出精确 spawn
   错误）——ACP 会话面的活体验证需在 PC 上跑起连接器后进行。

**路线 B：agy-remote PWA（社区成熟方案，终端镜像形态）**

1. PC：`uv tool install agy-remote` → `agy-remote run --tmux` → `setup-hooks`；
2. 手机：同一 Tailscale → 扫终端里的二维码 URL → 装 PWA；
3. 审批推送/执行模式/语音在 PWA 内完成（与 App 并存不冲突）。

**路线 C：桌面编辑器 ACP（非移动）**

1. `agy login` 后按 §2 配置编辑器（Zed/JetBrains/VS Code 扩展）；
2. 会话与审批在编辑器内走 ACP JSON-RPC。

## 7. 未验证点（如实记录）

- agy-remote 的 GitHub 仓库页（ECONNRESET ×2）——细节以 PyPI 页为准；
- `agy acp` 除 `--process-per-session` 外的完整参数表（官方 reference 未列）；
- Claude Code / Neovim 作为 ACP 客户端连 Antigravity：官方文档无记载；
- `agy acp` 在 Windows 下的可用性未验证（agy-acp 适配器明确不支持 Windows）；
- Antigravity 经 ACP 暴露的 configOptions（model/thought_level 等）与 modes
  的实际集合需 PC 活体验证（协议形状按官方 @agentclientprotocol/sdk schema
  实现，Agent 未声明时 App 显示「ACP 未暴露」空态，不会崩）；
- `speech/transcribe`（DSH 引擎语音面）已按 typert 逐键实现并信封级测试，
  活体识别质量待真机复测（PC 侧 SenseVoice 首次使用会先 prepare 下载模型，
  App 内有 6 分钟准备等待与进度提示）。
