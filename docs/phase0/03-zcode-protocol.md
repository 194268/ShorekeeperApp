# Phase 0 · 交付物 3 — ZCode-Android（Zemote）功能清单与协议要点

> 对象：`Damianjiang/ZCode-Android` v1.9.3（MIT，非官方）——对官方 Web 远控页 `/remote/v4` 的独立完整逆向实现
> 交叉验证源：① zai-org/ZCode 官方 docs/web-remote-control/（18 个 md）② 本地 `D:\VCP\ZCode` 桌面版 app.asar 解剖（389MB，v2025-12 构建）

## 1. Zemote 功能清单（本项目 ZCode 适配器的验收清单）

- 设备配对：扫码（ZXing）或粘贴 URL；**多设备保存与一键切换**
- 工作区浏览 + 每工作区会话列表（订阅+bootstrap 合并），运行中/历史实时更新
- 流式对话：思考（reasoning）/回复/工具调用实时渲染；Markdown + 内联图片
- 工具调用"执行活动卡片"：聚合摘要 + 可展开原始输出；子智能体只读子会话
- 附件：图片/文件**分片上传**（384KB/片 + sha256，秒传去重）
- 消息队列：AI 响应期间排队，立即发送/编辑/删除/拖拽排序
- 模型/思考等级切换、上下文用量显示
- 自动跟随/手动滚动 + 回到底部
- 权限审批（permission_request / elicitation_request）手机端批准；任务面板一键终止后台任务
- 深色模式 + Android 12+ 动态取色；前台保活；协议调试日志查看器；中英双语

## 2. 协议栈四层（全部逆向自官方页，带本地 asar 交叉印证）

### Layer 1 — Relay JSON 文本帧
```
{type, payload:{...}, client_ts}
```
- 手机→relay：`auth_init{role:"terminal", device_sid, meta:{platform:"android",version,name}, client_ts}`
  → 收 challenge(nonce) → `auth_response{device_sid, proof, client_ts}`
  → `auth_ack` / `pair_status_ack{pair_status: matched|waiting}`
- 心跳：PAIRED 每 10s `pair_status_query`（WAITING 时 20s）；ack 超时 30s
- 重连：指数退避 1s×2ⁿ 上限 15s；`error{code:"KICKED"}` = 会话冲突终态
- payload.zcode_type 消息（本地 asar 全集）：`bootstrap-request/-response` `workspace-list-request/-response/-updated` `workspace-bridge-open/-ready/-error` `workspace-create-request/-response` `workspace-reconnect-request/-response` `platform-request/-response` `mobile-view-state-update` `mobile-task-view-request` `mobile-log-pull-request` `rpc-frame` `rpc-frame-ack` `task-archive-response` `task-pin-response` `bridge-degraded` `app-error`
- 本地 asar 证实当前桌面版有完整 V2 云 relay 栈：`register{device_mid}` → `token{role:"device"|"terminal"}` → HTTP `Bearer JWT` + `{device_sid, event}` 上报（`/api/v1/event/report`）

### Layer 2 — rpc-frame 大消息分片
- 字段：`seq, messageSeq, fragmentIndex, fragmentCount, messageBytes, checksum:{algorithm:"crc32",value}, dataBase64` + bridge 会话三元组
- 常量：**512KB/片，16MB 上限，64 片**；收齐后整消息 CRC32 校验，**必须回 `rpc-frame-ack{ackMessageSeq}`** 否则服务端重传

### Layer 3 — IPC/Channel 二进制编解码
- 7-bit varint(LE) + 类型标签：Undefined=0 / String=1 / Buffer=2 / VSBuffer=3 / Array=4 / Object=5(JSON串) / Int=6
- 帧结构：请求 `[100(promise id), channel, method] + args`、`101 cancel`、`102 event-listen`、`103 dispose`；响应 `[200 initialize]`、`[201 success]`、`[202 error]`、`[203 errorObj]`、`[204 event-fire]`
- 通道枚举：`file system terminal git git-checkpoint setting credential zcode-agent zcode-session zcode-task`

