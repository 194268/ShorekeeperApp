# 15 · 功能欠缺对照核查与阻塞项（复测 0–8 收口）

> 对照基线：dsh-go 功能面（docs/phase0/10）、ZCode-Android/Zemote（docs/phase0/11 +
> 12-23 桌面 bundle 再取证）、agy-remote / agy-pilot / premote（docs/phase0/14）。
> 本轮新取证来源：桌面 4.2.1 bundle（host/index.js + chunk-YNR7T4V4.js，方法名表
> @747397、service Facade @2227100、OffPeakTaskService @1950244、命令 union `zc`
> @124827）。

## 1. ZCode 平台（对照 Zemote + 桌面端）

| 能力 | 状态 | 依据/入口 |
|---|---|---|
| 配对（V1/V2 URL）+ z.ai JWT 注入 | ✅ 已有 | relay_v2 + oauth |
| 多设备管理（切换/忘记/加密落库） | ✅ 已有 | 设备 namespace `zcode/<id>` |
| 会话列表（任务列表主来源 + sessions-index 活性） | ✅ 已有 | zcode-task.listTasks + subscribeSessionsIndexV4 |
| V4 流式对话（行模型/工具卡/子智能体/队列/审批/提问） | ✅ 已有 | conversation_v4 |
| **新建对话**（createSession 回接 sessionId → 自动订阅切入） | ✅ 本轮 | §9.4 result union；`createSessionWithText` |
| **切换协作模式** build/edit/plan/yolo/guarded | ✅ 本轮 | `switchCollaborationMode`（bundle 双份确认） |
| **选择模型**（目录化） | ✅ 本轮 | `model-selection.getView`（hidden 过滤）；不可用退回手输 |
| **显示额度** | ✅ 本轮 | `usage-stats.getEntitlementSnapshot` → remaining{count,percentage,nextResetTime} |
| **使用统计**（tokens/会话/轮次/TTFT/缓存命中/模型分布） | ✅ 本轮 | `usage-stats.getSnapshot{range:7d\|30d\|all}` |
| **定时任务** 列表/创建/暂停/删除 | ✅ 本轮（带兜底） | automation RPC 面（`automationList`/`automation/list` 双命名尝试）；失败 → UI 明示阻塞文案 |
| **闲时任务** 列表/创建 | ✅ 本轮（带兜底） | off-peak-task 通道 `list`/`createTask`（OffPeakTaskService Facade 签名） |
| **添加上下文**（引用消息 conversationQuotes） | ✅ 本轮 | §9.3 xk schema（单条 ≤8000 字） |
| 压缩上下文 / 跟随模式 / 重命名 / 删除会话 | ✅ 本轮 | compact / setFollowupMode / renameSession / deleteSession |
| 附件上传（图片/文件） | ⛔ 阻塞 | 需 v4/attachment 三段式（begin→chunk→commit）；通道方法名（推断 attachmentBeginV4 等）未活体验证——配对始终被其他终端占用（KICKED）。补齐需：手机选文件 + 384KB 分块 + sha256，待一次活体配对后按 bundle 锚点 `_ue`/`Cue` schema 实测 |
| 定时任务运行历史 | ⛔ 阻塞 | 桌面 Facade 有 `listAutomationRuns`，但 `automation/*` 移动 RPC 方法表无 runs 方法（bundle 取证）；等桌面端暴露 |
| 上下文共享导入（context_refs） | ⛔ 阻塞 | `context_refs[]` 仅支持 `{kind:"shared_context_import", context_id}` 且 ≤1 条；共享上下文的列表方法未在移动桥暴露，无法从手机创建 context_id |

## 2. DSH 平台（对照 dsh-go）

| 能力 | 状态 |
|---|---|
| 会话列表（只显未归档）/模型选择（对齐 web）/定时任务触发卡/收起框 | ✅ 前轮（doc 10 收口） |
| 滚动反馈（彗星+边辉+触觉）/滑动返回 | ✅ 本轮（TechScrollFeedback v2 + SwipeBack 速度追踪） |
| 全局搜索/审批通知栏快捷操作 | ✅ 前轮（P2） |
| 文件上传/工作区文件浏览 | ⛔ 阻塞：dsh-go 引擎无移动端文件面（doc 10 §端点目录只有会话/消息域）；需引擎侧新增 |

## 3. AG 平台（对照 agy-remote / agy-pilot / premote）

| 能力 | 状态 |
|---|---|
| 连接器客户端（WebSocket+token：auth/list/open/prompt/turn/approval） | ✅ 前轮（AgyConnectorClient + 连接器卡） |
| 快捷操作台（探测/直达页面/URL 管理） | ✅ 前轮 |
| 滚动反馈 | ✅ 本轮（补 TechScrollFeedback） |
| 纯 App 内操作 PC 侧进程 | ⛔ 硬边界：所有社区方案（agy-remote PWA/premote KVM/agy-pilot 守护）都需要 PC 侧伴生组件；Google OAuth 嵌入式 WebView 被协议层封死 + 远端信令不可达。App 内无法单方面解除 |

