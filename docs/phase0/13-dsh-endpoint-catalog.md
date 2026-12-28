# Phase 0 · 交付物 13 — DSH 端点全量目录与线格式真相（dsh-go 功能对齐基线）

> 取证时间：2026-12-20。来源：本机引擎 `D:\VCP\node_modules\@deepseek-ai\dsh-*\lib\typert.host.js`
> （144 个端点的参数/结果 JSON Schema 全量抽取）+ 类型声明 `types/*.d.ts` + 活体只读探针
> （`session/list` / `session/page` / `session/modelCatalog`，**不注入任何 prompt**）。
> 抽取工具与产物：`D:\VCP\_tmp_zrc2\tools\extract_all.js` → `dsh_all_endpoints.json`。
> 对应实现：`packages/dsh_client/lib/src/parity_api.dart`（逐端点封装）、`log_events.dart`（日志→转录）。

## 1. 调用约定（对所有端点成立）

| 规则 | 真相 |
|---|---|
| 传输 | Unary：`POST /api/<endpoint>`；流式（typert `mode:'stream'`）：WS `/api/remote.mux` `open` 帧 |
| 信封 | `{type:"client-request", rpcId, method, payload:{args:{…}}}` → `{type:"server-response", rpcId, result:{ok, value\|error}}` |
| 参数键 | `source:'json'` 的参数按**参数名**直传；名为 `request` 的对象参数包在 `args.request` 下；**`session/list` 例外用 `_request`** |
| 无参端点 | `args` 传 `{}`（`session/modelCatalog` `session/control` `workspace/follow` `terminal/shells` `terminal/environment` 等） |
| 接入地址 | 网关 `http://100.102.28.66:3081`：`GET /`（`Accept: text/html`）→ 303 + 30 天 cookie，无需 token |
| 业务失败 | HTTP 200 + `result.ok=false`，`error.code` 如 `session/model-unavailable`、`session/writer-held` |

## 2. 端点目录（144，按域）

### 会话 `session/*`（dsh-api-session-controller）
| 端点 | 参数 | 结果 |
|---|---|---|
| `list` | `_request:{}` | `{items:[SessionSummary]}` — `{sessionId, updatedAt, running, blank, agentAvailable, formatStatus?, parentSessionId?, origin?:'subagent', cwd?, projections?{kind:'cached'\|'sequenced', asOfSeq, values}}` |
| `create` | `request{workspaceId?\|cwd?, sessionId?, agentPreset?}` | `{sessionId, agentPreset?}`（复用可重用的空白会话） |
| `page` | `request{address, throughSeq, beforeSeq?, maxMessages?, turnWindow?{minMessages,minTurns}}` | `{records:[{type:"event", event}], hasMore}`；`throughSeq` = follow 开场帧的 cursor |
| `follow` **流** | `request{address, assistantStream?:true, maxMessages?, turnWindow?}` | 首帧 `{type:"snapshot", header, cursor, records, hasMore, projections, assistantStream?}` → `{type:"event", event}` → `{type:"assistant-stream", frame}` |
| `control` **流** | **无参（Host 级）** | 首帧 `{type:"baseline", value:{projections:{<sessionId>:{asOfSeq, values}}}}` → `{type:"projection", sessionId, key, value, seq}` |
| `prompt` | `request{requestId, sessionId, mode:"queue"\|"steer", content:[text\|image\|file{receiptId}], clientTimeZone?}` | `{accepted:true}` |
| `cancel` | `request{sessionId}` | `{accepted:true}`（打断当前轮，保留 inbox） |
| `rename` | `request{sessionId, title}` | `{title, seq}` |
| `search` | `request{query}` | `{query, items:[{sessionId, snippet}], hasMore}`（≤20 条，snippet ≤240 码点） |
| `selectModel` | `request{sessionId, provider, model, reasoningEffort?}` | `{selected{provider, model, reasoningEffort?}}` |
| `modelCatalog` | **无参** | `{default, routableProviders[], groups[{id,name,models[{id,name,reasoning{efforts[{id,name}],defaultEffort?}}]}], failures[]}` |
| `updateQueue` | `request{sessionId, itemId, action}` | `{accepted:true}`；action = `{kind:"edit",content:[text]}` \| `{kind:"remove"}` \| `{kind:"steer"}` |
| `projections` | `request{sessionId}` | `{asOfSeq, values}` \| `{kind:"migration-required", values}` \| `null` |
| `fork` | `request{sessionId, atSeq?, allowMigration?}` | `{sessionId}` |
| `attachment` | `request{sessionId, attachmentId}` | `{attachment{…}}`（会话内图片） |
| `skills/list` | `request{sessionId}` | `{skills[{name, description, whenToUse?, path?, modelInvocable}]}` |
| `initializeDefaultModel` | 无参 | void |
| `canOpenWorkspacePath` / `workspacePathApplications{request{path}}` / `openWorkspacePath{request{path, action?, application?}}` | — | bool / `[{id,name,default,icon}]` / `{opened}` |

