# Phase 0 · 交付物 6 — Antigravity WebView 登录可行性结论

> 调研源：`Kailian5922/agy-go`（AGPL-3.0，Flutter，对 Antigravity 官方入口的完整实现）+ antigravity.google.com 公开行为

## 1. 结论（先说答案）

**纯 App 内 WebView 承载 Google OAuth 登录 = 不可行（Google 官方封锁）；可行路径 = Custom Tabs 外部浏览器登录 + 远控 URL 直开。**

依据：Google 自 2021 起在嵌入式 WebView 中阻断 OAuth（`disallowed_useragent`，"此浏览器或应用可能不安全"）。Antigravity 登录**只支持 Google 账号**（agy-go 文档明确"不支持仅 API Key 模式"），登录流程必然经 `accounts.google.com` SSO，WebView 内触发即被拒。UA 伪装可绕过但脆弱且违反 Google 服务条款，**不采用**。

## 2. 可行方案（按优先级）

### 方案 A（主路径）：Custom Tabs 登录 + URL 携带
1. 用户粘贴/生成 Antigravity 远控链接 `https://antigravity.google.com/r/<instance-id>`（agy-go 证实格式：`agy remote-control serve` 的 stdout 正则提取同一形态）
2. App 用 **flutter_custom_tabs / intent 打开系统 Chrome** → Chrome CookieManager 全局共享，Google 登录一次后在 Chrome 内持久
3. 登录态判定：Chrome 侧打开 `/r/<id>` 出现工作台即成功；App 侧通过 `progress`/深链回调感知
4. 之后"在 App 内查看"用 WebView 打开 `/r/<id>` 时**仍有 Cookie 隔离问题**——所以**查看也走 Custom Tabs**，App 内只做：会话列表（来自适配器事件解析）+ 审批提醒通知 + 快捷跳转

### 方案 B（增强路径，Phase 3 视 A 的体验反馈启用）：WebRTC 数据通道直连
agy-go 已证实官方远控升级为 **WebRTC datachannel**（就绪判据 `"upgraded to authenticated webrtc datachannel"`）。原生 Flutter 可用 `flutter_webrtc` 与 Antigravity 的信令对接——这是脱离"页面镜像"、获得原生流式体验的正道，但信令协议逆向工作量在 Phase 3 现场抓包后评估。

### 方案 C（兜底）：社区中转
- `L1M80/porta` 的 LSP 桥接思路 / `agy-remote` 的 PWA 方案——仅当 A、B 均失效时启用
- agy CLI 路径（`agy acp` ACP JSON-RPC + PRoot 本机运行）——超范围，不做

## 3. 登录态持久化（满足硬性要求 3）

- Chrome 侧：Google 会话天然持久（CookieManager），**用户侧零操作恢复**
- App 侧：首次配对后把 `instance-id`、会话元数据、配对时间写入明文元数据册；无 token 类凭据可加密（Google 不允许第三方缓存其 OAuth token 于本场景）——**Antigravity 的"凭据"本质是 Chrome Cookie + instance URL**，自动恢复 = 重开 Custom Tabs 时 Chrome 已登录，直接进工作台
- 失效提示：`/r/<id>` 打开后若重定向到登录页 → 状态面板标"需要重新授权"，一键重开 Custom Tabs

## 4. 对统一事件流的影响

方案 A 下 Antigravity 适配器 Phase 3 的 `events` 流来自：**WebView/Custom Tabs 页面状态机 + （B 启用后）datachannel 事件**。`AntigravityAdapter` 的事件保真度低于 DSH/ZCode（无原生 token 流），UI 需容忍"低粒度事件"——统一事件模型中 `TextDelta` 对 AG 可整段下发，不破坏 UI 合同。

## 5. Phase 3 验证清单

1. 实测 `antigravity.google.com` 在 Android WebView / Custom Tabs 中的登录行为（确认 disallowed_useragent 触发面）
2. 抓取 `/r/<instance-id>` 页面的网络面板，评估信令是否走 WSS（决定 B 方案）
3. agy-go 的 `AgyRemoteControlProcess.kt`（882 行）中的页面状态判据移植清单
