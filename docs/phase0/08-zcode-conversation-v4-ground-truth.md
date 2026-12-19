# Phase 0 · 交付物 3 — ZCode "Conversation V4" 远控协议 wire schema 基准（host bundle 提取）

> 提取源：ZCode 桌面版 host bundle，解压于 `D:\VCP\_tmp_zrc2\host\out\host\`
> - `index.js`（2.5MB，extension-host / V4 服务端实现，zod 实例名 `m`）
> - `chunk-YNR7T4V4.js`（933KB，desktop 主进程 + zod v4 库 + 协议常量/schema，zod 实例名 `e`；它向 index.js 导出符号，index.js 顶部 `import{...Ob as Bo, Pd as Kq, rd as XE, Rb as KH, jf as B1, kf as F1, Qb as Ba, Sb as Kt, Lc as Dh, Kb as ZH, Tb as So, Pb as mi, C as Ih, ef as M1, gf as Fh, Dh as yG ...}from"./chunk-YNR7T4V4.js"`）
> - 提取手段：对单行 minified 文件 `grep -o`（上下文用 `.\{0,N\}`），变量名经 import/export 映射表回溯。
> 本文每节 = 解读字段表 + 原始 minified 引文（截断）+ 出处锚点。minified 引文中的 `m.`/`e.` 均为 zod；`=i(...,"name")` 是 minifier 保留的函数名标注，可作 grep 锚点。

## 0. 版本号与层次总览

**protocolVersion / wireVersion = 3**（整型）。链路证明（三层改名）：

```
chunk-YNR7T4V4.js:  ...s(To,"textFromZCodeMessageParts");u();u();u();var P8=3     ← 内部名 P8
chunk-YNR7T4V4.js 导出表:  P8 as Ob
index.js 导入:             Ob as Bo
index.js 使用:             protocolVersion:m.literal(Bo) / wireVersion:m.literal(Bo)
```

注意分层：**传输 hello / wire 帧 = 3**；而各 payload（snapshot/sessions-index/workspace-config）内是 `protocolVersion:e.literal(1)`。

栈层次（自下而上）：
```
移动端 ──WebSocket(relay, 信封 Tie{type:"data",payload:QN})──► 桌面 desktop 主进程(chunk-YNR7T4V4)
   QN = rpc-frame(By)/rpc-frame-ack(Zy)   ← 分片传输层（bridgeSessionId/recoveryId/seq/messageSeq）