**address**：`{kind:"session", sessionId}` 或 `{kind:"subagent", parentSessionId, childSessionId, mode:"one-shot"|"continuable"|"unknown"}`。

### 会话投影 `values` 的已知键
`title` · `inbox{next-turn:[], next-step:[]}`（待处理输入）· `workingDirectory` · `agentPreset` ·
`todos[{content, status:"completed"|"pending"|"in_progress"}]` · `sessionListMetadata{blank, lastPromptAt}` ·
`imageLimits{maxImageBytes, maxImagesPerMessage}` · `modelSelection` · `userQuestions`（§4）·
`tokenUsage` · `contextPressure` · `goal`。

### 工作区 `workspace/*`
`follow` **流**（无参）：`baseline{value{items[{workspaceId,path,title,sessionIds,createdAt,updatedAt}], archivedSessionIds[], pinnedSessionIds[]}}` → `replace`/`remove`/`upsert`；
`create{request{path}}` · `delete{request{workspaceId}}` · `rename{request{workspaceId,title}}` · `insertBefore{request{workspaceId, beforeWorkspaceId?}}` ·
`insertSessionBefore{request{workspaceId, sessionId, beforeSessionId?}}` · `initializeDefault`（无参）·
`pinSession` / `unpinSession` / `archiveSession{request{sessionId, stopActivity?}}` / `unarchiveSession{request{sessionId}}` → `{pinnedSessionIds}`。

### 工作区文件 / 目录
`workspaceFiles/list{path}` · `read{path, range{offset,limit}}` · `readBytes{path, options{range{offset,length}?, baseFile?}}` · `stat{path}` · `changes` **流**`{path}`；
`directoryPicker/list{path}` → `{path, home, crumbs[], entries[{name,path,hidden}], truncated}` · `createDirectory{path,name}` · `pick`（无参 → 宿主系统选择器）。

### 上传 / 引用
`fileUploads/upload{agentId(lookup!), request{data(base64), name?}}` → `{receiptId, file{attachmentId, name, bytes}}`；
（**`agentId` 是 typert `scope{context:'agent', wire:'agentId'}` lookup 参数，不进
JSON schema 但网关 `assertExactArguments` 强校验**——缺它即
`gateway/arguments-invalid: missing "agentId"`；receiptId 只在接收 Agent
作用域内可引用。另有二进制路由 `POST /api/session/uploadFileBinary?sessionId=…&name=…`
octet-stream（engine `client.js`：Blob/流走它，Uint8Array 走内联；两者都要 sessionId）。）
`fileReferences/list{query}` → `[{path, kind}]`（@ 文件补全）；
`sessionReferenceResolver/candidates{query}` → `[{mention, sessionId, label, displayTitle, cwd, sameWorkspace, createdAt}]`（会话引用补全）。

### 命令 / 技能 / 预设 / 权限
`commands/list`（无参）· `commands/execute{line, submittedAttachments}`（不发给模型）；
`agentPresets/list` → `{presets[{id, name?, description?, isDefault, broken?}]}` · `read{agentPreset}` → YAML · `select{agentPreset}`；
`permissionPresets/catalog` → `{options[{value,name,description?}], defaultOptions[], defaultPreset}`。

### 后台任务 `job/*`
`list` **流**`{request{sessionId}}` → 全量帧 `{type:"rows", jobs[{id, kind, label, status:"failed"|"running"|"stopping"|"completed"|"killed", progress, detail, startedAt, finishedAt?, output{total, earliest, spillPaths?}, owner?}]}`；
`kill{request{sessionId, jobId}}`；`follow` **流**`{request{jobId, sessionId?, from?}}`（`from` = 绝对字节偏移，续读用上一帧的 `next`）。