## 4. VCP 平台

| 能力 | 状态 |
|---|---|
| 会话/工具卡/表情包/HTML/动态背景/油表/删除/编辑/重发 | ✅ 前轮 |
| 背景动画时钟 + 键盘不带动背景 | ✅ 本轮（VcpAmbient/WaveDivider t 冻结修复 + resizeToAvoidBottomInset:false） |
| 定时任务 | ⛔ 阻塞：VCP legacy 桥（ShorekeeperWeb）无调度域；这是上游 VCPChat 本体的能力边界，不是 App 缺口 |

## 5. 本轮新增的全局视觉项

- 主页小人统一尺寸旋钮 `homeMascotSize=148`；Shell 内统一三档（顶栏 34 / 登录 118 / 中央 136）。
- 主页星球立体感（投影/四段径向/高光/晨昏线/边缘光）。
- 主页 VCP 萦绕粒子冻结根因修复 + 提亮。
- 平台背景细节层：DSH 字符数据流 / ZCode 墨轨+字符流 / AG 星云星点流星。
- 滑动反馈 v3（彗星指示器 + 轮播风纹 + SwipeBack 速度追踪 + 换页触觉）。

## 5b. 第四轮真机复测（6 条，本轮收口）

1. **吉祥物统一尺寸管线**（MascotMedia 重写）：根因=素材画幅不一致
   （DSH 竖幅 222×272 / ZCode·AG·dsh_06 16:9）+ 轮播帧 `contain`、回应帧
   `cover` 两套 fit。现统一「contain + 逐素材 zoom」（zoom 按人物包围盒实测
   标定：AG 1.95 / ZCode 1.92 / dsh_06 2.15，人物中心均 ≈(0.5,0.5)），
   人物高度全部 ≈ DSH 基准 0.95×框高；登录/中央档补 `circle:false`
   （原 oval 裁切会剪头发）。
2. **会话页吉祥物行为**：同管线修复「默认小/点击变大/再点变小/变大只轮播
   一张」（全是 contain↔cover 错配的表现）——现在默认即大、点击只切动作帧
   （回应帧↔轮换下一帧交替），尺寸不变。
3. **背景细节加强**：AG 星云 3→5 团 + 星云丝带（流光）×2 + 星点 34→64 +
   流星 2 颗错拍，shell intensity 0.62→0.9（细节层一直挂载着，是强度不够）；
   DSH 数据流 6→8 主列 + 6 远景细列（0.5→0.62）；ZCode 墨轨 4→6 + 字符流
   10→16 + 打字机滚轴（0.42→0.58）。
4. **ZCode 会话切换改 DSH 式侧边栏**：删顶部墨轨（_SessionRail/_RailChip），
   新 `_ZcodeSidebar`（≡ 开启；搜索/新建/会话行(运行中/待批点、活跃高亮、
   相对时间)/重命名(新增 adapter.renameSession)/删除 + 底部工具行收拢诊断/
   任务/额度/子智能体/设备/刷新）；drawer 边缘手势禁用（避让左缘滑动返回，
   同 DSH）。
5. **全局滑动反馈 `TouchGlowScope`**：挂 MaterialApp.builder（覆盖所有推入
   路由）——原生指针级 Listener（不进手势竞技场，轮播/滚动/Drawer 均不拦截）：
   跟手光轨（速度→亮度半径）+ 四缘接近辉光 + 每 56px 一次 selectionClick
   （80ms 门限）+ 松手惯性漂移 0.45s 淡出。排查结论：SwipeBackScope 一直
   挂在 pushPage 路由上（工作正常）；旧滑动特效只覆盖特定 Scrollable
   （SwipeStreakScope 仅首页轮播、TechScrollFeedback 仅撞边），所以「滑动无感」。
6. **DSH 输入框重排**：调模型/上传/插话三钮竖排左列（36×84，28 高/枚），
   输入框 minHeight 84 与列对齐、发送钮 44 垂直居中——消除「输入框单独
   高出去一截」。

## 5c. 第五轮真机复测（4 条，本轮收口）

