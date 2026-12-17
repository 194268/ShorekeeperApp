# Phase 0 · 交付物 2b — DSH 协议基准（源码级验证）

> 验证方式：① 本机 DSH 实例活体探测（登录/信封/流）② `D:\VCP\DSH\node_modules\@deepseek-ai\` 全部引擎包源码直读（比 dsh-Go 逆向更权威）
> 修正：dsh-Go 报告中 "ready 帧由客户端首帧发送" 的说法**不成立**——ready 帧是**服务端**在 `$events` 流上的第一帧。

## 1. 认证（活体验证 ✅）

```
GET http://host:port/?token=<token>
  → 303 + Set-Cookie: dsh-auth-VPhEEcLKeqRDBoBalzN2Nm7CnfxKhLE00pKIDWxt1sw=v1.<payload>.<sig>; Max-Age=2592000
  cookie 名 = "dsh-auth-" + base64url(sha256(authority))，值绑定精确 host:port，30 天
  401 = token 拒绝（引擎换代后旧 token 立即失效——SOP 已实证）
```
payload 解码（base64url）：`{"version":1,"authority":"127.0.0.1:3080","issuedAt":1797535939681,"expiresAt":1800127939681}`

## 2. Unary RPC（活体验证 ✅）

```
POST /api/<endpoint>
body: {"type":"client-request","rpcId":"<uuid>","method":"<endpoint>","payload":{"args":{...}}}
resp: {"type":"server-response","rpcId":"<原样回显>","result":{"ok":true,"value":{...}}}
  result.ok=false → {"ok":false,"error":{...}}
  rpcId 不匹配 → 协议错误
  仅传输层故障用 HTTP 状态码（401 cookie / 403 fence / 404 / 415）
```
- **`session/list` 的参数名是 `_request`（带下划线，"reserved empty list request"）**；其余端点一律 `request`
- `session/list` 响应 value.items[] 单项（活体）：`sessionId, updatedAt(ms), agentAvailable, formatStatus, running, blank, parentSessionId, cwd, projections.values{title, goal{objective,phase}, tokenUsage{uncachedInputTokens,outputTokens,cacheReadTokens}, contextPressure{pressureTokens,projectedTokens,contextWindow}, contextBreakdown, inbox{next-turn,next-step}, sessionStats{turns,steps}, turnOutline[{turn,seq,prompt,response}]}`

## 3. WebSocket 流复用 `/api/remote.mux`（源码级验证 ✅ + 活体 ✅）

**客户端帧（exact-keys 强校验，多键少键都断连 1008）**：
```json
{"type":"open","streamId":"<非空string>","endpoint":"<非空string>","payload":{...}}
{"type":"item","streamId":"...","value":<任意JSON>}   // 上行请求体
{"type":"end","streamId":"..."}
{"type":"cancel","streamId":"..."}                     // 重复 open = 1008 断连
```
**服务端帧**：
```json
{"type":"item","streamId":"...","value":...}
{"type":"end","streamId":"..."}
{"type":"error","streamId":"...","error":{"code":"...","message":"...","details":{}}}
```
- **`$events` 流**：open `endpoint:"$events"`, `payload:{args:{}}` → **第一帧 = `{"type":"ready","clientId":"<服务端发的uuid>","host":{"home":"C:\\Users\\syc"}}`**（活体捕获）；后续帧三型：
  - `{"type":"emit","event":"<名称>","args":[...]}` 广播
  - `{"type":"waterfall","event":"<名称>","eventId":"...","agentId":"...","request":{...}}` 需应答（**审批走此通道**）
  - `{"type":"cancel","eventId":"..."}`
- **事件应答**：`POST /api/$events/result`，outcome ∈ result/next/rejected（`userQuestions/answer` 是另一条自然语言应答路径）
- **可开的流端点**（invocation stream 类）：`session/follow`（会话日志跟随，"from its opening or resume cursor"）、`session/control`（"complete live-control baseline followed by replacement frames"——权限/队列/inbox 实时态）、`job/follow`、`workspace/follow`、`account/watch`、`account/watchExpiry`

## 4. 端点目录（从 `dsh-api-remotes` typert 目录提取，135 个全量）

Phase 1 必需：`session/list`(✅) `session/page` `session/prompt` `session/cancel` `session/follow` `session/control` `session/create` `session/rename` `session/search` `session/selectModel` `session/modelCatalog` `session/updateQueue` `userQuestions/answer` `userQuestions/attachWait` `commands/execute` `credentials/set|unset` `permissionPresets/catalog` `llm/listProviders` `fileUploads/upload`

## 5. session/prompt 参数（schema 级验证 ✅）

```json
payload.args.request = {
  "requestId": "<客户端自铸 uuid>",        // 持久化在接受的 user 消息上
  "sessionId": "session-<uuid>",
  "mode": "queue" | "steer",
  "content": [
    {"type":"text","text":"..."},
    {"type":"image","mediaType":"...","data":"<base64>","name":"..."},
    {"type":"file","receiptId":"..."}
  ]
}
```

## 6. Cordis 事件名（供 $events 流的分类路由）

- 会话域：`api-session/added` `api-session/activity` `api-session/removed` `api-session/status` `api-session/error`
- 审批域：`approval/request` `approval/asked` `approval/decided` `approval/policy`
- 问答域：`user-questions/request` `user-question-reply`
- 事件安全路由策略：未知事件名 → 存入 debug 日志不崩溃（Zemote 同款纪律）

## 7. 会话/列表实时策略（Phase 1 实现）

1. WS 常连：open `$events` → ready(clientId) → 订阅 api-session/* 事件维护会话列表增量
2. 打开会话：open `session/follow`（从游标跟随）+ `session/control`（审批/队列基线+替换帧）
3. 发言：HTTP `session/prompt`（mode=queue）→ follow 流收增量
4. 断线：指数退避 500ms→10s + 抖动；重连后重开全部流 + `session/page` 补历史

## 8. 与 dsh-Go 报告的差异表

| dsh-Go 说法 | 源码/活体真相 |
|---|---|
| 客户端首帧发 ready{clientId,host.home} | ready 由**服务端**在 $events 流首帧下发（clientId 是服务端分配的） |
| WS 内部流有 generation 计数 | mux 层无 generation；重连即重开全部流（行为等效） |
| 关闭码 4000-4003 | 实测/源码：1008（invalid Remote stream request）等标准码为主 |
| cookie 名需自行计算 hash | 可直接从 Set-Cookie 捕获（无需计算，计算仅作恢复时重建 fallback） |