### 终端 `terminal/*`
`create{request{id, cols, rows, shellPath?}}` → `{id, title, shell, cwd, cols, rows, state, exitCode, error}` ·
`attach` **流**`{id}` · `list{sessionId}` · `close{id}` · `shells`（无参）· `environment`（无参）· `rename{id,title}` · `retain{sessionId,id}`。

### 插件
`pluginManager/listPlugins` · `listBundles` · `setPluginEnabled{id,enabled}` · `setBundleEnabled{name,enabled}` · `installBundle{spec, options{enabled?,saveExact?,requestId?,approvedBuilds?,registry?}}` ·
`removeBundle{name}` · `cancelInstall{requestId}` · `inspect{spec, options{registry?}}` · `waitForInstall{requestId}` · `registries`；
`pluginMarket/search{url, query{text,…}}` · `listIndexes` · `setIndexes{urls[]}`；`pluginInventory/list`。

### 语音 `speech/*`（实验）
`catalog` → `{maxAudioBytes, maxDurationSeconds, providers[{id,name,location,languages,preparation,…}]}` · `follow` **流** ·
`prepare{providerId, options{downloadSource?}}` · `cancelPreparation{providerId}` · `configure{patch{providerId?,language?}}` ·
`transcribe{request{audioBase64(规范 WAV), providerId?, language?}}` → `{text, audioSeconds, inferenceSeconds}`。

### 反馈 / 账户 / 模型 / 设置 / 定时 / 子智能体
- `messageFeedback/put{request{sessionId, messageId, rating, **ifVersion**, note?, category?}}`（`ifVersion` 必填，可 null）· `list{request{sessionId}}` · `delete{request{sessionId,messageId}}`
- `sessionFeedback/record{request{sessionId, text?, category?}}`
- `account/getState`（无参）→ `{status:"signed-out"|"credential-stored", links{usageUrl,topUpUrl}, attempt|null}` · `watch` **流** ·
  `getProfile` / `getBalance` / `signOut` / `getUnnotifiedBonuses` 均需 `{client:{version, locale, timezoneOffsetSeconds}}` ·
  `startSignIn{client, callbackOrigin, loginSource}` → `attempt{id, phase, authorizeUrl, expiresAt, errorCode?}`
- `llm/listProviders` · `llm/listConfigurableProviders` · `llm/discoverModels{settingsNs, request{provider, baseURL, api, apiKey}}`
- `settings/describe` → `{writable, hasDocument, namespaces[{ns, schema, value, base, user, secrets, revision}]}`；`settings/update|replace|mutate|openSettingsDocument`；`credentials/describe|set|unset`
- `schedule/catalog`（无参）· `list{request{sessionId}}` · `update{request{expected, id, sessionId, change?, title?, prompt?}}` · `delete{request{id, sessionId}}` · `history{request{limit(1..100), sessionId, id?, before?}}`
  （任务型：`afterSeconds` / `everySeconds` / `time+timeZone` / `time+timeZone+weekdays` / `expression+timeZone`）
- `subagents/prompt{request{requestId, parentSessionId, childSessionId, mode:"continuable", delivery:"queue"|"steer", content:[text|image]}}` → `{messageId}`；`subagents/interruptByParent{childSessionId, parentSessionId, mode}`
- `goals/*`：参数只有 `ref{id, revision}`、无 sessionId —— 寻址方式未实证，**App 暂不接**。
- `cotTranslation/limits` · `translate{request{text, targetLanguage, sourceLanguage?, provider?, sessionId?}}`
- 未接（宿主/桌面专用）：`dynamicCordisRunner/*` `productAnalytics/*` `officeToPdf/*` `remoteAccess/follow` `account/watchExpiry|ackBonusNotified|cancelSignIn|hasRunningAccountTasks` `pluginRegistryProbe/fastest`。

## 3. 会话日志事件（活体 `session/page` 抓取，27 种）