桌面 ──IPC/内部──► extension-host(index.js) = V4 服务端
   v4/* RPC 方法表 zt + 通知表 ds，业务帧 = complete/fragment 信封 SI/vI（wireVersion=3）
   内层 topic 帧 xM{fromSeq,toSeq,payload{snapshot|deltas}} → snapshot=pte / deltas=uJ
```

---

## 1. protocolVersion 常量（Bo）

| 项 | 值 |
|---|---|
| Bo | `3`（整型字面量） |
| 用途 | clientHello.protocolVersion、hello.protocolVersion、wire 帧 wireVersion 的 `literal(Bo)` |

引文（chunk-YNR7T4V4.js，锚点 `var P8=3`）：
```js
s(To,"textFromZCodeMessageParts");u();u();u();var P8=3
// 导出表: P8 as Ob   →  index.js: Ob as Bo
```
出处：chunk-YNR7T4V4.js / index.js 顶部 import；用 `m.literal(Bo)` 交叉验证。

## 2. hello / clientHello

### 2.1 clientHello（client → host），schema `kI`（index.js）

| 字段 | 类型 |
|---|---|
| kind | literal `"clientHello"` |
| protocolVersion | literal `3` |
| clientId | string（服务端绑定：换 clientId → `fault.connection.clientChanged`） |
| clientKind | enum `["desktop","web","mobileRemote","mobileApp"]` optional（**手机端填 `mobileRemote`**） |
| appVersion | string |
| capabilities | strict object，全 optional boolean：`workspaceHookReviewUi, workflowRunDeltas, pluginDiscoveryUi, historyFirst` |

```js
kI=m.object({kind:m.literal("clientHello"),protocolVersion:m.literal(Bo),clientId:m.string(),
clientKind:m.enum(["desktop","web","mobileRemote","mobileApp"]).optional(),appVersion:m.string(),
capabilities:m.object({workspaceHookReviewUi:m.boolean().optional(),workflowRunDeltas:m.boolean().optional(),
pluginDiscoveryUi:m.boolean().optional(),historyFirst:m.boolean().optional()}).strict().optional()}).strict();
function yJ(e){return e.capabilities?.workflowRunDeltas===!0}i(yJ,"clientSupportsWorkflowRunDeltas");
```
服务端初始化（index.js，锚点 `fault.connection.helloRequired`）：
```js
async initializeConversationV4(K){if(D(),!u)throw new Error("fault.connection.helloRequired");
let Ie=kI.parse(K);if(p!==null&&p!==Ie.clientId)throw new Error("fault.connection.clientChanged");
p=Ie.clientId,f=yJ(Ie),g=Ie.capabilities?.pluginDiscoveryUi===!0,y=Ie.capabilities?.historyFirst===!0,l=!0}
```

### 2.2 hello 应答（host → client），schema `fat` + 严格能力 `rSe`（index.js）

| 字段 | 类型 |
|---|---|
| kind | literal `"hello"` |
| protocolVersion | literal `3` |
| connectionId | string |
| clientMode | enum `["desktop-continuous","web-remote-replayable"]` |
| deliveryProfile | enum `["continuous","replayable"]`（须与 clientMode 匹配，superRefine 强校验） |
| serverTime | number（epoch ms，Ba=`e.number()`） |
| capabilities | rSe，见下 |
| auth | `{userId?:string}` |

```js
rSe=m.object({nativeDialogs:m.boolean(),localTerminal:m.boolean(),binaryFrames:m.boolean(),
compression:m.enum(["none","permessage-deflate"]),workspaceHookReview:m.boolean().optional(),
independentPlanState:m.boolean().optional(),genUiContext:m.boolean().optional(),
workflowRunDeltas:m.boolean().optional(),pluginDiscovery:m.boolean().optional(),
historyFirst:m.boolean().optional(),inputPrediction:m.boolean().optional(),
residentRowsRange:m.boolean().optional()}),fat=m.object({kind:m.literal("hello"),
protocolVersion:m.literal(Bo),connectionId:m.string(),
clientMode:m.enum(["desktop-continuous","web-remote-replayable"]),
deliveryProfile:m.enum(["continuous","replayable"]),serverTime:Ba,capabilities:rSe,
auth:m.object({userId:m.string().optional()})}).strict().superRefine(...)
```
实际返回值示例（index.js，锚点 `desktop-continuous",deliveryProfile:"continuous"`）：
```js
helloConversationV4(){return{kind:"hello",protocolVersion:Bo,connectionId:B,
clientMode:"desktop-continuous",deliveryProfile:"continuous",serverTime:Date.now(),
capabilities:{nativeDialogs:!0,localTerminal:!0,binaryFrames:!1,compression:"none",
workspaceHookReview:!0,independentPlanState:!0,genUiContext:!0,workflowRunDeltas:!0,
historyFirst:!0,residentRowsRange:!0},auth:{}}}
```
出处：index.js，锚点 `helloConversationV4`（两处实现：literal 版 + 委托版 `dPe(t)`）。

### 2.3 连接流控（setConnectionFlowStateV4）

params `yat = {connectionId:string≥1, state:enum["saturated","drained","closed"]}`，result `vJ={}`。仅 `trusted-host-relay` 连接可用，否则 `fault.connection.flowControlForbidden` / `fault.connection.flowControlUntrusted`。
出处：index.js 锚点 `setConnectionFlowStateV4`、`uSe=m.enum(["saturated","drained","closed"])`。

## 3. RPC 方法表（zt）与通知表（ds）— index.js

```js
zt={connectionFlow:"v4/connection/flow",controllerSubscribe:"v4/controller/subscribe",
controllerResync:"v4/controller/resync",controllerUnsubscribe:"v4/controller/unsubscribe",
conversationSubscribe:"v4/conversation/subscribe",sessionsIndexReconcile:"v4/sessionsIndex/reconcile",
conversationResync:"v4/conversation/resync",conversationUnsubscribe:"v4/conversation/unsubscribe",
conversationRowsRange:"v4/conversation/rowsRange",conversationInputPrediction:"v4/conversation/inputPrediction",
conversationPlans:"v4/conversation/plans",conversationFileChanges:"v4/conversation/fileChanges",
backgroundBashOutput:"v4/conversation/backgroundBashOutput",offPeakControl:"v4/conversation/offPeakControl",
conversationFileRewindPreview:"v4/conversation/fileRewindPreview",
conversationWorkflowRunEvents:"v4/conversation/workflowRunEvents",conversationWorkflowRuns:"v4/conversation/workflowRuns",
conversationWorkflowRunArtifacts:"v4/conversation/workflowRunArtifacts",
conversationWorkflowRunArtifactData:"v4/conversation/workflowRunArtifactData",
conversationWorkflowRunArtifactRead:"v4/conversation/workflowRunArtifactRead",
conversationWorkflowRunWorkspace:"v4/conversation/workflowRunWorkspace",
conversationWorkflowRunNodeResult:"v4/conversation/workflowRunNodeResult",
usageStats:"v4/usage/stats",conversationUsage:"v4/conversation/usage",
conversationContextComposition:"v4/conversation/contextComposition",
sessionDataMeasure:"v4/storage/sessionData/measure",sessionDataPurge:"v4/storage/sessionData/purge",
sessionDeletionPreview:"v4/storage/sessionData/deletionPreview",
sessionDeletionPreviewBatch:"v4/storage/sessionData/deletionPreviewBatch",
sessionDeletionExecute:"v4/storage/sessionData/deletionExecute",
attachmentBegin:"v4/attachment/begin",attachmentChunk:"v4/attachment/chunk",
attachmentCommit:"v4/attachment/commit",attachmentAbort:"v4/attachment/abort",
attachmentRead:"v4/attachment/read",conversationAttachmentRead:"v4/conversation/attachmentRead",
conversationAttachmentStat:"v4/conversation/attachmentStat",
attachmentPreviewSource:"v4/attachment/previewSource",
commandsQuery:"v4/commands/query",command:"v4/command"}
ds={offPeakLifecycle:"v4/offPeak/lifecycle",conversationFrame:"v4/conversation/frame",
conversationTelemetryFact:"v4/telemetry/event",localTtftFacts:"v4/telemetry/local-ttft",
cuaPermissionObservation:"v4/cua/permission-observation",pluginUiToolResult:"v4/plugin-ui/tool-result",
conversationContextCompositionChanged:"v4/conversation/contextCompositionChanged",
modelRequestMetrics:"v4/telemetry/model-request-metrics",
turnAdmissionTelemetry:"v4/telemetry/turn-admission",turnFailureTelemetry:"v4/telemetry/turn-failure"}
```
RPC 消息信封（chunk-YNR7T4V4.js，JSON-RPC 风格，锚点 `Rue=e.union([MB,$B,DB,jB])`）：
```js
MB=e.object({id:ob,method:g,params:e.unknown().optional(),trace:At.optional()}).strict(),   // request
$B=e.object({method:g,params:e.unknown().optional(),trace:At.optional()}).strict(),         // notification
DB=e.object({id:ob,result:e.unknown()}).strict(),                                           // response
jB=e.object({id:ob,error:e.object({code:e.number().int(),message:g,data:e.unknown().optional()}).strict()}).strict(),
Rue=e.union([MB,$B,DB,jB])
```

## 4. subscribe / resync / unsubscribe / rowsRange

### 4.1 基础 subscribe 参数 `oSe` 与 ack `zu` / `aSe`（index.js）

| schema | 字段 |
|---|---|
| oSe（subscribe 参数基座） | topic:string；base?:`{logEpoch:string, seq:number}`；retryInitialization?:string≥1；visibility?:enum`["foreground","background"]` |
| zu（subscribe/resync ack） | subscriptionId:string；mode:enum`["snapshot","resume"]`；logEpoch:string |
| aSe（controller subscribe ack） | zu + openTiming?:sSe |
| sSe（openTiming） | version:literal 1；hostPrepareMs/providerRegistrySyncMs/taskMetaReadMs/cliRequestMs/cliBootstrapMs/cliSessionRestoreMs/historyReadyMs/initialFrameEncodeMs: int≥0 optional；cliProcessState?:enum`["spawned","reused"]`；sessionRuntimeState?:enum`["cold","warm"]`；snapshotRowCount?:int≥0 |

### 4.2 controller subscribe 参数 `wat`（index.js，ly=200）

```js
wat=oSe.extend({additionalDirectories:m.array(m.string().trim().min(1)).max(256).optional(),
connectionId:m.string(),clientMode:m.enum(["desktop-continuous","web-remote-replayable"]),
workspace:ZH.optional(),legacyTaskIds:m.array(m.string().min(1)).max(ly).optional(),
worktreeSessionIds:m.array(m.string().min(1)).max(ly).optional(),
resumeThoughtLevel:m.string().trim().min(1).optional(),workflowRunDeltas:m.boolean().optional(),
pluginDiscoveryUi:m.boolean().optional(),historyFirst:m.boolean().optional()})
```
其中 `ZH`（chunk 内部名 `z`）= workspace 定位四元组：
```js
z=e.object({workspacePath:j,workspaceIdentity:j.optional(),remoteSessionId:j.optional(),workspaceKey:j}).strict()
```
结果：controllerSubscribe→`SJ={ack:aSe}`；conversationSubscribe→`kJ={ack:zu}`；sessionsIndexReconcile→`PJ={ack:zu}`。
实际发起订阅的字段拼装（index.js，锚点 `zt.conversationSubscribe,{topic:it`）：
```js
{topic, connectionId, clientMode, workflowRunDeltas?, pluginDiscoveryUi?, historyFirst?,
 retryInitialization?(仅 historyFirst), workspace, resumeThoughtLevel?, additionalDirectories?,
 legacyTaskIds?, worktreeSessionIds?, base?, visibility?}
```

### 4.3 resync / unsubscribe（index.js）

```js
pSe=m.object({subscriptionId:m.string().trim().min(1).max(1024),
base:m.object({logEpoch:m.string().trim().min(1).max(1024),seq:m.number().int().nonnegative()}).strict().nullable(),
forceSnapshot:m.boolean().optional()}).strict(),
vat=pSe.extend({topic:m.string().trim().min(1).max(2048),connectionId:m.string().trim().min(1).max(1024)}).strict(),
IJ=m.object({ack:zu}).strict(),
Sat=m.object({topic:m.string().trim().min(1).max(2048),subscriptionId:m.string().trim().min(1).max(1024),
connectionId:m.string().trim().min(1).max(1024)}).strict()
```

### 4.4 rowsRange（历史行窗口回看）

```js
kat=m.object({workspace:So,sessionId:m.string(),clientMode:m.enum(["desktop-continuous","web-remote-replayable"]).optional(),
beforeRowId:m.number().optional(),limit:m.number().min(1).max(Kt.rowsRangeMaxLimit),
residency:m.literal("resident-only").optional()}),
CJ=m.object({rows:m.array(zk),atSeq:m.number(),atRevision:m.number().int().nonnegative(),
atLogEpoch:m.string(),hasMore:m.boolean()})
```
`So`（chunk 内部 `ic`）= `z.optional()`；`zk` = chunk `f_`（行 union，见 §6）；`Kt.rowsRangeMaxLimit=200`。

### 4.5 topic 命名

| 前缀 | 后缀 | 校验（superRefine） |
|---|---|---|
| `conversation/` | sessionId（`conversation/${t.sessionId}`） | startsWith `"conversation/"` 且 length≠13（即后缀非空） |
| `sessions-index/` | workspace 标识（`Tc(zr(K))`，workspaceIdentity） | startsWith 且 length≠15 |
| `workspace-config/` | workspace 标识 | startsWith 且 length≠17 |

出处：index.js 锚点 `Uc=xM(Kq,uJ).superRefine`、`$u=xM(B1,F1)`、`uy=xM(mJ,gJ)`。

## 5. 事件帧：内层 topic 帧 + complete/fragment 信封

### 5.1 内层帧工厂 `xM("createTopicFrameSchema")`（index.js）

| 字段 | 类型 |
|---|---|
| topic | string |
| subscriptionId | string |
| fromSeq / toSeq | number（日志序，闭区间） |
| sentAt | number（epoch ms；Ba = chunk `N=e.number()`） |
| payload | discriminatedUnion "kind"：`{kind:"snapshot", snapshot:<S>}` \| `{kind:"deltas", deltas:<D>[]}` |

```js
function xM(e,t){return m.object({topic:m.string(),subscriptionId:m.string(),fromSeq:m.number(),
toSeq:m.number(),sentAt:Ba,payload:m.discriminatedUnion("kind",
[m.object({kind:m.literal("snapshot"),snapshot:e}),
 m.object({kind:m.literal("deltas"),deltas:m.array(t)})])})}i(xM,"createTopicFrameSchema");
```
三个实例：会话 `Uc=xM(Kq,uJ)`（附加 `ttft?:Fh`、`ttftRelated?:Fh[≤16]`）；会话索引 `$u=xM(B1,F1)`；workspace-config `uy=xM(mJ,gJ)`。

### 5.2 wire 信封 complete/fragment：严格版 `SI("createTopicWireFrameSchema")` 与宽版 `vI`（index.js）

| 字段 | complete | fragment |
|---|---|---|
| wireVersion | literal 3 | literal 3 |
| kind | `"complete"` | `"fragment"` |
| deliveryKind | hJ=enum `["initial","online","recovery"]` | 同 |
| logicalFrameId | string≥1 | 同 |
| logicalFrameOrdinal | int 1..MAX_SAFE | 同 |
| topic / subscriptionId | string≥1，须与内层 frame 一致 | 同 |
| frame | `<topic帧>` | — |
| fragmentIndex | — | int≥0，且 < fragmentCount |
| fragmentCount | — | int 1..`Kt.logicalFrameAssemblyMaxFragments`(1024)，且 ≤ logicalBytes |
| logicalBytes | — | int≥1 |
| checksum | — | `{algorithm:literal"crc32", value:regex ^[0-9a-f]{8}$}` |
| dataBase64 | — | VH（base64 string） |

```js
function SI(e){return m.discriminatedUnion("kind",[m.object({wireVersion:m.literal(Bo),kind:m.literal("complete"),
deliveryKind:hJ,logicalFrameId:m.string().min(1),
logicalFrameOrdinal:m.number().int().positive().max(Number.MAX_SAFE_INTEGER),topic:m.string().min(1),
subscriptionId:m.string().min(1),frame:e}).strict(),
m.object({wireVersion:m.literal(Bo),kind:m.literal("fragment"),deliveryKind:hJ,logicalFrameId:m.string().min(1),
logicalFrameOrdinal:m.number().int().positive().max(Number.MAX_SAFE_INTEGER),topic:m.string().min(1),
subscriptionId:m.string().min(1),fragmentIndex:m.number().int().nonnegative(),
fragmentCount:m.number().int().positive().max(Kt.logicalFrameAssemblyMaxFragments),
logicalBytes:m.number().int().positive(),checksum:nSe,dataBase64:VH}).strict()])
.superRefine((t,n)=>{let r=t;if(r.kind==="fragment"){
r.fragmentIndex>=r.fragmentCount&&n.addIssue({code:"custom",message:"fragmentIndex must be smaller than fragmentCount",path:["fragmentIndex"]}),
r.fragmentCount>r.logicalBytes&&n.addIssue({code:"custom",message:"fragmentCount cannot exceed logicalBytes",path:["fragmentCount"]});return}
let o=r.frame;o.topic!==r.topic&&n.addIssue(...complete wire topic must match logical frame topic...),
o.subscriptionId!==r.subscriptionId&&n.addIssue(...)})}i(SI,"createTopicWireFrameSchema");
var nSe=m.object({algorithm:m.literal("crc32"),value:m.string().regex(/^[0-9a-f]{8}$/u)}).strict(),
hJ=m.enum(["initial","online","recovery"]);
```
`vI` 为宽容版（unknown 字段 + `.passthrough()`，用于先路由 topic 再严格校验）。wire 实例：`cSe=SI(Uc)`（conversation）、`dSe=SI($u)`、`lSe=SI(uy)`；对应通知方法 `ds.conversationFrame="v4/conversation/frame"`。

### 5.3 sessions-index 帧 payload（`B1` ← chunk `nle`；`F1` ← chunk `ole`）

**snapshot `nle`**：`{protocolVersion:literal 1, workspaceId:string, logEpoch:string, sessions:PI[]}`
**deltas `ole`**：discriminatedUnion "op"：`{op:"session.upserted", session:PI}` | `{op:"session.removed", sessionId:string}`

**session 条目 `PI`**（chunk-YNR7T4V4.js，锚点 `PI=e.object({sessionId:e.string(),workspaceId`）：

| 字段 | 类型 |
|---|---|
| sessionId / workspaceId | string |
| parentSessionId | string? |
| title | string |
| titleSource | vc.shape.titleSource?（default\|generated\|custom） |
| lastOutcome | enum`["completed","error","interrupted"]`? |
| **phase** | ty = enum`["draft","prewarming","running","completedSuccess","completedInterrupted","error"]` |
| sessionEnded / hasBackgroundWork | boolean |
| hasCompactWork | boolean? |
| workflowActivity | wI?（pluginUi subscriber 型） |
| pendingInteraction / pendingInteractionSummary | bB? / SB?（未展开） |
| goalStatus | oy.shape.status? |
| activeInputClientId | string≥1?（正被哪个客户端输入） |
| lastActivityAt | N（epoch ms） |
| lastAssistantPreview | string? |
| createdAt | N |

```js
PI=e.object({sessionId:e.string(),workspaceId:e.string(),parentSessionId:e.string().optional(),
title:e.string(),titleSource:vc.shape.titleSource.optional(),
lastOutcome:e.enum(["completed","error","interrupted"]).optional(),phase:ty,sessionEnded:e.boolean(),
hasBackgroundWork:e.boolean(),hasCompactWork:e.boolean().optional(),workflowActivity:wI.optional(),
pendingInteraction:bB.optional(),pendingInteractionSummary:SB.optional(),
goalStatus:oy.shape.status.optional(),activeInputClientId:e.string().min(1).optional(),
lastActivityAt:N,lastAssistantPreview:e.string().optional(),createdAt:N}),
nle=e.object({protocolVersion:e.literal(1),workspaceId:e.string(),logEpoch:e.string(),sessions:e.array(PI)}),
ole=e.discriminatedUnion("op",[e.object({op:e.literal("session.upserted"),session:PI}),
e.object({op:e.literal("session.removed"),sessionId:e.string()})])
```
订阅与索引对账：`subscribeSessionsIndexV4`（topic `sessions-index/<workspaceIdentity>`）、`v4/sessionsIndex/reconcile`（ack `PJ={ack:zu}`）；另有会话批量存在性查询：
```js
vB=e.object({workspaceId:e.string().min(1),sessionIds:e.array(e.string().min(1)).max(256)}).strict(),
xB=e.object({sessions:e.array(e.discriminatedUnion("exists",[e.object({sessionId:e.string(),
exists:e.literal(!1),deleted:e.literal(!1)}).strict(),e.object({sessionId:e.string(),exists:e.literal(!0),
parentSessionId:e.string().optional(),deleted:e.boolean(),title:e.string(),titleSource:vc.shape.title...
```
出处：chunk-YNR7T4V4.js（导出 `nle as jf`、`ole as kf` → index `B1/F1`）；index.js 锚点 `subscribeSessionsIndexV4(K){L();let Ie=E(K),Ke=Tc(zr(K))`。

### 5.4 workspace-config 帧 payload（`mJ`/`gJ`，index.js）

```js
fJ=m.object({configOptions:m.array(eSe),slashCommands:m.array(tSe)}),
mJ=m.object({protocolVersion:m.literal(1),workspaceId:m.string(),logEpoch:m.string(),config:fJ}),
gJ=m.discriminatedUnion("op",[m.object({op:m.literal("config.updated"),config:fJ})])
```
（`eSe`/`tSe`：configOptions 与 slashCommands 条目，未展开——移动端首版可忽略此通道。）

## 6. 会话 snapshot（`Kq` ← chunk `pte`）

| 字段 | 类型/子 schema | 说明 |
|---|---|---|
| runtimeInitialization | pj? discriminatedUnion "status"：initializing/ready/failed（各含 attemptId≥1；failed 加 reasonCode+message） | 运行时初始化状态 |
| protocolVersion | literal 1 | payload 层版本 |
| sessionId / logEpoch | string | |
| seq / revision | number | |
| control | qD，见 §10 | |
| availability | VD：`{fork:Ot,compact:Ot,switchModelConfig:Ot,setFollowupMode:Ot,queueEdit:Ot,sendQueuedNow:Ot,pauseGoal:Ot,resumeGoal:Ot,rewindFiles?:Ot}`；`Ot=discriminatedUnion("allowed")`：`{allowed:true}` \| `{allowed:false, reasonCode}` | 各操作可用性 |
| inputRouting | GD：`{mode:enum["startNow","enqueue","guide","reject","choice"], reasonCode?}` | 输入路由模式 |
| meta | vc：`{title, titleSource:enum["default","generated","custom"]}`，default `{title:"",titleSource:"default"}` | |
| sharedContextImport | Ah? | 未展开 |
| config | Qh，见 §11 | |
| modelTransition | ey?nullable：`{eventId≥1, origin:literal"registryFallback", from{provider,model}, to{provider,model}}` | |
| usage | KD，见 §12 | |
| queue | YD：`{items:JD[], autoDrain:boolean, pauseReason?:enum["stopped","manual","error"]}`；JD=队列项（Wk 基座 + dispatch.state=enum["queued","reserved","promoting"] + automationId?/toolDisallowlist?/editLock?{editorId,clientId,inputOrigin?:desktop\|mobile}） | |
| pendingInteractions | oj[]，见 §13 | |
| pendingCommands | rj[]：`{commandId, clientId, type:string, state:enum["accepted","executing"], at:N}` | |
| backgroundWorks | ij[]：`{workId, kind:enum["bash","subagent","workflow"], title, status:enum["running","resultPending","failed","cancelled"], startedAt, endedAt?, cancellable?, blocked?, parked?, resultSummary?≤4096, anchorRowId:nullable, childSessionId?}` | |
| activitySummaryDismissed / activityAvatarDismissed | b_?：`{at, workIds[], subagentIds[], workflowRunIds[]}` | |
| completedActivityCount | int≥0 nullable? | |
| subagents | aj?：`{revision:int≥0, childSessionIds[], running:y_[], endedTotal:int≥0, ended?:y_.omit(status,stopControl,parked)+{status:enum["success","failed","cancelled"],endedAt?}[]}`；y_=`{childSessionId, agentId?, toolCallId?, subagentType, title, summary?, status:enum["running","waiting","blocked"], parked?, stopControl?{taskId,executionId}, startedAt?}` | |
| workflowRuns | Hk? | 未展开 |
| goal | oy?nullable：`{summaryHidden?, targetId, objective, summaryTitle?nullable, timeUsedSeconds:int≥0, activeRunStarte...}`（截断） | |
| plan | cj?nullable（内含 sj：`{iteration:int≥1, items:{id,content,status:enum["pending","inProgress","completed"]}[], updatedAt}`） | |
| latestFileChanges | Xh?nullable | 未展开 |
| workspaceHookAdmission | uj?nullable：`{pendingCount:int≥0, bundleDigest, workspaceIdentity?}` | |
| workspaceMcpAdmission | dj?nullable：`{pendingCount, bundleDigest:regex ^[a-f0-9]{64}$, workspaceIdentity?:≥1}` | |
| rows | lj：`{window:f_[], totalCount:number, firstRowId:number?nullable}` | |

原始引文（chunk-YNR7T4V4.js，锚点 `pte=e.object({runtimeInitialization`）：
```js
pte=e.object({runtimeInitialization:pj.optional(),protocolVersion:e.literal(1),sessionId:e.string(),
logEpoch:e.string(),seq:e.number(),revision:e.number(),control:qD,availability:VD,inputRouting:GD,
meta:vc.default({title:"",titleSource:"default"}),sharedContextImport:Ah.optional(),config:Qh,
modelTransition:ey.nullable().default(null),usage:KD,queue:YD,pendingInteractions:e.array(oj),
pendingCommands:e.array(rj),backgroundWorks:e.array(ij),activitySummaryDismissed:b_.optional(),
activityAvatarDismissed:b_.optional(),completedActivityCount:e.number().int().nonnegative().nullable().optional(),
subagents:aj.optional(),workflowRuns:Hk.optional(),goal:oy.nullable(),plan:cj.nullable(),
latestFileChanges:Xh.nullable().optional(),workspaceHookAdmission:uj.nullable().default(null),
workspaceMcpAdmission:dj.nullable().optional(),rows:lj})
```
对应 state.updated patch `Vve`（index.js）= 上述字段同名全 optional 版（含 runtimeInitialization/revision/control/.../workspaceMcpAdmission）。

## 7. deltas ops（`uJ`，index.js）

| op | 字段 |
|---|---|
| `row.appended` | row:XE（=chunk Sc/f_ 行 union，见 §8） |
| `row.upserted` | row:XE |
| `row.removed` | fromRowId:number |
| `row.delta` | rowId:number；path:KH（=chunk `E8=e.enum(["text","inputText","output.text","summaryText"])`）；append:string（增量追加文本） |
| `state.updated` | patch:Vve（§6 snapshot 的 optional 版） |
| `pluginUi.resourceUpdated` | pluginId, serverName, uri, subscribers:wI[] |
| `pluginUi.resourceListChanged` | pluginId, serverName, subscribers:wI[] |
| `pluginUi.instanceClosed` | pluginId, serverName, subscribers:wI[] |
| `pluginUi.appToolCall` | activity?/cancelled?:boolean, pluginId, serverName, subscribers:wI[], callId, toolName, arguments:record(string,unknown) |
| `workflowRun.updated` | runId:Iu.shape.runId, revision:Uk.shape.revision, run?:Jve, cleared?:cJ[], removedActors?≤maxActors, removedNodes?≤maxNodes, actors?:JE[]≤maxActors, nodes?:Sq[]≤maxNodes |
| `workflowRun.removed` | runId, revision |

`wI`（pluginUi subscriber）= `{scopeId:string, generation:int≥0, ...}`（引文截断处）。
引文见 index.js 锚点 `uJ=m.discriminatedUnion("op"`。

## 8. 会话行 union（`XE` ← chunk `Sc`；`f_` = union([Sc, BD])）

**基座 `ft`（每行共有）**：
```js
ft={rowId:e.number(),turnId:e.string(),entityId:e.string().min(1).optional(),
productTurnId:e.string().min(1).optional(),visibility:e.literal("visible").optional(),
createdAt:N,createdAtSeq:e.number(),actions:e.object({canFork:e.literal(!0).optional(),
canEdit:e.literal(!0).optional(),canRetry:e.literal(!0).optional(),canRewindFiles:e.literal(!0).optional(),
editDisposition:e.enum(["rewind","fork"]).optio...   ← 截断
```

**kind 全集与各 variant 关键字段**（chunk-YNR7T4V4.js，锚点 `Sc=e.discriminatedUnion("kind",[Xh,AD,OD,zD,$D,DD,jD,g_,LD]`）：

| kind | variant | 关键字段（截选） |
|---|---|---|
| turnHeader | Xh | origin:enum`["userInput","backgroundResult","goalContinuation","editRerun","workflowLaunch"]`；executionKind?:enum`["agent","controlOnly"]`；sourceCommandId?；historyRoundCount?:int≥0；**state:enum`["running","completedSuccess","completedInterrupted","failed"]`**；startedAt；endedAt?；activeMs?；outputTokens?:int≥0；modelDurationMs?/toolDurationMs?/otherDurationMs?；workSegments?:ED[]；originMeta?；workflowLaunch?；fileChanges?{version?,discontinuous?,additions,deletions,files,state?:enum["active","reverted"]} |
| userInput | AD | inputKind?:enum`["sendText","sendGoalCommand"]`；inputOrigin?:enum`["desktop","mobile"]`；text:string；epilogueStart?:int≥0；origin:enum`["realUser","backgroundResult","goalContinuation","mailbox","synthetic","workflowLaunch"]`；originMeta?{backgroundSource?:bash\|subagent\|workflow, workId?, senderSessionId?, senderLabel?}；guided?:true；sourceCommandId?/rootSourceCommandId?/clientId?；highspeed?；attachments?:cc[]；source?；modelSelection?/mode?/planEnabled?；botGroupSource?；conversationQuotes? |
| assistantText | OD | assistantResponseId?:≥1；text:string；**state:enum`["streaming","complete","interrupted","failed"]`**；model?；feedback?:enum`["like","dislike"]` |
| reasoning | zD | assistantResponseId?；text；**state:enum`["streaming","complete","interrupted"]`**；durationMs? |
| toolCall | $D | assistantResponseId?；toolCallId；toolName；**status:enum`["inputStreaming","pendingApproval","running","success","error","cancelled"]`**；inputText；input?；cuaApp?{pid,name≤256,bundleId?≤512}；output?:d_（`{text, display?, truncated?{totalBytes,ref}}`）；display?；error?{code,message}；progress?:p_（`{bytes?,previewLine?≤?,fraction?0..1,total?,message?≤200,updatedAt}`）；outputPreview?；approvalInteractionId?；backgrounded?:true；workId?；startedAt?/endedAt? |
| artifact | DD | artifactVersionId；logicalArtifactKey；displayName；artifactType:Do=enum`["pdf","pptx","docx","xlsx","image","html","md","text"]`；mimeType；sizeBytes:int≥0；sha256:^[0-9a-f]{64}$；ref；state:literal"current" |
| subagent | jD | parentToolCallId?；subagentType；**status:enum`["running","success","failed","cancelled"]`**；summaryText；childSessionId?；backgrounded?:true；workId?；startedAt?/endedAt? |
| hookInvocation | g_ | hookInvocationId≥1；hookEventName:enum`["SessionStart","UserPromptSubmit","PreToolUse","PermissionRequest","PostToolUse","PostToolUseFailure","Stop"]`；hookCount:int≥1；state:enum["running","completed","failed"]；startedAt；endedAt?；durationMs?；lane:enum`["assistantWork","toolBefore","toolAfter"]`；anchorToolCallId?；executions:m_[]（m_={hookRunId,hookIndex,didExecute,state,outcome?:enum["success","blocked","failed","cancelled","timed_out"],blockReason?,startedAt,endedAt?,durationMs?,displayName,sourceKind:enum["user","plugin","project"],pluginName?,toolName?}） |
| timelineMarker | LD | sourceCommandId?；lane?:ND=enum`["assistantWork","turnTailBoundary","lightBoundary"]`；marker:UD（union：compact{origin manual\|auto,status running\|success\|failed\|noop\|cancelled,tokensBefore?,tokensAfter?,summaryRef?} / forkNotice{parentSessionId,parentRowId} / forkCreated{childSessionId,atRowId} / modelChange{fromProvider?,fromModel?,toProvider,toModel,toThought} / worktreeCreated{path,sha,ref?,output} / goalSet{...}…截断） |
| unreadable | BD | transform 兜底：`{rowId,turnId,createdAt,createdAtSeq,kind:"unreadable",sourceKind:<原kind字符串>}`（**移动端必须容忍未知 kind**） |

行内附件 `cc`（= index.js 命令 attachments 里的 `Dh`，chunk 导出名 `Lc`）：
```js
cc=e.object({ref:e.string(),fileName:e.string(),mime:e.string(),bytes:e.number(),
sourceKind:$h.optional(),   // $h=e.enum(["clipboard-text","topic-history"])
messageCount:e.number().int().nonnegative().optional(),previewRef:e.string().optional()}).strict()
```
出处：chunk-YNR7T4V4.js，锚点 `Sc=e.discriminatedUnion("kind"`、`ft={rowId`、`cc=e.object({ref`；导出映射 `Sc as rd`→index `XE`、`E8 as Rb`→index `KH`、`f_ as sd`→index `zk`、`cc as Lc`→index `Dh`。

## 9. 命令（v4/command）

### 9.1 命令 envelope `Yct` 与 ack `UM`（index.js）

| envelope 字段 | 类型 |
|---|---|
| workspace | So（z.optional()：{workspacePath, workspaceIdentity?, remoteSessionId?, workspaceKey}） |
| pluginDiscoveryUi | literal true? |
| inputOrigin | enum["desktop","mobile"]?（手机端填 "mobile"） |
| ttft | M1?（=`uB`：{version:1, observationId:uuid, localOnly?:true}） |
| commandId | string（客户端生成，幂等键） |
| clientId | string |
| sessionId | string \| null |
| baseRevision | number?（乐观锁：期望的 snapshot.revision） |
| baseLogEpoch | string≥1? |
| type | NSe = enum(Object.keys(zc))，见 9.2 |
| payload | unknown（按 zc[type].parse 校验） |
| issuedAt | Ba（number，epoch ms） |

```js
Yct=m.object({workspace:So,pluginDiscoveryUi:m.literal(!0).optional(),
inputOrigin:m.enum(["desktop","mobile"]).optional(),ttft:M1.optional(),commandId:m.string(),
clientId:m.string(),sessionId:m.string().nullable(),baseRevision:m.number().optional(),
baseLogEpoch:m.string().trim().min(1).optional(),type:NSe,payload:m.unknown(),issuedAt:Ba});
UM=m.object({memoryEnabled:m.boolean().optional(),ttftExcluded:m.literal("capacity").optional(),
commandId:m.string(),status:m.enum(["accepted","rejected","stale","duplicate","noop","failed"]),
reasonCode:m.string().optional(),message:m.string().optional(),revisionAtDecision:m.number(),
result:BSe.optional()})
```

**stale/CAS 重试语义**（index.js，锚点 `i(ub,"sendHostCasCommandV4")`）：客户端带 `baseRevision` 发送；若 ack `status==="stale"`，服务端在 `revisionAtDecision` 给出当前 revision，客户端把 baseRevision 更新为该值重发，**默认最多 4 次**（maxAttempts??4），仍 stale 则抛 `lb`（消息含"连续 stale，放弃重试"）。
```js
async function ub(e){let t=e.maxAttempts??4,n=0,r=null;for(let o=0;o<t;o++){
let s=await e.send(oi({type:e.type,payload:e.payload,sessionId:e.sessionId,baseRevision:n,
...e.clientId?{clientId:e.clientId}:{}}));
if(s.status==="stale"){r=s,n=s.revisionAtDecision;continue}return gs(e.type,s,e.contextMessage)}
throw new lb(e.type,r??{commandId:"",status:"stale",revisionAtDecision:n},...)}i(ub,"sendHostCasCommandV4");
```

### 9.2 命令类型全集 = `Object.keys(zc)`（NSe），zc 注册表（index.js，锚点 `zc={createSession:m.object({`）

createSession, createSelectionSideSession, sendText, sendGoalCommand, stop, stopSubagent, compact, forkAssistant, applyFileRewind, editUserQuery, retryTurn, setAssistantFeedback, setHighspeedMetrics, sendQueuedNow, lockQueueItemEdit, releaseQueueItemEdit, editQueueItem, applyQueueItemsConfig, reorderQueueItem, deleteQueueItem, setAutoDrain, resolveInteraction, respondWorkspaceHookReview, toggleWorkspaceHookReviewItem, revokeWorkspaceHookTrust, requestWorkspaceHookReview, snoozeInteractionAutoResolution, switchModelConfig, switchCollaborationMode, setFollowupMode, pauseGoal, resumeGoal, cancelBackgroundWork, resumeWorkflowRun, startSavedWorkflow, amendWorkflowRunSettings, setWorkflowRunAutoResume, renameSession, deleteSession, discardSharedContext（共 40 个）

### 9.3 各命令 payload schema（zc 各项，minified 原文截选）

```js
zc={createSession:m.object({sessionId:m.string().min(1).optional(),
additionalDirectories:m.array(m.string().min(1)).max(256).optional(),workspaceId:m.string(),
cwd:m.string().trim().min(1).optional(),worktreeCreation:n6.optional(),
permissionScope:m.literal("session").optional(),
firstInput:m.object({text:m.string(),attachments:m.array(Dh).optional(),modelSelection:Nn.optional(),
mode:Pu.optional(),planEnabled:m.boolean().optional(),source:Lk.optional()}).optional(),
config:QJ.optional(),mcpServers:m.array(Q1).optional(),offPeakToolEnabled:m.boolean().optional(),
dynamicWorkflowEnabled:m.boolean().optional(),dynamicWorkflowMode:m.enum(cH).optional()}),
createSelectionSideSession:m.object({firstInput:m.object({text:m.string().trim().min(1),
modelSelection:Nn.optional()}).optional()}),
sendText:m.object({text:m.string(),attachments:m.array(Dh).optional(),
requestedDelivery:m.enum(["startNow","queue","guide"]).optional(),genUiContext:ZE.optional(),
browserAmbientContext:IK.optional(),context_refs:m.array(VE).max(1).optional(),source:Lk.optional(),
heldQueueDisposition:m.enum(["clearQueueAndSend","keepQueueAndSend"]).optional(),
expectedHeldQueueItemIds:m.array(m.string().min(1)).optional(),modelSelection:Nn.optional(),
modelSelectionBasis:Nn.optional(),mode:Pu.optional(),planEnabled:m.boolean().optional(),
modelExecution:Nk.optional(),highspeedMeta:Bk.optional(),
automationId:m.string().min(1).optional(),offPeakTaskId:m.string().min(1).optional(),
offPeakRunType:m.enum(["init","resume"]).optional(),botDeliveryTarget:iq.optional(),
inputOrigin:m.enum(["desktop","mobile"]).optional(),botGroupSource:aq.optional(),
conversationQuotes:xk.optional(),toolDisallowlist:m.array(m.string().min(1)).optional()})
.superRefine(...automationId 与 offPeakTaskId 互斥；offPeakRunType 需 offPeakTaskId...),
sendGoalCommand:m.object({text:m.string(),displayText:m.string().optional(),modelSelection:Nn.optional(),
mode:Pu.optional(),planEnabled:m.boolean().optional(),
heldQueueDisposition:m.enum(["clearQueueAndSend","keepQueueAndSend"]).optional(),
expectedHeldQueueItemIds:m.array(m.string().min(1)).optional()}),
stop:m.object({expectedForegroundExecutionId:m.string().min(1).optional()}),
stopSubagent:m.object({taskId:m.string().min(1),executionId:m.string().min(1)}).strict(),
compact:m.object({modelSelection:Nn.optional()}),
forkAssistant:m.object({target:mi,targetCwd:DSe.optional()}),
applyFileRewind:m.object({target:mi}),
editUserQuery:m.object({target:mi,newText:m.string(),replacementKind:GE.optional(),
contextAttachmentCount:m.number().int().nonnegative().optional(),genUiContext:ZE.optional(),
context_refs:m.array(VE).max(1).optional(),source:Lk.optional(),conversationQuotes:xk.optional(),
attachments:m.array(Dh).optional(),modelSelection:Nn.optional(),modelExecution:Nk.optional(),
highspeedMeta:Bk.optional(),workspaceMode:m.enum(["preserve","rewind"]).optional(),
mode:Pu.optional(),planEnabled:m.boolean().optional()}).superRefine(WM),
retryTurn:m.object({target:mi}),
setAssistantFeedback:m.object({target:mi,feedback:m.enum(["like","dislike"]).nullable()}),
setHighspeedMetrics:m.object({target:mi,regularTps:m.number().positive(),
outputTokens:m.number().int().nonnegative(),durationMs:m.number().nonnegative(),
highspeedTps:m.number().positive(),savedDurationMs:m.number().nonnegative(),
modelDurationMs:m.number().nonnegative().optional(),toolDurationMs:m.number().nonnegative().optional(),
otherDurationMs:m.number().nonnegative().optional()}),
sendQueuedNow:m.object({queueItemId:m.string(),modelSelection:Nn.optional(),
modelExecution:Nk.optional(),highspeedMeta:Bk.optional()}).superRefine(WM),
lockQueueItemEdit:m.object({queueItemId:m.string(),editorId:m.string().min(1)}),
releaseQueueItemEdit:m.object({queueItemId:m.string()}),
editQueueItem:m.object({queueItemId:m.string(),newText:m.string(),
editorId:m.string().min(1).optional(),attachments:m.array(Dh).optional(),
conversationQuotes:xk.optional(),modelSelection:Nn.optional(),mode:Pu.optional(),
planEnabled:m.boolean().optional()}),
applyQueueItemsConfig:m.object({queueItemIds:m.array(m.string()).min(1),modelSelection:Nn.optional(),
mode:Pu.optional()}).refine(e=>e.modelSelection!==void 0||e.mode!==void 0,
{message:"applyQueueItemsConfig requires modelSelection or mode"}),
reorderQueueItem:m.object({queueItemId:m.string(),beforeQueueItemId:m.string().nullable()}),
deleteQueueItem:m.object({queueItemId:m.string()}),
setAutoDrain:m.object({autoDrain:m.boolean()}),
resolveInteraction:m.object({interactionId:m.string(),
answer:m.object({optionId:m.string().optional(),freeText:m.string().optional(),
action:m.enum(["accept","decline","cancel"]).optional(),
content:m.record(m.string(),m.unknown()).optional()})}),
respondWorkspaceHookReview:Ek.extend({decision:JH}),
toggleWorkspaceHookReviewItem:Ek.extend({reviewItemId:m.string().trim().min(1),enabled:m.boolean()}),
revokeWorkspaceHookTrust:m.union([Ek.extend({reviewItemIds:m.array(m.string().trim().min(1)).min(1)}),YH]),
requestWorkspaceHookReview:XH,
snoozeInteractionAutoResolution:m.object({interactionId:m.string()}),
switchModelConfig:m.object({provider:m.string(),model:m.string(),thought:m.string()}),
switchCollaborationMode:m.object({mode:m.enum(["build","edit","plan","yolo","guarded"])}),
setFollowupMode:m.object({mode:m.enum(["queue","guide"])}),
pauseGoal:m.object({}),resumeGoal:m.object({}),
cancelBackgroundWork:m.object({workId:m.string()}),
resumeWorkflowRun:m.object({workId:m.string(),name:m.string().optional()}),
startSavedWorkflow:m.object({name:m.string().min(1),scope:m.enum(["project","global"]).optional(),
args:m.record(m.string(),m.unknown()).optional()}),
amendWorkflowRunSettings:e6,
setWorkflowRunAutoResume:m.object({workId:m.string(),enabled:m.boolean()}),
renameSession:m.object({title:m.string()}),deleteSession:m.object({}),
discardSharedContext:m.object({contextId:m.string().trim().min(1)}).strict()},NSe=m.enum(Object.keys(zc));
```
`mi`（target，chunk `T8`）= `{rowId:int≥0, entityId:string.trim().min(1)}` strict —— 行级操作靠 rowId+entityId 定位。
`Nn`（modelSelection，chunk `Z`）= `{providerId:string.trim().min(1), modelId:string.trim().min(1), options?:{reasoningLevel?:string}}` strict。

### 9.4 命令结果 union `BSe`（按 result.type 判别；截选）

```js
BSe=m.discriminatedUnion("type",[m.object({type:m.enum(["createSession","createSelectionSideSession","forkAssistant"]),
sessionId:m.string(),input:m.object({delivery:m.enum(["startNow","queue","guide"]),inputId:m.string(),
messageId:m.string().optional()}).optional()}),
m.object({type:m.literal("resolveInteraction"),resolvedBy:m.object({clientId:m.string(),
optionId:m.string().optional()})}),
m.object({type:m.literal("applyFileRewind"),applied:m.boolean(),preview:py,response:m.string()}),
m.object({type:m.literal("editUserQuery"),disposition:m.enum(["rewind","fork","blocked"]),
sessionId:m.string().min(1),replacementKind:GE.optional(),reasonCode:m.string().min(1).optional(),preview:py.optional()}),
m.object({type:m.literal("startSavedWorkflow"),runId:m.string().min(1),toolCallId:m.string().min(1)}),
t6,   // {type:"amendWorkflowRunSettings", runId, toolCallId, supersededRunId?}
m.object({type:m.literal("inputAccepted"),delivery:m.enum(["startNow","queue","guide"]),inputId:m.string(),
messageId:m.string().optional()}),
m.object({type:m.literal("inputDisposition"),delivery:m.enum(["startNow","queue","guide"])})])
```

### 9.5 命令查询 v4/commands/query

```js
s6=m.object({sessionId:m.string().nullable(),commandId:m.string().min(1)}).strict(),
jM=m.object({commands:m.array(s6).min(1).max(64),clock:m.literal(!0).optional()})
.strict().refine(e=>!e.clock||e.commands.every(t=>t.sessionId===null),"clock probes cannot query session commands")
```

## 10. control schema（模型/思考等级当前值 + 会话阶段）

`qD`（chunk-YNR7T4V4.js，锚点 `qD=e.object({phase:ty`）：

| 字段 | 类型 |
|---|---|
| phase | ty = enum`["draft","prewarming","running","completedSuccess","completedInterrupted","error"]` |
| sessionEnded | boolean |
| canStop | boolean |
| stopState | enum`["idle","stoppable","stopping"]` |
| stopTargetKind | ZD（未展开） |
| activeWorks | S_[]（未展开） |
| lastError | WD?nullable |
| apiRetry | FD?nullable |

```js
qD=e.object({phase:ty,sessionEnded:e.boolean(),canStop:e.boolean(),
stopState:e.enum(["idle","stoppable","stopping"]),stopTargetKind:ZD,activeWorks:e.array(S_),
lastError:WD.nullable(),apiRetry:FD.nullable()}),ty=e.enum(["draft","prewarming","running","completedSuccess","completedInterrupted","error"])
```
模型当前值在 **config**（§11 的 Qh：provider/model/thought），模型切换命令 `switchModelConfig{provider,model,thought}`（三字段均必填 string）。

## 11. config schema（Qh，chunk-YNR7T4V4.js）

```js
Qh=e.object({modelSelection:Z.optional(),provider:e.string(),model:e.string(),thought:e.string(),
thoughtLevels:e.array(e.string()).default([]),
followupMode:e.enum(["queue","guide"]),mode:e.string().default("build"),
planEnabled:e.boolean().optional(),
permissionGrant:e.object({interactionId:e.string().min(1)}).optional(),
planTransition:e.object({toolCallId:e.string(),planEnabled:e.boolean()}).optional()})
```

## 12. usage schema（KD + cache/breakdown，chunk-YNR7T4V4.js）— 油表显示用

```js
KD=e.object({contextWindow:e.object({usedTokens:e.number(),maxTokens:e.number(),
autoCompactThresholdTokens:e.number().nullable(),
cache:Ih.optional(),breakdown:wh.optional()}).nullable(),
cumulative:e.object({inputTokens:e.number(),outputTokens:e.number(),
cacheReadTokens:e.number(),cacheWriteTokens:e.number()})}),
Ih=e.object({inputTokens:int≥0,cacheReadTokens:int≥0,cacheWriteTokens:int≥0,
latestHitRate:number?nullable,hitRateRequestCount?:int≥0,totalInputTokens?:int≥0,
totalCacheReadTokens?:int≥0,totalCach...   ← 截断
wh=e.array(i$), i$=e.object({source:r$,chars:int≥0}).strict(),
r$=e.enum(["system_prompt","meta_user_context","skills","tool_prompt","system_tool_schemas","mcp_tool_schemas","messages"])
```

## 13. pendingInteractions（oj，chunk-YNR7T4V4.js）— 审批/提问

| 字段 | 类型 |
|---|---|
| interactionId | string |
| kind | enum`["permission","userInput","workspaceHookReview","pluginInstall"]`（须与 payload.kind 一致，superRefine） |
| anchorRowId | number?nullable |
| createdAt | N |
| autoResolution | ny?：discriminatedUnion "state"：`{state:"hiddenGrace"\|"visibleCountdown", startedAt, visibleAt, deadlineAt}` \| `{state:"snoozed", startedAt, snoozedAt}`（workspaceHookReview/pluginInstall 禁用 autoResolution） |
| payload | discriminatedUnion "kind"：QD \| nj \| vk \| Ck |

```js
oj=e.object({interactionId:e.string(),kind:e.enum(["permission","userInput","workspaceHookReview","pluginInstall"]),
anchorRowId:e.number().nullable(),createdAt:N,autoResolution:ny.optional(),
payload:e.discriminatedUnion("kind",[QD,nj,vk,Ck])}).superRefine(...)
```
payload variant：
- **permission**（QD）：`{kind:"permission", toolCallId, toolName, summary, detail:unknown, freeText?:boolean, origin?:gt, display?, modeSwitch?:enum["choose","fullAccessOnly"], fullAccessOption?:h_+{optionId:literal XD, kind:"custom"}, options:h_[]}`
- **userInput**（nj）：`{kind:"userInput", prompt, freeText:boolean, options?:{optionId,label}[], sensitive?:boolean, toolName?/toolCallId?/traceId?, input?/schema?:unknown, questions?:tj[]（tj={question,header,options:{value,label,description?,preview?}[],multiSelect?}）, currentQuestionIndex?, answerDrafts?:record(string,string[]), origin?}`
- **workspaceHookReview**（vk）：`{kind, reviewFlowId, generation, interactionId, sessionId, taskId, runId, workspaceIdentity, workspaceLabel, remoteSessionId?, bundleDigest:Eo, createdAt, deadlineAt, sourceFiles:{path,displayPath,editable}[], summary:{eventCount,hookCount,pendingCount}, items:{reviewItemId,event(enum 7 hook 事件),matcher?,type:enum["command","process"],displayName,displayCommand,sourcePath,resolvedTimeoutMs,resolvedMaxOutputBytes,executionMode:enum["foreground","background"],configuredEnabled,editable,trustState:s$}[], warningCode:literal"workspace_hooks_execute_code"}` strict + superRefine（deadlineAt≥createdAt、hookCount=items.length、interactionId 与 payload 一致）
- **pluginInstall**（Ck）：`{kind, pluginId≤256, name≤256, displayName?≤512, displayNameI18n?, description?≤4000, descriptionI18n?, icon?≤2048, reason:trim 1..2000, action:enum["install","enable"], scope:enum["user","workspace"], toolCallId}` strict

## 14. 附件三段式（v4/attachment/*）

**常量**（两处等值：chunk `Ee` = index `Kt`，锚点 `Ee={maxFrameBytes` / `WI=384*1024`）：

| 常量 | 值 |
|---|---|
| attachmentMaxBytes | 20\*1024\*1024 = 20MB |
| attachmentChunkMaxBytes | 512\*1024（解码后单 chunk 上限） |
| attachmentPreviewMaxBytes | 31457280 = 30MB |
| attachmentStatMaxBytes | 2GB |
| attachmentUploadMaxChunks | 64 |
| attachmentUploadMaxStagedBytes / TTL | 64MB / 5\*6e4 ms |
| attachmentUnreferencedTtlMs | 24h |
| **WI（原始 chunk 字节）** | **384\*1024 = 393216**（index.js 上传器 `bN=384*1024` 同值；base64 上限 = WI/3\*4 = 524288 字符） |

uploadId `Jf` = string 1..128 regex `^[A-Za-z0-9][A-Za-z0-9._:-]*$`；checksum `SSe` = regex `^sha256:[0-9a-f]{64}$`。

| RPC | params（index.js 变量） | result |
|---|---|---|
| v4/attachment/begin | `Eat`: {workspace, connectionId≥1, uploadId:Jf, sessionId≥1, fileName:1..255 无 \0\r\n, mime:3..255 token/token, totalBytes:0..20MB, totalChunks:0..64, checksum:SSe} + superRefine（totalBytes===0 ⇔ totalChunks===0） | `PI` union "state"：`{uploadId,state:"staging",nextChunkIndex:int≥0}` \| `{uploadId,state:"committed",nextChunkIndex,ref≥1}` |
| v4/attachment/chunk | `xat`: {connectionId, uploadId, sessionId, chunkIndex:int≥0, dataBase64} + base64 严格校验且解码 ≤ attachmentChunkMaxBytes | `II`: {uploadId, nextChunkIndex}（须 == chunkIndex+1，否则客户端报 "Invalid attachment upload progress"） |
| v4/attachment/commit | `Mat`: {connectionId, uploadId, sessionId} | `CI=vSe`: {ref≥1} |
| v4/attachment/abort | {connectionId, uploadId, sessionId} | `bI` = `{}` strict |
| v4/attachment/read | `xJ`: {workspace, sessionId, ref, target?+attachmentIndex?（成对）, offset:int≥0, limit:1..512KB} | `DJ`-型：{dataBase64, mediaType, totalBytes≤30MB, nextOffset:int≥1?nullable} |
| v4/attachment/previewSource | `MJ`: {workspace, sessionId, ref, target?+attachmentIndex?, clientMode:enum["desktop-continuous","web-remote-replayable"]} | `OJ` union：{kind:"local_path", path≥1, mediaType video/*} \| {kind:"chunked"}（chunked 再走 DJ 分页） |

流程（index.js 客户端实现，锚点 `attachmentBeginV4({...c,fileName`）：整文件读入 → sha256 → begin（state=staging 时按 `bN=384*1024` 切片逐个 chunk，`dataBase64=a.subarray(f*bN,(f+1)*bN).toString("base64")`，nextChunkIndex 必须递增）→ commit 取 ref。
（chunk-YNR7T4V4.js 另有一套稍宽的同名 schema：`_ue`（fileName≤1024、totalChunks≤ceil(20MB/WI)）、`Cue`（dataBase64≤WI/3*4），锚点 `_ue=e.object({fileName`。）

## 15. IPC 通道名全集（chunk-YNR7T4V4.js，锚点 `kfe={File:"file"`）

file, media-preview, system, terminal, git, **git-checkpoint**, setting, credential, cua-permission, cua-pip-session, broadcast, **zcode-task**, window-controller, **zcode-agent**, **zcode-session**, project, managed-worktrees, managed-worktree-inventory, task-groups, remote-projects, window-project, window-remote-projects, window-project-changes, conversation-share, file-watcher, oauth, provider-settings, model-selection, provider-provisioning-target, source-server-workspace, source-server-management, device-sync-state, provider-provisioning-status, extensions, extension-views, extension-grants, usage-stats, coding-plan-subscription, client-config, client-scenes, cloud-content, marketing-touch, voice-input, skills, skill-sync, mcp-sync, plugin-sync, user-config-sync, plugins, plugin-management, plugin-ui-bridge, plugin-ui-sampling, plugin-ui-app-tools, subagents, commands, hooks, memory, output-style, settings-sync, bots, feedback, prompt-attachment-transfer, off-peak-task, highspeed-card, onboarding-record

（对比旧认知 "file system terminal git git-checkpoint setting credential zcode-agent zcode-session zcode-task"：`file system` 已是 `file`+`system` 两条；大量新通道为本次新增。）
另：`_fe={messageKey:"__zcodeDesign",maxMessageBytes:256*1024}`；IPC host 能力头 `Cfe="x-zcode-rpc-host-capability"`。

## 16. workspace-list / workspace-bridge（chunk-YNR7T4V4.js，移动控制通道 b1 union）

控制通道消息 union `b1`（`zcode_type` 判别；成员含 `...y1`）：

| zcode_type | 字段（截选） |
|---|---|
| telemetry-report | event:union(Ic,py) |
| bootstrap-request | terminalClientSessionId?:de, requestId |
| bootstrap-response | requestId, success:true, result:h1={windowControlSessionId, desktopAppVersion?, workspaces:yw, initialViewState?:hb, mobileViewState?:hb, mobileTaskViewEpoch?:de} |
| workspace-list-request | requestId |
| workspace-list-response | requestId, success:true, **result:fw** |
| workspace-list-updated | result:fw |
| **workspace-bridge-open** | terminalClientSessionId?:de, requestId, **bridgeSessionId:de**, bridgeGeneration?:int≥0, recoveryId?:de, workspaceKey, taskId?/taskHostId?/fileTreeTaskId?, project?{projectId:null\|string, hostId?, draftId?:uuid, reuseDraft?:bool}+refine（draft 不能指向已有 task；fileTreeTaskId 必须带 taskHostId 等） |
| **workspace-bridge-ready** | requestId, bridgeSessionId, bridgeGeneration?, recoveryId?, **bridge:m1** |
| **workspace-bridge-error** | requestId, bridgeSessionId?, bridgeGeneration?, recoveryId?, **reason:mb**, error:string |
| workspace-reconnect-request / -response | requestId, workspaceKey；response success:true \| success:false+error |
| mobile-view-state-update | viewState:hb, deviceInfo?:f1 |
| mobile-task-view-update | epoch:de, seq:int≥0, bridgeSessionId:de, bridgeGeneration?, view:g1?nullable |
| mobile-task-view-request | epoch:de |
| platform-request / platform-response | requestId, method:gb, args?/result/error；gb=enum`["isDockerAvailable","listWSLDistros","listDockerContainers","listSSHConfigAliases","loadMcpFromUserDirectory","saveMcpToUserDirectory","migrateLegacyCommonMcp"]` |
| rpc-frame / rpc-frame-ack | 见 §18（By/Zy） |
| bridge-degraded | bridgeSessionId:de, bridgeGeneration?, recoveryId?, reason:enum`["rpc-transport-fault","rpc-frame-gap","buffer-overflow","buffer-timeout","source-session-replaced","terminal-owner-ended"]`, seq?:int≥0, expectedSeq?:int≥0, droppedCount?:int≥0 |
| app-error | requestId?, bridgeSessionId?, reason:mb, error |
| mobile-diagnostic | event:enum`["state-transition","socket-close","socket-error","recover-start","recover-scheduled","pair-status","failure"]`, timestamp, state?/previousState?/pairStatus{waiting,matched}/closeCode/closeReason/wasClean/wasPaired/failureReason:mb?/... |
| y1 组 | workspace-create-request{name} / workspace-create-response{success,workspacePath?,projectId?,hostId?} / task-pin / task-archive / ... |

**fw（workspace-list-result）**：`{workspaces:yw, activeWorkspaceKey?:y, activeTaskId?:y}`；
**yw = p1[]**：`{workspacePath, workspaceIdentity?, remoteSessionId?, label, workspacePurpose?:enum["project","conversation"], kind:enum["local","remote"], connectionState?:enum["connected","disconnected","reconnecting"], lastConnectionError?}`。
**m1（bridge info）**：union "kind"：`local{terminalOwnerId?, bridgeSessionId, bridgeGeneration?, recoveryId?, workspaceKey, workspacePath, initialTaskId?}` \| `remote{...同前+workspaceIdentity, workspacePurpose?, remoteSessionId, initialTaskId?, capabilities?{windowProjectDirectory?:true}}`。
**mb（bridge 错误原因全集）**：`["session-not-found","session-expired","session-conflict","workspace-closed","desktop-disconnected","invalid-mobile-connection","desktop-bootstrap-timeout","connection-recovery-timeout","relay-unavailable","unsupported-action","unexpected-error"]`。
ID 基元 `de` = `y.max(256).regex(/^[A-Za-z0-9._~-]+$/u)`（256 = Ee.transportEnvelopeIdMaxChars）。
出处：chunk-YNR7T4V4.js，锚点 `"workspace-bridge-open"`、`fw=e.object({workspaces:yw`、`m1=e.discriminatedUnion("kind"`、`mb=e.enum(["session-not-found"`。

## 17. terminalClientSessionId / bridgeSessionId / recoveryId 语义

- **schema 事实**：三者均为 `de` 型（≤256、regex `^[A-Za-z0-9._~-]+$`）的 **optional** 字段，出现在 bootstrap-request / workspace-bridge-open / rpc-frame / rpc-frame-ack / bridge-degraded / mobile-task-view-update；rpc-frame 组还带 `bridgeGeneration:int≥0?`。`Pie={bridgeSessionId, bridgeGeneration?, recoveryId?}` strict 是三件套组合 schema（chunk 内部，未见消费者）。
- **terminalClientSessionId**：由移动端（terminal client）在 bootstrap-request / workspace-bridge-open 时**自带**的会话标识（optional，服务端不校验来源格式之外的任何东西）。bundle 中无赋值/生成逻辑（index.js 中 0 处）。
- **bridgeSessionId**：workspace-bridge-open 与 rpc-frame 都必填（open 中必填、帧中必填）。生成逻辑**不在本 bundle**（搜索过 `bridgeSessionId:`、`bridgeGeneration++`、`randomUUID`、`createBridge`、`Ko=`、`Pie` 消费者——仅 schema/校验使用）。从结构推断：它是移动端与桌面间一条 bridge 会话的传输层键，桥接生命周期事件（open→ready/error、degraded、reconnect）都携带它；reconnect 流程为 `workspace-reconnect-request{requestId,workspaceKey}` → response success/error。
- **recoveryId**：仅作为 optional 字段随 bridge 消息传播，bundle 内**无生成/消费逻辑**。可观察到的"恢复"机制是：deliveryKind enum `["initial","online","recovery"]`（wire 帧标注本次投递属于恢复通道）、subscribe 参数 `retryInitialization`（historyFirst 场景）、resync `base{logEpoch,seq}`（游标回退重放）、`workspace-reconnect-request/response`、`bridge-degraded` reason（含 `rpc-frame-gap` 时附 seq/expectedSeq/droppedCount）。**recoveryId 的铸造方与恢复握手细节未找到**（搜索关键词：recoveryId、recover-、recovery、captureRecovery、recoveryAttempt——后者只出现在 source-server 远端迁移场景，与此无关）。

## 18. rpc-frame 分片传输层（chunk-YNR7T4V4.js，任务中的 Go 常量确认）

常量 `Go`（锚点 `Go={maxPhysicalFrameBytes`）：
```js
Go={maxPhysicalFrameBytes:Ee.maxFrameBytes,       // 1MB（1024*1024）
maxMessageBytes:16*1024*1024,                     // 16MB
maxFragments:64,
assemblyTimeoutMs:3e4,                            // 30s
transportIdMaxChars:Ee.transportEnvelopeIdMaxChars} // 256
```
（同一 chunk 还有一套更大的 topic 帧组装常量 `Ee`：logicalFrameAssemblyMaxBytes 16MB、**logicalFrameAssemblyMaxFragments 1024**、logicalFrameAssemblyMaxConcurrent 32、logicalFrameAssemblyMaxStagedBytes 32MB、logicalFrameAssemblyTimeoutMs 30s、subscriberBufferMaxOps 500、subscriberBufferMaxBytes 1MB、snapshotTailWindowRows 60、rowsRangeMaxLimit 200、pendingCommandsDisplayMax 32、commandPendingTtlMs 24h、idempotencyTablePerSession 512、conversationQueryTimeoutMs 10s。）

信封（relay `data` 帧 `Tie={type:"data", payload:QN, client_ts?, server_ts?}`，QN=union([By,Zy])）：

**rpc-frame（By）**：
| 字段 | schema |
|---|---|
| zcode_type | literal "rpc-frame" |
| bridgeSessionId | Ko = string 1..256 regex `^[A-Za-z0-9._~-]+$` |
| bridgeGeneration / recoveryId | Ai? / Ko? |
| seq | Ly = int 1..MAX_SAFE（**正整数 ⇒ 从 1 开始**；通道级连续序号，供 gap 检测） |
| messageSeq | Ly = int 1..MAX_SAFE（**逻辑消息号，从 1 开始**） |
| fragmentIndex | int 0..maxFragments-1（**0 起**） |
| fragmentCount | int 1..maxFragments(64)，≤ messageBytes |
| messageBytes | int 1..16MB（逻辑消息总长） |
| checksum | YN（`{algorithm:literal"crc32", value:<8hex>}` 类，锚点 `YN=e.object({algorithm:e.literal`） |
| dataBase64 | string 4..1MB，canonical base64 校验 `XN("isCanonicalBase64")` + CRC |

**rpc-frame-ack（Zy）**：`{zcode_type:"rpc-frame-ack", bridgeSessionId:Ko, bridgeGeneration?:Ai, recoveryId?:Ko, ackMessageSeq:Ly}` strict —— **接收方按 bridgeSessionId 回 ack，ackMessageSeq = 已收到的最大 messageSeq**（schema 层事实；逐帧还是累积 ack 未在 bundle 中实现，见下）。

superRefine：`fragmentIndex < fragmentCount`；`fragmentCount ≤ messageBytes`。

**方向约定（schema 可证的部分）**：By 与 Zy 同处一个 union 且双向共用（relay 只透传 `{type:"data",payload}`），即**发送方发 rpc-frame，接收方回 rpc-frame-ack**；`seq` 用于乱序/丢包检测，越界时发 `bridge-degraded{reason:"rpc-frame-gap", seq, expectedSeq, droppedCount}`。
**重传/组装实现未在本 bundle**：`readAssembly`/`assembleMessage`/重传队列等代码未找到（搜索过 assembly、Assembly、readAssembly、messageSeq、rpc-frame 全部消费点；`Go.*` 仅被 schema `.max()` 引用，`By/Zy/QN/Tie/Pie` 均无 `.parse` 调用点）。移动端需自行实现：30s 组装超时、按 logicalFrameId 聚片、按 messageSeq 丢弃过期消息、对收到的每条（或窗口）回 ack。

## 19. 错误码 / fault 体系全集

index.js 抛出的 `fault.*`（grep `fault\.[a-zA-Z.]*` 全量）：

```
fault.attachment.connectionUntrusted      fault.attachment.previewNotMedia
fault.attachment.previewPathAuthorizationUnavailable
fault.attachment.previewSourceConnectionUntrusted
fault.attachment.previewTooLarge          fault.attachment.readConnectionUntrusted
fault.attachment.readUnsupported          fault.attachment.shareReadConnectionUntrusted
fault.attachment.shareReadNotAuthorized   fault.attachment.shareStatConnectionUntrusted
fault.attachment.shareStatNotAuthorized   fault.attachment.shareStatNotFound
fault.attachment.shareStatTooLarge        fault.attachment.statNotFile
fault.attachment.statUnsupported          fault.bashOutput.connectionUntrusted
fault.command.clientMismatch              fault.command.extensionSourceUntrusted
fault.command.queryConnectionUntrusted    fault.command.queryForeignWorkspace
fault.command.queryUnavailable            fault.connection.clientChanged
fault.connection.closed                   fault.connection.flowControlForbidden
fault.connection.flowControlUntrusted     fault.connection.handshakeRequired
fault.connection.helloRequired            fault.connection.invalidConnectionId
fault.conversation.rowsRangeConnectionUntrusted
fault.sessionLifecycle.unsupported        fault.subscription.initialFrameStagingOverflow
fault.subscription.notOwned               fault.subscription.runtimeRestarted
```
（chunk-V5Y4MGRO.js 另有 `fault.sessionLifecycle.unsupported`；chunk-YNR7T4V4.js 仅出现前缀 `fault.`。）
配套错误码：`mo="ZCODE_AGENT_RUNTIME_UNAVAILABLE"`；`Ec.sessionUnavailable="session-unavailable"`（订阅重试时两者视为可重试）；桥接层错误见 §16 `mb` 枚举；bridge-degraded reason 枚举见 §16。
RPC 层错误对象：`{code:number(int), message:string, data?:unknown}`（jB）。

## 20. 移动端实现要点（从 schema 推出的顺序与陷阱）

**实现顺序**（每步都有 schema 兜底，先窄后宽）：
1. 传输层：relay WebSocket `{type:"data",payload:QN,client_ts,server_ts}`；自铸 `bridgeSessionId`（regex `^[A-Za-z0-9._~-]+$` ≤256）、`recoveryId`；messageSeq/seq 从 1 递增；出帧 >1MB 时按 fragmentIndex 0..n-1 分片（≤64 片，messageBytes 记总长，CRC32 8hex）；收帧按 logicalFrameId 组装、30s 超时；收到的 messageSeq 回 `rpc-frame-ack{ackMessageSeq}`；检测 seq 跳变回 `bridge-degraded{reason:"rpc-frame-gap",seq,expectedSeq,droppedCount}`。
2. 控制通道（b1 union）：`bootstrap-request{terminalClientSessionId?,requestId}` → `bootstrap-response{result:h1}`；`workspace-list-request` → `workspace-list-response{result:fw}`；开工作区 `workspace-bridge-open{bridgeSessionId,workspaceKey,taskId?/project?...}` → ready(m1)/error(mb)；断线走 `workspace-reconnect-request`。
3. V4 hello：作为 `clientKind:"mobileRemote"` 发 `clientHello{protocolVersion:3,clientId,appVersion,capabilities:{workflowRunDeltas:true,historyFirst:true}}`——先发 hello（否则一切 RPC 报 `fault.connection.helloRequired`），clientId 一经确定不可更换。
4. 订阅：`v4/conversation/subscribe{topic:"conversation/<sessionId>", workspace:{workspaceKey,workspacePath,...}, base?:{logEpoch,seq}, visibility?}` → ack `{subscriptionId,mode:"snapshot"|"resume",logEpoch}`；随后在 `v4/conversation/frame` 通知上收 complete/fragment（wireVersion=3）→ 组装出 xM 帧 `{fromSeq,toSeq,payload:{snapshot|deltas}}`。
5. 渲染 snapshot（pte）：先落 rows.window + totalCount/firstRowId，再按 revision/control/config/usage/queue/pendingInteractions 刷新 UI。
6. 增量：按 op 应用 uJ；`row.delta` 只做字符串 append（path 限 4 个字段）；`state.updated` patch 字段名与 snapshot 一一对应，缺省即"不变"。
7. 命令：`v4/command` envelope 带 `commandId`（幂等）、`baseRevision`（乐观锁）+ `inputOrigin:"mobile"`；对改状态命令实现 stale 重试（≤4 次，用 revisionAtDecision 回填）。
8. 附件：begin(staging→逐 chunk 384KB→commit 取 ref)；发 sendText 时 attachments:[{ref,fileName,mime,bytes}]。
9. 历史回看：`v4/conversation/rowsRange{beforeRowId,limit≤200}`。

**陷阱清单**：
- **两个版本号**：hello/wire=3，snapshot/sessions-index/workspace-config payload 内 protocolVersion=1，别混用。
- **两套分片**：rpc-frame 64 片/1MB 物理帧（bridge 传输层） vs topic 帧 fragment 1024 片/16MB（V4 帧）；常量分别来自 Go 与 Ee。
- **ack 不是流控**：`v4/connection/flow{state:saturated|drained|closed}` 是独立机制，且服务端只接受 trusted-host-relay 连接发起。
- **kind 前向兼容**：行 union 有 `unreadable` 兜底 transform —— 解析失败按 `{kind:"unreadable",sourceKind:<原值>}` 展示，绝不能因未知 kind 丢弃整帧。
- **完成态词汇**：turnHeader 用 `completedSuccess/completedInterrupted/failed`，assistantText 用 `complete`（不是 completed）；**未发现 `aborted`/`cancelled` 作为 turn 完成态**（cancelled 只出现在 toolCall/subagent status 与 backgroundWorks）。
- **commandId 幂等 + duplicate/noop 状态**：ack 可能是 duplicate（重发同 commandId）或 noop，都要当成功处理。
- **stale 是乐观锁不是错误**：ack.status=stale 必带 revisionAtDecision，用它回填 baseRevision 重试。
- **switchModelConfig 三字段全部必填**（provider/model/thought 都是 string 无 optional），thought 取 config.thoughtLevels 中的值。
- **resolveInteraction.answer** 四字段互斥可选（optionId/freeText/action:accept|decline|cancel/content），permission 类交互优先 optionId（含 fullAccessOption.optionId）。
- **附件 zero-byte 校验**：totalBytes===0 ⇔ totalChunks===0；nextChunkIndex 语义 = 服务端已收到的下一个片号（begin 返回非 0 表示断点续传）。
- **rowsRange/limit 上限 200**、heldQueueDisposition 二选一（clearQueueAndSend/keepQueueAndSend）+ expectedHeldQueueItemIds 配合做队列并发安全。
- **sessionId 可为 null**（命令 envelope sessionId:string|null）——createSession 前没有会话 id。

## 附：未找到项汇总（明确声明）

| 项 | 状态 | 搜索过的关键词 |
|---|---|---|
| bridgeSessionId 服务端生成逻辑 | 未找到（仅 schema；生成方为移动端或 desktop 侧 bundle 外代码） | `bridgeSessionId:`、`randomUUID`、`bridgeGeneration++`、`Pie` 消费点 |
| recoveryId 生成/恢复握手实现 | 未找到（仅 optional 字段 + deliveryKind"recovery"+resync base+reconnect 消息） | `recoveryId`、`recover-`、`recovery`、`captureRecovery`、`recoveryAttempt` |
| rpc-frame 组装/重传实现（readAssembly 等） | 未找到（仅 schema+常量；`Go.*` 只被 `.max()` 引用） | `readAssembly`、`assembly`、`AssemblyTimeout`、`messageSeq`、`QN`/`Tie` 消费点 |
| index.js 内 `Bo=` 直接赋值 | 无（Bo 是 import 改名；真身 chunk 内 `var P8=3`） | `Bo=`、import/export 映射 |