### Layer 4 — Conversation V4（zcode-task / zcode-agent 通道 RPC + 事件）
- 握手：`helloConversationV4` → `initializeConversationV4` clientHello `{protocolVersion:3, clientId, clientKind:"web", appVersion:"unknown", capabilities:{workspaceHookReviewUi:true}}`（**appVersion 语义必须伪装成官方档**，否则能力协商失败）
- 订阅：`subscribeConversationV4(scope+{sessionId})` → ack `{subscriptionId, logEpoch}`；事件帧 `{kind:"complete"|"fragment", topic:"conversation/…", frame|fragment*}`；内层 `{fromSeq, toSeq, payload:{kind:"snapshot"|"deltas"}}`；**seq 断层 → resyncConversationV4(forceSnapshot)；20s 静默看门狗 resync**
- snapshot：`{logEpoch, revision, config, usage, control, queue, pendingInteractions, backgroundWorks, rows:{window, totalCount, firstRowId}}`
- deltas op：`row.appended / row.upserted / row.removed / row.delta(rowId,path,append)`（60ms 批刷）`/ state.updated(patch)`
- 行 kind：`turnHeader userInput assistantText reasoning toolCall subagent image`；行字段含 `rowId text toolName status state output summaryText attachments childSessionId visibility`；完成态 `complete/completedSuccess/completedInterrupted/error/cancelled/aborted`
- 命令（envelope `{commandId:uuid, clientId, baseRevision?(CAS), type, payload, issuedAt}`，服务端 `status:"stale"` 按 revisionAtDecision 重试一次）：
  - `createSession{workspaceId, firstInput}` ｜ `sendText{text, requestedDelivery:"startNow", attachments}`（`heldQueueDisposition` 处理队列占用）｜ `stop{}`
  - **`resolveInteraction{interactionId, answer:{optionId|freeText|action}}`** ← 统一审批卡片的核心命令
  - 队列：`sendQueuedNow / editQueueItem / deleteQueueItem / reorderQueueItem / setAutoDrain`（全 CAS）
  - 模型：`switchModelConfig{provider, model, thought}`（档位不兼容时按另一家族重试 max/high/nothink↔enabled/off）
  - 其他：`applyFileRewind forkAssistant editUserQuery retryTurn setAssistantFeedback switchCollaborationMode setFollowupMode pauseGoal resumeGoal`；后台任务 `cancel{workId}`
- 会话索引：`subscribeSessionsIndexV4` → snapshot `{sessions:[{sessionId,title,phase,lastAssistantPreview,lastActivityAt,hasBackgroundWork}]}` + delta `session.upserted/removed`
- 附件：`attachmentBeginV4`(sha256 命中→committed 秒传) → `attachmentChunkV4`(384KB) → `attachmentCommitV4`；读取 `attachmentReadV4` 分页拉取

## 3. 连接与凭据

### URL 两代形态（重要——解析器必须双兼容）
| 代 | QR/URL 格式 | 传输 | 凭据 |
|---|---|---|---|
| **V1（Zemote 现实现）** | `https://host:port/?sid=xxx&hash=yyy&t=<10位秒或13位毫秒>`（可选 mid/name/app_version） | `wss://host[:port]/ws?mid=…`（直连桌面或自建 relay） | sid+hash，HMAC-SHA256 挑战应答：`proof=base64url(HMAC(key=passHash, msg="$nonce|terminal|$deviceSid"))` |
| **V2（官方 docs + 本地桌面版）** | `/remote/v4?app_version=<ver>&sid=<sid>&mid=<mid>&name=<hostname>`（**无 hash/t/JWT**） | `wss://zcode.z.ai/api/v1/remote/ws2?token=…&mid=…`（云 relay 纯透传） | sid 服务端生成（`POST /api/v1/remote/device`，body `{device_mid}`）；WS token 一次性 60s（`POST /api/v1/remote/token`，role: device\|terminal，22字符 Base64URL）；`auth_init{device_sid}` → `auth_ack{pair_status}`；心跳 5s±1s，ACK 15s；桌面 pair_status_query 每 4-6s |
- 设备管理 HTTP：`GET /api/v1/remote/device`（列表）/ `POST /api/v1/remote/device/delete`；错误码 3001 参数/1006 无权限/3005 状态
- **Zemote 校验规则**：scheme 必须 https/wss、sid+hash 必填、t 必须可解析为 Long，否则拒绝
- **本地验证计划（Phase 2）**：在 `D:\VCP\ZCode` 桌面版实开 Remote Control，扫码捕获真实 URL 形态，确认当前版本签发的是 V1 hash 型还是 V2 型，再定 `ZcodeAdapter` 主路径

### 凭据存储（Zemote 模式 → 本项目照做）
- DataStore 存设备元数据列表 `{id:uuid, label, url, addedAt, lastUsedAt}`；**url 整串经 CredentialCipher 加密落盘**
- CredentialCipher：Android Keystore AES/GCM/NoPadding 256 位，别名固定；密文格式 `"enc:"+base64url(IV(12B)+ciphertext)`；Keystore 不可用时**降级=拒绝存储**（本项目比 Zemote 更严：Zemote 降级为明文，我们改为明确报错）

## 4. 技术栈对照（Zemote → Flutter 映射）

| Zemote | 本项目 Flutter 等价 |
|---|---|
| OkHttp WebSocket | `web_socket_channel` + 自写退避 |
| Gson Map 协议 | `dart:convert` + 自定义 envelope 模型 |
| ZXing 扫码 | `mobile_scanner` |
| DataStore Preferences | `shared_preferences`（元数据）+ `flutter_secure_storage`（凭据密文） |
| Compose Material3 | 海浪主题（交付物 6） |

## 5. 逆向文档缺口（Phase 2 需现场验证）

1. V1 hash 生成算法官方无文档（passHash 从桌面端配对页获得，Zemote 直接使用 URL 里的 hash 值作为 HMAC key）
2. 生产环境手机无 sid 时的设备直连流程（`GET /api/v1/remote/device` 列设备）
3. 本地桌面版当前实际签发的 QR 形态（决定适配器主路径 V1/V2）
4. rpc-frame 的 bridge 恢复语义（`recoveryId` 的服务端保留时长）