```
user/message        data{content[{type:"text",text}|image|file], source{kind,role,id}, id}
assistant/message   data{turn, step, message{role, content[{type:"text"|"reasoning", text}|{type:"tool-call", id, name, arguments(字符串 JSON)}], source{kind,provider,model}, id}, usage{inputTokens,outputTokens,totalTokens,…}, stream[…]}
tool/call           data{turn, step, callId, name, arguments}
tool/result         data{turn, step, message{role, source{callId}, toolCallId, content[{type:"text",text}], isError}, meta}
turn/start|end      end 带 reason{kind}
step/start|end
job/registered      {jobId, kind, label, …}      job/settled {jobId, kind, label, status, cause?, detail?}
assistant/attempt   llm/retry(-started)          workspace/changes
agent/inbox/spliced 插入的队列项                 compaction/start|summary|end|prune
request/header      request/context{contextWindow,…}   model/selection{provider,model,reasoningEffort?}
session/title       session/end-seed              system/message   developer/message
tool/ptc-dispatch   （PTC 子调用，含 subCallId）
```

`log_events.dart` 的 `buildTranscript()` 把它们折成 UI 单元：`DshUserMessage` / `DshAssistantMessage`（正文+推理+usage）/
`DshToolActivity`（tool-call 建卡 → tool/result 回填，状态 running/done/error）/ `DshJobNote` / `DshMarker`（turn 边界、重试、压缩、标题、模型）；
未知类型进 `transcript.unknown` 不丢弃。

## 4. 审批与问答（UI 必需，源码级）

**审批**（`dsh-client-ui-approval/lib/client.js`、`types/client/contract/slots.d.ts`）
- 到达：`$events` 流 `{type:"waterfall", event:"approval/request", eventId, agentId, request:{toolName, callId?, reason?, displayReason?{en,…}}}`
- 应答：`POST /api/$events/result {clientId, eventId, outcome}`，交互式客户端只会返回两种决定：
  `outcome:{kind:"result", result:"allowed-once"}` 或 `{kind:"result", result:"rejected"}`；交给下一个监听者 = `{kind:"next"}`
- 撤回：`{type:"cancel", eventId}`

**问答**（`dsh-user-questions/lib/index.js`）
- 模型侧工具 `ask_user_question`；问题状态是会话投影：`projections.values.userQuestions = {active:[{callId, questions[{id, question, detail?, header?, options?:[{label, description?}], multiSelect?}], state:"open"|"continued"}], settled:[{callId, answers[{id, selected[], custom?}]}]}`
- 到达：`$events` waterfall `user-questions/request`（活动时立即刷新上面的投影即可拿到结构化问题）
- 应答：`userQuestions/answer {callId, answer:{answers:[{id, selected:[选项 label…], custom?}]}}` → `true`；**批次必须对该 callId 的每个问题恰好答一次**（否则 `BAD_ANSWER`）。回答作为 `source.kind:"user-question-reply"` 的用户消息插话进 agent
- 计时等待：`userQuestions/attachWait {callId}`（流，持有关闭即释放）；`state:"continued"` 的问题仍可继续回答
- 自由文本回答：每题 `selected:[]` + `custom:<文本>`

## 5. `$events` 流广播（会话列表实时态）

`{type:"emit", event, args:[…]}`：
`api-session/added(summary)` · `api-session/removed(sessionId)` · `api-session/status(sessionId, running)` ·
`api-session/activity(sessionId, updatedAt)` · `api-session/error(sessionId, message)`。
首帧 `{type:"ready", clientId, host{home}}`；`clientId` 是应答 waterfall 的必填字段。

## 6. 与旧实现的差异（已修正）

| 旧写法 | 真相 |
|---|---|
| `session/modelCatalog{request:{sessionId}}` | 无参 |
| `session/control{request:{address}}` 每会话开一条 | **无参、Host 级一条流**，按 `sessionId` 字段路由 |
| `userQuestions/answer{agent, text}` | `{callId, answer:{answers:[{id, selected[], custom?}]}}` |
| `messageFeedback/put` 不带 `ifVersion` | `ifVersion` 必填（null = 不校验版本） |
| `job/follow{request:{…, offset}}` | 字段名是 `from` |
| `terminal/shells{sessionId}` | 无参 |
| `account/getProfile|getBalance{}` | 必须带 `client{version, locale, timezoneOffsetSeconds}` |