1. **「通道不可用」根因修复（bundle 4.2.1 host index.js 实证）**：
   三个功能全因**方法/通道接错层**——桌面桥终端面是「工作区宿主大对象」
   （与 helloConversationV4 同一服务，ChannelServer 按通道名注册，
   web-remote-replayable 白名单 D7e 含 zcode-task/zcode-agent/usage-stats/
   model-selection/off-peak-task 全部）：
   - **定时任务**：真身是 zcode-agent 通道 `listAutomations /
     createAutomation / updateAutomation / deleteAutomation /
     setAutomationEnabled / restartAutomation / runAutomationNow /
     listAutomationRuns / deleteAutomationRun`。旧实现发 zcode-task 通道
     automationList/automation/list/list——三个名字都不在 zcodeTaskService
     方法表（只有 listTasks/getTaskMeta/goalSession 系列）→ method-not-found
     →「通道不可用」。注意终端面 createAutomation 的调度字段是
     cronExpr/relativeDelayMinutes/scheduleRule，**没有** intervalUnit/interval
     （那是网关→运行时内部面字段）；列表项 = toProtocolAutomation（含
     enabled/lifecycleStatus/nextRunAt/runCount…）。运行历史 listAutomationRuns
     其实已在终端面暴露——doc 15 前文「阻塞」记录看错层，已解除。
   - **使用统计**：真身是 zcode-agent `getAppUsageStats {range,timeZone}`
     → 运行时 `v4/usage/stats`，返回 `{range,generatedAt,timeZone,
     source:'agent-db',summary,heatmap,dailyModelUsage,models,tools}`
     （zod eB 逐字；range 枚举 Qy=["all","7d","30d"]；summary 含
     totalTokens/cacheHitRate/avgTimeToFirstTokenMs/activeDays/favoriteModel…）。
     旧实现发 usage-stats 通道 getSnapshot——那是桌面 UI 的 BigModel 外部
     API 统计（无桌面 bigmodel key 时抛 no_bigmodel_api_key），不是移动面。
     UI 解析字段本就与 eB 对齐，只是接错了通道。错误透传：新增
     `_serviceCallE` 返回 (结果, 错误文案)，桌面语义化错误
     （no_active_workspace 等）直接显示，不再笼统「未响应」。
   - **闲时任务**：`off-peak-task` 通道**不在工作区宿主服务集合**（remote
     workspace RPC v1 契约 I$ 无 offPeakTaskService）→ 终端调用必然
     "Service not registered"。终端面闲时的全部暴露 =
     zcode-agent 的 `onDynamicOffPeakLifecycle`（事件，载荷按
     toProtocolOffPeakTaskSnapshot 防御解析）+ `controlOffPeakExecutionV4`
     （运行中执行 cancel/replace_ticket，需 sessionId+executionId）。
     列表拉取与创建在桌面属窗口侧服务，4.2.1 移动桥不可达 →
     现改为生命周期事件积累视图 + 空态明示「桌面未暴露列表/创建，请桌面端
     操作或让 agent 用闲时工具建」。
2. **左滑返回手势移除**：pushPage 不再包 SwipeBackScope（类已删）；
   返回走系统返回键/导航与页内按钮。轮播/侧边栏横向滑动不再有边缘手势
   争抢。DSH/ZCode 侧边栏 drawer 的边缘拖拽维持禁用（≈ 按钮 + 会话行点按
   不变）。
3. **滑动特效不显示根因（TouchGlowScope 两处生命周期 bug）**：
   ① `_tick` 的停止条件是「没有可见点」——按下后手指稍停，首个 vsync
   就把 ticker 停了；之后 `_onMove` 只加数据不重启 ticker → 没有帧驱动，
   光轨永远画不出来（真机「按下→稍停→移动」的正常节奏 100% 命中）。
   ② 点先于 trail 本体过期时 ticker 停表，released 残骸永留表内，攒满
   3 个（_maxTrails）后新指针全被拒 → 特效彻底静音。修复：移动时拉起
   ticker；停止条件改为「表空才停」；onDown 先清残留；空 trail 立即回收。
4. **回复完成提醒（新功能）**：触发源——DSH follow 投影 assistant/message
   （TextDelta）+ 同会话 3.5s 空闲判完成；ZCode V4 turnHeader/assistantText
   终态（SessionStateEvent completed/cancelled/error，1.5s 去抖）；
   VCP 原生守听 chat-end（GuardController + VcpShell 双源，2.5s 去重）。
   防误报闸门：10 分钟内有活动迹象才提醒（滤掉订阅回放的历史终态）。
   前台 = 顶部横幅（AppRoot Stack 浮层，4.2s 自动收起）+ 震动 + 提示音；
   后台 = 系统通知（DSH/ZCode 走新原生通道 `shorekeeper/reply_notify`
   = ReplyNotify.kt「Agent 回复完成」，VCP 复用 GuardService 既有
   「回复提醒」通道，isForeground 抑制，天然不双份）。AG 在网页面内完成，
   App 无回复流 → 不接入（如实边界）。总开关在设置页
   （prefs `notify.replyCompleted.enabled`，默认开）。测试
   app/test/completion_notify_test.dart：回放防误报/去抖/去重/开关/
   前后台分流/VCP 不进 Dart 系统通知。

## 6. 需要用户补的事

1. **关闭其他远控终端后复测 ZCode 配对**——本轮所有 `automation/*`、`off-peak-task`、
   `usage-stats`、`model-selection`、attachment 的活体验证都卡在 KICKED（配对被占用）。
   方法名来自桌面 bundle 静态取证，UI 已带「精确阻塞文案 + 兜底」。
2. **VCP 桥重启**（前轮遗留）以加载 `/api/delete`。
3. AG 平台若要真机内操作，需要先在 PC 侧跑 agy-remote 同款伴生服务（协议契约 doc 14 §6）。
