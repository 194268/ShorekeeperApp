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
| 附件上传（图片/文件） | ✅ 第九轮（§5g-2） | 终端面真身 = zcode-agent.attachmentBeginV4/ChunkV4/CommitV4（bundle 4.2.1 实证）：begin→384KB 分片→commit→ref，sendText/createSession.attachments=[{ref,fileName,mime,bytes}]；UI 全链路（选文件→chip→上传→发送）。活体收发留待配对空闲复测 |
| 定时任务运行历史 | ⛔ 阻塞 | 桌面 Facade 有 `listAutomationRuns`，但 `automation/*` 移动 RPC 方法表无 runs 方法（bundle 取证）；等桌面端暴露 |
| 上下文共享导入（context_refs） | ⛔ 阻塞 | `context_refs[]` 仅支持 `{kind:"shared_context_import", context_id}` 且 ≤1 条；共享上下文的列表方法未在移动桥暴露，无法从手机创建 context_id |

## 2. DSH 平台（对照 dsh-go）

| 能力 | 状态 |
|---|---|
| 会话列表（只显未归档）/模型选择（对齐 web）/定时任务触发卡/收起框 | ✅ 前轮（doc 10 收口） |
| 滚动反馈（彗星+边辉+触觉）/滑动返回 | ✅ 本轮（TechScrollFeedback v2 + SwipeBack 速度追踪） |
| 全局搜索/审批通知栏快捷操作 | ✅ 前轮（P2） |
| 文件上传/工作区文件浏览 | ✅ 第八轮解除阻塞：文件面一直在（doc 13 已勘误）——`fileUploads/upload` 的 `agentId` 是网关强校验的 lookup 参数（schema 不列），旧实现没带 → `missing "agentId"`；现双路由（binary 首选 + 内联回退），receiptId 绑定活跃会话 |

## 3. AG 平台（对照 agy-remote / agy-pilot / premote）

| 能力 | 状态 |
|---|---|
| 连接器客户端（WebSocket+token：auth/list/open/prompt/turn/approval） | ✅ 前轮（AgyConnectorClient + 连接器卡） |
| 快捷操作台（探测/直达页面/URL 管理） | ✅ 前轮 |
| 滚动反馈 | ✅ 本轮（补 TechScrollFeedback） |
| 纯 App 内操作 PC 侧进程 | ✅ 伴生件随仓库提供（第九轮） | PC 侧硬边界本身不可绕（agy 二进制只在 PC）——但守岸人官方连接器已落地 `tooling/agy_connector.js`（零依赖单文件，doc 16 §6 路线 A 一步启动）；AG Shell 内含使用说明卡 + 发言行（语音输入） |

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

## 5d. 第六轮真机复测（8 条，本轮收口）

1. **主页轮播边缘横向辉光**：`SwipeStreakScope` 的侧缘辉光矩形被裁在轮播
   容器高度内（首页轮播只占中部 Expanded flex:11），上下缘生硬截断、
   不覆盖竖屏全高 → 真机上一条「异物辉光」。全局四缘接近辉光本就由挂
   MaterialApp.builder 的 TouchGlowScope 负责（全屏高度、指尖驱动），
   局部那份纯属重复 → 删除（速度线保留），视觉归一。
2. **ZCode 切出再回来连不上**：三层修复——① relay 新增 `resumeIfNeeded()`
   （回前台：半死链路入站停摆 >20s → 立即重建；kicked → 清踢出节流重连；
   terminal failed → 同样重连；用户主动断开不动作）；② KICKED 重试阶梯
   重写（旧实现 60s 内只重试一次、被再次踢出后**永不重试**，其他终端退出
   后本端永远卡死；现在首踢 2-5s 重试、连踢转 30s 周期直到配对空闲自愈）；
   ③ AppRoot 挂 WidgetsBindingObserver，resumed → `ZcodeAdapter.resumeLink()`。
3. **ZCode 读不到会话**：四处根因/加固（bundle host index.js 静态取证 +
   一次真桌面活体探针，探针被 KICKED 记录跳过）：
   - **v4Scope 丢 `remoteSessionId`**（复测 #10 原始结论在通道层重写时丢失）
     ——桌面 `getExistingClient(w)` 按 identity+remoteSessionId 定位存活
     运行时，远程工作区缺它 → existing-only 订阅必抛、start-if-needed 也
     找不到目标；现 scope 三件套贯穿；
   - **sessions-index 固定 `runtimePolicy:'existing-only'`**：工作区无存活
     运行时直接抛（`getReadOnlyClient` bundle 实证）；改首试不带（桌面默认
     start-if-needed），失败再退 existing-only；
   - **AdapterStatus.copyWith 真 bug**：`clearDetail:true` 与 `detail:` 同传
     时 detail 被清成 null —— 「配对被占用 / 桌面未响应引导 / 开桥失败」
     等全部精确文案在真机上从未显示过（用户只看到「读不到会话」不知道卡在
     哪一步）；修复为 detail 胜出；
   - 任务列表空/活性订阅失败 → 6s 后各补一次重试（运行时可能刚拉起），
     listTasks 失败时 step detail 带上真实桌面错误。
4. **ZCode 切会话/思考强度/输入框右钮**：多为 3 的下游——订阅失败点会话
   没反应=AgentErrorEvent 静默（现只对当前会话 toast）；思考强度切不动=
   旧 fallback 档位表 ['off','low','high'] 不在桌面声明列表（§20：thought
   非法直接拒）→ 现按 config.thoughtLevels 本地夹正再发；输入框右钮=旧
   queueMessage/interrupt 无 try/catch，桥未就绪时静默吞错（「按了没反应」）
   → 现失败必 toast + 还原输入；空对话视图的排队按钮无语义 → 移除（不再
   摆死按钮）。
5. **ZCode 闲时任务**：生命周期事件解析兜底扩展（id 兜底 executionId——
   运行中执行事件可能只有它，旧解析直接丢弃 → 永远积累不出视图）；
   新增 `controlOffPeakExecution`（终端面 `controlOffPeakExecutionV4`，
   bundle 实证 `P1.parse(w.control)` → 运行时 v4/conversation/offPeakControl），
   运行中行加「取消本次执行」；空态文案改写为明确的能力边界说明。
6. **DSH 模型/思考强度/权限预设**（本机引擎 4.2.x **活体实证**，探针
   modelCatalog/selectModel/commandsExecute/permissions 投影全通）：
   - `modelSelection` 投影真实形状 = `{lastUsed, next:{provider,model,
     reasoningEffort}}` —— 选择态在 **next** 子对象，旧 UI 读顶层键永远
     null（选中态不回显、思考档 chips 被 null 门禁隐藏）；
   - 思考档位真实表来自 catalog 模型 `reasoning.efforts[].id`（活体：
     glm-5.3 = low/high/max **没有 off**；glm-5.4 reasoning=null）——旧
     硬编码 off/low/medium/high 会发出引擎不认的档位；现在档位 chips 与
     默认档全部按目标模型目录生成（切模型时 effort 只在目标模型支持时携带）；
   - **`commands/execute` 网关校验 `agentId` 必填**（活体：缺失报
     `gateway/arguments-invalid: missing "agentId"`）—— 旧实现不带 →
     `/permission` 全部被拒（「权限预设不起作用」的直接根因）；带 agentId
     活体执行成功且投影 `permissions.currentValue` 立即翻转（read-only ✓）。
     UI 现按 `permissions.currentValue` 回显当前预设（✓ 高亮）。
7. **VCP 图片显示为原文**：活体（桥 /img 代理 curl 实测 200 image/webp）
   证明代理与渲染链路本身是通的；根因 = 模型直接输出的 markdown 图片 URL
   带**裸空格**（`0106_期待 1.webp`）—— CommonMark 行内目的地不允许裸
   空格 → 整条 `![…](…)` 退化为纯文本。预处理新增目的地编码 pass（含空白
   时 Uri.encodeFull：空格→%20、中文→百分号编码，保留已有 %XX）。
8. **提醒功能优化**：①准确性——DSH 改接引擎 `turn/end` 确定性终态
   （reason.kind: completed/aborted/error → 统一事件），空闲判据降级为
   「从未见过 turn/end」会话的兜底，且工具/思考活动同样重置计时（旧实现
   回合中工具 >3.5s / 长思考必误报）；②横幅摘要改取整段回复头部（旧实现
   只显示最后一个流分片的断句）+ 标题回填缓存；③横幅点按直达对应平台
   会话（DSH/ZCode 带 initialSession 深链，VCP 跳平台页）；后台系统通知
   点击拉起 App 已有（ReplyNotify contentIntent + autoCancel）；④设置
   开关、VCP/DSH/ZCode 去重边界复核无变化。

## 6. 需要用户补的事

1. **关闭其他远控终端后复测 ZCode 配对**——本轮所有 `automation/*`、`off-peak-task`、
   `usage-stats`、`model-selection`、attachment 的活体验证都卡在 KICKED（配对被占用）。
   方法名来自桌面 bundle 静态取证，UI 已带「精确阻塞文案 + 兜底」。
2. **VCP 桥重启**（前轮遗留）以加载 `/api/delete`。
3. AG 平台若要真机内操作，需要先在 PC 侧跑 agy-remote 同款伴生服务（协议契约 doc 14 §6）。

## 5e. 第七轮真机复测（5 条，本轮收口）

1. **App 局内提示框过大/占全屏/错误提示**——四个病灶一起修：
   - 旧提示 = 底部浮动 `SnackBar`，长错误文案折多行能占掉小半屏 → 新建统一
     **`SkToast`**（`app/lib/ui/toast.dart`）：顶部居中小胶囊，12px 字号、
     ≤2 行、宽 ≤86% 屏、2.6s 自动收起、新提示替换旧提示不堆叠；
   - **平台标注格式**：「DSH：回复完成」「ZCode：通道不可用」——平台名带
     各自皮肤点缀色前缀，无平台的操作反馈（已复制等）不带前缀；
   - **点按跳转**：回复完成横幅点按直达对应平台会话（复测 #13 已有）；
     全局审批提示改走 SkToast（平台标注从按适配器订阅取——合并事件流
     丢平台语境，`app_controller` 改为逐适配器订阅）+ 点按打开对应平台页；
     ZCode 错误提示点按直达出错的会话；
   - **错误提示（误报）**：ZCode `AgentErrorEvent` 的旧放行条件
     `(sessionId == _active || _active == null)`——空对话视图里任何后台会话
     的报错都会误弹；收窄为仅当前会话。
   - 全部 SnackBar 调用点迁移：zcode/vcp/ag/settings shell + app_root 审批。
   - 测试：`app/test/toast_test.dart`（平台前缀/点按回调/替换不堆叠/无前缀）。
2. **ZCode 聊天框右侧「没用的按钮」**=「加入队列」钮（`playlist_add`）。
   排队只在对局运行中有语义（等当前回合结束再发）；空闲会话排队 = 桌面端
   永不 drain，消息石沉大海——正是「按了没反应」。改为**仅运行中显示**
   （此时发送钮已让位给打断，排队是唯一入口，且 _QueueStripZ 可见可撤回），
   空闲时收起。空对话视图原本就传 null（复测 #12 已移除死按钮）。
3. **ZCode 波动后不能再连**（`need/zcode的波动报错.txt`，2026-12-27 17:21）：
   relay closed 1002 → reconnecting → resume 立即重连 → waitingPair →
   KICKED → connecting → waitingPair 后永远没有下一次配对。四个并发缺陷：
   - **并发连接竞态**：重连定时器 / KICKED 重试 / 前台恢复可同时请求
     `connect()`，并发开两条 socket + 双心跳链（旧链定时器引用被覆盖，
     永不可 cancel → 查询帧风暴，服务端按协议违规 1002 断开甚至互踢）。
     修复：**单飞连接**（`_connecting` + `_reconnectAfter`：在途时只标记，
     finally 补一次全新连接）+ 连接代际（`_connectEpoch`，迟到的旧流程自毁）；
   - **心跳孤儿链**：`_startHeartbeat` 重入时旧链无法取消 → 代际令牌
     （`_hbGen`），孤儿链下次触发自灭；
   - **KICKED 不清队**：被踢期间的排队帧（陈旧 bootstrap/rpc-frame）在
     新配对 matched 时被自动冲刷进桌面端（冲刷发生在 adapter 清队之前）
     → KICKED/断线路径一律先清队；
   - **终态永久等用户**：配对过的链路收到 terminal 级失败（4010
     desktop-disconnected / 4011 session-expired / 4004 session-not-found）
     后 `_fail` 停止一切重连，用户不操作就永远死在这。修复：**wasPaired 后
     30s 周期慢速自愈**（回前台 resumeIfNeeded 立即重试）；仅「从未配对成功」
     的等待超时保持等用户（桌面端没开远控，重试无意义）。
   - 呈现修正：kicked 不再标 `phase:failed`（旧 UI 文案「配对被占用」让用户
     以为死透，实际 relay 正在自动重试）——改 `relay` 相位 + 重试次数可见
     （`kickRetries`）；failed 态标注「30 秒后自动重试」。
   - 测试：单飞不并发第二条（在途 resume 只标记、结束后补连）、被踢清队
     （陈旧帧不冲进新配对 + 连踢计数清零）、配对后 4010 可自愈重连。
4. **Antigravity / agy acp 使用说明**：调研落盘
   [docs/phase0/16-antigravity-agy-acp-guide.md](16-antigravity-agy-acp-guide.md)
   （agy acp / agy-remote / agy-acp 三者是什么、安装启动步骤、App 内化边界），
   AG Shell 内新增「如何使用 Antigravity」说明卡（可展开：使用步骤 + 边界）。
5. **逐平台逐功能点核对**（对照本文件 §1-§4 台账逐项复核代码接线）：
   - **DSH**：会话（列表/筛选/归档/重命名/分叉 fork）/流式/工具卡/过程折叠/
     插话打断（steer）/队列四操作（编辑/移除/插话/接着说）/审批/模型切换
     （catalog efforts）/语音（听写）/插件/分享卡/定时任务/油表/搜索——全部有
     代码接线（grep 实证 store 动作面：rename/archive/unarchive/fork/prompt
     steer/queueEdit/queueRemove/queueSteer/selectModel/schedules）。文件上传
     ⛔ 维持阻塞（引擎无移动端文件面）。
   - **ZCode**：会话列表/流式行/执行卡片/排队（本轮改为运行中可见）/审批/
     提问/模型+思考强度（thoughtLevels 夹正）/协作模式/子智能体/定时任务
     （zcode-agent 终端面）/闲时（生命周期视图+取消）/额度/使用统计/多设备/
     固定配置持久化/重连（本轮三重加固）——全部接线。附件上传 ⛔ 维持阻塞
     （需活体配对实测 v4/attachment 三段式）。
   - **AG**：连接器客户端/快捷操作台/探针/Custom Tabs 配对——接线在。
     App 内操作 PC 进程 ⛔ 硬边界（本轮 doc 16 进一步展开）。
   - **VCP**：交流/油表/守听（GuardService）/通知/桥配置（设置页）/图片
     （代理+编码）/表情包/HTML/工具卡/长按菜单（复制/引用/编辑/删除/重发）
     ——全部接线。定时任务 ⛔ 维持阻塞（上游桥无调度域）。

## 5f. 第八轮真机复测（2 条，本轮收口）

1. **DSH 文件上传无效（阻塞解除）**——根因链（引擎源码级实证，非「无移动端文件面」）：
   - **真根因**：`fileUploads/upload` 的 typert 定义是
     `scope{context:'agent', wire:'agentId'}`——首参 `agent` 走
     `source:'lookup'`（**不进 JSON schema 参数表**），网关
     `assertExactArguments`（dsh-api-gateway index.js）把 lookup 参数计入
     expected 且不在 acceptsMissing → 缺失即
     `gateway/arguments-invalid: missing "agentId"`。与第七轮
     `commands/execute` 完全同款。旧实现 args 只带 `request{data,name}` →
     上传请求其实发了、被网关拒绝、store 捕获后 toast（真机上被当成
     「无效」）。doc 13 端点目录的参数形状已勘误。
   - **辅助事实**：引擎 `dsh-client-file-upload/client.js` 官方客户端是
     双路由——Blob/字节流走 `POST /api/session/uploadFileBinary?sessionId=…&name=…`
     （octet-stream，传输超时放宽 10 分钟，响应 `{ok,value{receiptId,file}}`），
     Uint8Array 走内联 `fileUploads.upload(sessionId, {data})`（官方也是把
     sessionId 作 agentId 首参）。receipt 描述明确「Per-upload authority
     accepted only inside the receiving Agent scope」——上传必须绑定将要
     prompt 的会话。
   - **修复**：`dsh_client` 新增 `DshRpc.postRaw`（octet-stream + cookie +
     10min 超时）；`uploadFile` 改双路由（binary 200 权威应答（含业务错误）
     直接抛/返回，非 200（老引擎 404 等）回退内联 + `agentId`）；
     `DshStore.uploadFile` 以 `active` 会话为上传目标（未开对话时明确报
     「附件必须绑定会话上传」）；UI 链路（选文件→pending chip→file 块
     →prompt）原样贯通。测试：binary 200 与 404 回退两用例（断言 query、
     content-type、agentId、原始字节）。
2. **ZCode 连接不稳定/自动重连连不上（Relay V2 契约逐项对齐）**——
   - **auth_init 字段集**：删 `role`（契约：只带 device_sid + 可选 meta +
     可选 client_ts）；`client_ts` 全帧改**秒级**（auth_init /
     pair_status_query / data，毫秒会被拒收）。
   - **WS 入口**：补 `&mid=`（配对 URL 的设备 mid，vault 逐设备存取贯穿
     login/restore/resume/switchDevice 五条路径）。
   - **pair_status_query**：删 `device_sid`（契约明令不带）。
   - **心跳/看门狗**：5s ±1s jitter（原 ±20% 数值等价，注释改契约口径）；
     ACK watchdog 30s→**15s**（独立计时、任何入站帧都算 ACK）。
   - **KICKED 有界重试**：首次 2~5s 随机换 token 重连**一次**；60s 内再次
     收到 → 停止自动重连、transport 置 kicked（旧实现转 30s 周期——不符合
     契约且掩盖双计数 bug）；kicked 后回前台 resumeLink 清节流立即重试。
     UI 区分「即将自动重试」与「已暂停（需关占用方/回前台）」。
   - **真 bug（本轮测试抓出）**：error ack 被 `_attach` 监听与 connect()
     **双重处理** → KICKED 双计数、首踢排定的快速重试被第二次调用自己
     取消（旧代码首踢快速重试从未真正生效，永远落在 30s 慢速档）。
     修复：connect() 不再重复调 `_handleRelayError`。
   - **退避**：1s 起、上限 30s、**加 ±20% jitter**（原为裸指数）；
     `_failures` 改在 **auth_ack 后清零**（原在 matched 才清）。
   - **状态机**：`RelayState` 补 `authenticating`（connecting →
     authenticating → waitingPair → paired 全链完整，社区 RelayClient 同构）；
     token 每次建连前重新申请（既有行为，加契约注释）。
   - **测试**：心跳帧形状（无 device_sid/秒级 ts）、auth_init 字段集、
     WS 入口 mid、KICKED 有界重试全流程（2~5s 重试一次 + 60s 内再踢即停
     + 5.5s 无新 socket）、契约常量表；zcode_client 69→72，dsh_client
     33→34，全仓 157 全绿。

## 5g. 第九轮真机复测（6 条，本轮收口）

1. **ZCode 会话没有全同步**——四个缺口一起补：
   - **工作区隔离（主根因，架构性）**：桌面会话按工作区隔离，App 只桥
     bootstrap 里的第一个工作区 → 其余工作区的会话永远看不到。现
     **全部工作区留档**（`workspaces` getter）+ 侧边栏「工作区选择行」+
     工作区/分支 sheet：切换 = 断旧桥 → 新桥代数重开 → 对新工作区重跑
     引导链（bootstrap 不重发，列表/订阅按新 scope 重建）。
   - **归档会话手机上永远消失**：`listSessions` 旧的硬过滤把
     `listArchivedTasks` 标记的行直接丢掉。现在归档行**保留在数据源**
     （`AgentSessionSummary.archived` 新字段），侧边栏「归档」开关默认关、
     打开即显示（打开时补一次 refreshSessions）。
   - **索引快照丢失无兜底**：订阅 ack 后 snapshot 迟迟不到（部分同步/零
     同步的另一种形态）旧看门狗不管。现记 `_indexSubscribedAt` +
     `_indexSnapshotSeen`，8s 无 snapshot → 强制 resync（forceSnapshot）。
   - 排查确认本就正确的部分：sessions-index topic 恒等
     `sessions-index/<workspaceIdentity ?? workspacePath>`（bundle rle 同
     式）；snapshot/deltas 全量应用 + seq 断裂 resync 已有；listTasks/listPinnedTasks/
     listArchivedTasks 三通道无分页上限（bundle `listTaskMetas` 逐字）。

2. **ZCode 附件上传（§14 v4/attachment 三段式落地，前轮阻塞解除）**——
   - **通道取证（bundle 4.2.1 host index.js）**：终端面真身 =
     zcode-agent 大对象上的 `attachmentBeginV4 / attachmentChunkV4 /
     attachmentCommitV4 / attachmentAbortV4`（宿主方法从入参取
     uploadId/sessionId/fileName/mime/totalBytes/totalChunks/checksum，
     connectionId 由宿主注入）。常量：20MB 上限、384KB 原始 chunk
     （WI=bN 同值）、64 片上限、`sha256:<64hex>` 校验、零字节 ⇔ 0 片。
   - **实现**：`zcode_client` 新增 `V4Attachment` 常量/校验 +
     attachmentBegin/Chunk/Finish/ref 构造器 + sendText/createSession
     的 attachments 引用（cc strict：{ref,fileName,mime,bytes}）；
     `PendingAttachment` 补 `bytes` 字段（DSH 走路径、ZCode 只收字节）；
     adapter `uploadAttachment`（begin → staging 逐片 384KB（nextChunkIndex
     必须递增）→ commit 取 ref；checksum 命中 committed 秒传）；
     `sendMessage(attachments:)` / `createSessionWithText(attachments:)`
     （新会话 = create 带正文 → upload → sendText 引用的原子序列）。
   - **UI**：`+` 选文件（file_selector，≤9 个）→ chip（可移除）→ 发送时
     上传；新对话同样支持（firstInput.attachments）。
   - **测试**：chunk 切分/0 片约定/uploadId 正则/cc strict 形状/
     begin 参数集/缺字节拒绝（zcode_client +5、app +1）。

3. **ZCode 新建会话缺桌面端功能**——composer 对照桌面逐项补齐：
   - **占位提示** = 官方同款「向 ZCode 提问，使用 @ 添加上下文，使用 /
     选择命令或能力」；
   - **@ 上下文**：空框输入 `@` → 引用消息选择器（历史行倒序，取 ≤8000
     字折进 conversationQuotes——与长按「引用为上下文」同源）；
   - **/ 命令**：空框输入 `/` → 命令面板。数据源 = **workspace-config
     订阅**（bundle 实证终端面 `subscribeWorkspaceConfigV4` +
     `onDynamicWorkspaceConfigFrame`，topic `workspace-config/<identity>`
     ，snapshot `{config:{slashCommands}}` + delta `config.updated`）；
     订阅不可用退回常用命令静态表（面板内明示来源）；
   - **左下 `+`** = 附件入口（项 2）；
   - **权限模式下拉**：composer 上方 chip 行——「完全访问」（橙 #FF8A30，
     = yolo）高亮、点开五模式说明卡（build/edit/plan/yolo/guarded →
     switchCollaborationMode，既有通道）；
   - **模型+思考等级**：同 chip 行「模型 · 思考」→ 既有模型 sheet；
   - **分支/工作树选择**：chip「分支 / 工作区」+ 侧边栏入口 →
     **git 通道**（D7e 白名单含 Git）：`getLocalBranches{workspacePath}`
     列表 + `switchBranch{workspacePath,targetBranchName}` 切换（尽力而
     为，错误透传）。**手机新建 worktree 不可达**：createSession 的
     worktreeCreation 是「已建 worktree 描述符」（n6 = path/sha/ref/output
     strict），创建本身在桌面 managed-worktrees 通道——**不在 D7e 白名单**
     → 精确记录，UI 引导桌面端创建后在此切换；
   - **语音输入**：见项 5；**发送按钮**：既有；
   - **底部快捷能力入口**：周报总结 / 报错修复 / PPT 制作（模板填入输入框）
     + 闲时任务（开任务面板）。
4. **重连误弹「回复完成」（根因级修复）**：`ZcodeV4SessionState._emitRow`
   一直**无视 snapshotReplay 标记**——重连/resync 的整帧回放把历史行当真实
   增量发进事件流：TextDelta 把 CompletionNotify 的「10 分钟内有活动」闸门
   刷成最新（闸门防「回放历史终态」的前提是回放不带活动，被自己打破了），
   随后回放的 assistantText/turnHeader 终态恰好过闸 + 1.5s 去抖 → 每次切出
   重连必误弹。修复：snapshot 整帧**不发文本与终态事件**（UI 直接读 rows
   渲染，`_emitPhaseStatus` 同步抑制终态、保留 running）；只有真实 deltas
   进事件流 → 提醒只对真实新回复生效。测试：v4_replay_test 4 用例（回放
   静默/终态相位抑制/running 保留/真实增量照发）。DSH 复核：follow snapshot
   只发 unknown 状态、历史不走事件流——无同款缺陷。
5. **额度「额度不可用」**：排查结论 = **通道没接错**（usage-stats 与
   coding-plan-subscription 都在移动桥白名单 D7e；终端面 zcode-agent 全部
   ~110 个方法逐一枚举**无任何额度/套餐方法**），返回形状解析与桌面
   getSnapshotForRequest 逐字一致（remaining{count,isShow,percentage,
   nextResetTime} + unavailableReason）。「不可用」= 桌面账号层如实上报：
   `no_plan`（未订阅编码套餐）/ `not_configured`（桌面未登录套餐或无
   BigModel Key）/ `unavailable`——桌面同状态下同样显示为空。修复 =
   `usageEntitlementE()` 错误透传 + 三种原因精确转译成中文空态说明 +
   RPC 失败与「桌面说没有」分开呈现。
6. **全平台语音输入**：**真根因 = manifest 缺 `RECORD_AUDIO`**——
   speech_to_text 的 SpeechRecognizer 必需，旧 manifest 从未声明 → 所有
   平台 `initialize()` 必失败（DSH 的「语音」实际也从未真正可用）。修复：
   - manifest 补 RECORD_AUDIO（运行时授权由 speech_to_text 引导）；
   - 新建共享助手 `app/lib/ui/voice_input.dart`（SkVoice：点按开始/再点
     停止、zh_CN、结果**填输入框不自动发送**、无权限/不可用降级提示）；
   - **ZCode**：composer 麦克风（会话 + 新对话两处）；
   - **VCP**：输入栏麦克风；
   - **AG**：连接器卡新增发言行（prompt + 麦克风 + 发送）——此前客户端有
     sendPrompt 但 UI 无入口；
   - **DSH**：入口已有，权限补上后首次真正可用。
   PC 侧 STT 不引入（本机 speech_to_text 即设备端识别；DSH 引擎 speech/*
   通道留待后续按需）。

### 项 6（PC 连接器）与本轮其他落点

- **PC 端薄连接器落地**：`tooling/agy_connector.js`（零依赖 Node ≥16 单
  文件，仅 http/crypto/child_process/fs）：doc 14 §6 线协议逐帧实现——
  WS 服务器（RFC6455 最小实现：握手/掩码解包/ping-pong/close）+ 首帧
  token 鉴权（timingSafeEqual）+ spawn `agy acp`（ACP v1 JSON-RPC
  stdio：initialize→session/new|load→session/prompt→session/cancel→
  session/set_mode）+ session/update→turn 帧翻译（text/thinking/step）+
  session/request_permission→approval 转发（**绝不代答**，应答回注
  {outcome:{outcome,optionId}}）+ `agy usage --json` 5 分钟轮询上报 +
  可选 AES-256-GCM（`--secret`；密钥 = SHA-256("shorekeeper-agy:"+secret)，
  加密帧 {type:"enc",iv,tag,data}，明文帧拒收防降级）。
- **App 侧配套**：AgyConnectorClient 补 secret 解密/加密（cryptography
  包 AES-GCM）+ activeSessionId 跟踪 + `_AgyPromptRow` 发言行；AG Shell
  使用说明卡更新为具体启动命令；doc 16 路线 A 同步。
- 语法自检：`node --check` 通过 + AES-GCM 帧形状自测通过（本机无 agy，
  ACP 会话面活体验证留待 PC 上跑连接器后）。

### 第九轮测试台账

core 4 / dsh_client 34 / zcode_client 77（+5 附件与 workspace-config）/
app 54（+7：v4_replay 4 + adapter 额度透传/工作区守卫/缺字节拒绝 3）
= **169 全绿**；四包 analyze 0 error / 0 warning。

## 5h. 第十轮真机复测（2 条，本轮收口）

> 上轮（57b6d1d）6 项后用户真机复测提出：①三平台语音仍「初始化失败」；
> ②AG 已连接但看不到交互/历史会话。

### 项 1：语音输入「初始化失败」——上一轮补权限后仍失败的真根因

- **真根因（插件源码级实证，speech_to_text 7.5.0 `SpeechToTextPlugin.kt`）**：
  manifest 缺 `<queries>` 的 `android.speech.RecognitionService` intent 声明。
  targetSDK 30+ 包可见性过滤使 `SpeechRecognizer.isRecognitionAvailable()`
  的 queryIntentActivities 恒为空 → `completeInitialize()` 走
  `recognizer_not_available` 错误路径 → Dart `initialize()` 抛
  PlatformException → 被 UI 侧 catch 吃成「语音初始化失败」。**RECORD_AUDIO
  授权再正确也必失败**——上一轮只补对了权限这半条。
- 修复：
  - **manifest 补 `<queries>`**（speech_to_text README「Android SDK 30 or
    later」节逐字）+ BLUETOOTH_CONNECT（蓝牙耳机听写；未声明则插件请求恒被拒）；
  - **SkVoice 重写**（voice_input.dart）：失败分类到可操作原因——
    initialize 返回 false = 权限弹窗被拒（含永久拒绝）→ 提示**点按直达系统
    设置**（MainActivity 新增 `openAppSettings`，POST_NOTIFICATIONS 同款
    运行时弹窗语义由插件 initialize 内建）；`recognizer_not_available` =
    无识别服务引擎（国产 ROM 常见）→ 指引安装/启用引擎；听写期错误
    （网络/超时/无匹配）经 initialize 的 onError 回调透出（旧实现没注册
    回调全被吞）；locale 解析 zh_CN→zh-CN 双形式归一化，不支持时跟随系统；
  - **DSH 并入 SkVoice**（此前自带一份 STT 初始化，同样吃
    recognizer_not_available；且「点停止」也要先过一遍 initialize）；
  - iOS Info.plist 补 `NSMicrophoneUsageDescription` /
    `NSSpeechRecognitionUsageDescription`（iOS 构建需要）。
- 测试：`app/test/voice_input_test.dart` 4 用例（方法通道层模拟插件：
  权限拒绝/无引擎/未知错误三类分类 + listen 以 SpeechListenOptions 发出）。

### 项 2：AG「已连接但看不到交互/历史」——连接器与 App 会话层补齐

- **连接器（tooling/agy_connector.js）**：
  - **真 bug 修复**：鉴权 `timingSafeEqual` 对不同长度 token 直接抛异常 →
    auth_denied 发不出去 → App 侧只会「鉴权超时」（输错 token 的静默失败
    形态）。修为等长预判后比较，错 token 现在正确回 auth_denied；
  - **session/new 支持**（`new` 帧 → `session_new` 回帧）——旧版只能打开
    已有会话，「新会话」没有后端；
  - **历史重放原样转发**：`user_message_chunk` → turn kind=user（旧版只
    映射 agent 侧块，历史里用户自己的消息全被丢）；open 完成补发
    `history_end` 收束帧（重放通知先于 load 响应到达）；不再注入
    「（已加载会话）」假文本；
  - **会话列表两级兜底**：主进程 session/list 失败/为空 → **短命 agy acp
    进程**刷新（doc 14 §4：长命进程的 session/list 会过期）→ 本地目录扫描；
  - elicitation/create（表单问答）以 `{action:'cancel'}` 回绝（App 无渲染
    面，绝不编造答案），回合不至于悬挂。
- **App 侧（AgyConnectorClient 重写 + AG Shell 重写为对话范式）**：
  - **token 生命周期**：连接器每次启动重新生成 token → PC 重启后旧 token
    必失效。鉴权被拒 → `ConnectorState.needsAuth` + **擦除已存 token** +
    琥珀提示卡要求重输（不再静默失败）；URL 持久化（shared_preferences）、
    token/secret 持久化（加密 vault，命名空间 `agy.connector`）；有存档则
    自动重连，被拒即显式提示；
  - **会话转录模型**：turn 帧按 sessionId 累积 `List<AgyTurn>`
    （user/text/thinking/step/system；同类流式合并，turn_end/history_end
    收束）——「点开历史会话看到内容」= session/load 重放块进转录；
  - **AG Shell**：连接控制台平铺页 → 与 DSH/ZCode 对齐的范式——左侧边栏
    会话列表（历史+活跃、按最近更新排序、活跃高亮、新会话/刷新/工作台快捷）
    + 对话流式区（user 右气泡/assistant Markdown 气泡/思考暗色/step 步骤条/
    system 居中 + 流式呼吸光标 + 「正在重放历史」指示）+ 输入栏（输入+语音
    （SkVoice）+ 发送/打断三态）+ 审批横幅卡置顶点按应答 + 额度行；Custom
    Tabs 配对/探测/说明卡收进「连接前主页」（断开即见）；
  - `newSession()` → `session_new` 回帧切 activeSessionId。
- **端到端冒烟（假 agy + 真 WS 客户端）**：auth_ok→list→session_new→
  open（user+text 重放+history_end）→prompt（流式+turn_end）全链路通过；
  错长度 token → auth_denied 专项验证。脚本在隔离目录未入库。

### 第十轮测试台账

core 4 / dsh_client 34 / zcode_client 77 / app 63（+9：voice_input 4 +
agy_connector_client 5 回环集成）= **178 全绿**；四包 analyze 0 error /
0 warning（app 73 条 info 均为既有 SDK 弃用类）。

## 5i. 第十一轮真机复测（5 条，本轮收口）

> 上轮（690750a）2 项后用户真机复测提出 5 条：①语音仍初始化失败
> （recognizerNotAvailable）；②AG 连接器固定 token；③AG 平台功能补全；
> ④AG 固定走 agy acp CLI、清理并行路径；⑤主页跨平台搜索只能搜到 DSH。

### 项 1：语音「recognizerNotAvailable」——分类器错位 + 设备无引擎的双修复

- **真根因两层**：
  1. **分类器错位**：speech_to_text 7.5.0 `SpeechToTextPlugin.kt
     completeInitialize` 抛出的 PlatformException code 是 **camelCase 枚举
     name `recognizerNotAvailable`**（message "Speech recognition not
     available on this device"）——#10 的分类器按 snake_case
     `recognizer_not_available` 匹配，永远落空 → 真机一直吃笼统文案
     「语音初始化失败：…」（用户贴的原始报错与此逐字吻合，即实锤）。
  2. **设备侧事实**：该错误 = `SpeechRecognizer.isRecognitionAvailable()==false`
     且 `isOnDeviceRecognitionAvailable()==false` → 设备上**没有任何**
     `android.speech.RecognitionService` 提供方。国产 ROM 无 GMS 的常态——
     「安装 Google 语音服务」的旧指引对这类设备无解（Play 服务本身不存在）。
  - 排除项：VCPChat 的 PC 侧识别（`modules/speechRecognizer.js`）走
    puppeteer + Chrome Web Speech API = Google 云端，用户网络不可达——不采用。
- **修复（两级引擎链，SkVoice 重写）**：
  - 错误码 camelCase/snake_case 双匹配（`classifyInitCode`，测试锚点）；
  - 第一级：系统 RecognitionService（speech_to_text）——有引擎的设备零成本；
  - **第二级（本机真机可用的关键）：DSH 引擎识别后备**——设备无引擎时自动
    切换：`record` 插件（纯平台 AudioRecord，零 Google 依赖）录 **16kHz 单声道
    PCM16 WAV**（官方 web voice-input 客户端同款 canonical 形状）→ base64 →
    **`speech/transcribe`**（引擎 `@deepseek-ai/dsh-experimental-api-speech-to-text`
    实验面，PC 侧 SenseVoice 本地模型）→ 文本回填输入框（不自动发送）。
    与手机 ROM 完全解耦。
  - 编排在 dsh_client `speechDictate()`：catalog → selection 指定 provider →
    未就绪时 `speech/prepare` 并轮询 catalog（模型下载可能数分钟，默认 6 分钟
    上限；downloading 进度/失败 message 透传）→ maxAudioBytes 校验 →
    transcribe。方法面（catalog/prepare/cancelPreparation/configure/follow/
    transcribe）typert 逐键实证；`speech/*` 无 agentId lookup 参数（host 面）。
  - 适配器 `DshAdapter.speechDictate/speechDictateAvailable`；AppController
    init 装配 `SkVoice.remoteStt`。60s 硬上限计时器 + 权限拒绝跳系统设置不变。
- pubspec 新增 `record: ^5.2.0`（Android/iOS 均无新权限需求，RECORD_AUDIO 既有）。
- 测试：voice_input_test 8 用例（双拼法分类/无后备指引/后备录音回填全链路/
  权限拒绝）；dsh_client speech_test 10 用例（信封形状/编排 ready 直发/
  unprepared→prepare→轮询/failed 透传/超限拒绝/无 provider）。

### 项 2：AG 连接器固定 token

- **PC 侧**（tooling/agy_connector.js）：token 首次启动生成后持久化到
  `~/.shorekeeper/agy-connector.json`，此后每次启动复用同一 token——PC 重启
  后手机凭已存 token 直接重连，无需重输。`--token` 显式指定优先（同样落盘）；
  `--rotate-token` 显式吊销重生成。本机实测：首启生成落盘 → 次启「复用已
  持久化 token」日志 + 文件内容不变。
- **App 侧**：既有「URL/token 持久化 + 存档自动重连」不动；auth_denied 语义
  从「PC 重启常态」收窄为「显式吊销事件」（提示文案同步改写）。
- App 端到端链路（connect → auth_ok → 自动存档 → disconnect → reconnectIfSaved）
  由 agy_connector_client_test 既有回环覆盖。

### 项 3：AG 平台功能补全（对照 DSH/ZCode 清单，ACP 能力逐项接线）

- **取证**：本机 DSH 引擎 `node_modules/@agentclientprotocol/sdk`（ACP 官方
  schema）+ `@deepseek-ai/dsh-acp/lib/types/model-control.d.ts`（标准
  config-option 的服务端实现）——`session/set_config_option` 为 ACP 标准
  方法，category 词表 `mode | model | model_config | thought_level`；
  `session/new|load` 响应带 `modes`（SessionModeState）与 `configOptions`；
  session/update 有 current_mode_update / config_option_update /
  session_info_update / usage_update 变体；PromptRequest.prompt 接受
  ContentBlock[]（text/image/resource）。
- **连接器（tooling/agy_connector.js）**：
  - session/new|load 响应的 modes+configOptions → `session_state` 帧；
  - `set_config` 帧（session/set_config_option，布尔选项带 type）+ set_mode
    回帧同步 session_state；
  - session/update 四类会话级变体转发（模式/配置/标题/用量）；
  - `prompt` 帧带 `attachments[{name,mime,b64}]` → ACP 内容块（图片 image /
    文本内联 resource.text / 二进制 resource.blob）；纯函数自测覆盖三种块形。
  - session/list 按 SessionInfo 逐键解析（旧实现把 ISO8601 updatedAt 当毫秒
    → 时间显示恒空——修复为 ISO/毫秒双解析）。
- **App**（AgyConnectorClient + AG Shell）：
  - configOf/modesOf 投影 + `setConfig/setMode` 出站；
  - composer「模型 · 思考 · 模式」chip + sheet：按类别分节、当前值 ✓、
    布尔开关、Agent 未声明时明示「ACP 未暴露」；
  - 附件（+ → file_selector ≤4 个 ≤8MB → chips → 发送时随 prompt 帧上传）；
  - 侧栏搜索框（标题 + 转录全文过滤）、会话标题实时刷新（session_title）；
  - 额度行增强：agy usage 轮询百分比 + usage_update 上下文 token 占用并存。
- **对照清单落位**：文件上传 ✅（ACP 内容块内联）；模型选择/思考强度/模式切换
  ✅（config options + modes，Agent 未暴露时诚实空态）；额度 ✅（usage 双源）；
  审批 ✅（既有，多端 approval_done 收束）；会话管理 ✅（既有 list/open/new +
  标题实时）；搜索 ✅（侧栏 + 统一搜索项 5）。活体待 PC 跑连接器复测
  （agy acp Windows 可用性官方未验证——spawn 错误会精确透出）。

### 项 4：AG 统一 `agy acp` CLI 路径，清理并行入口

- **AntigravityAdapter 重写为连接器承载**：连接器客户端由适配器唯一持有
  （此前 Shell 每次进入新建并重连，页面销毁即断）——连接跨页面持续，
  restoreOnBoot 即自动重连；状态镜像（ready/connecting/needsAuth/idle →
  AdapterStatus）；转录事件进统一 SessionStateEvent 流（首页刷新/回复完成
  提醒自此覆盖 AG）；listSessions/openSession/history/sendMessage/
  respondApproval/interrupt/switchModel 全部委托连接器。
- **移除的并行路径**：Custom Tabs 配对（instance URL 正则/launcher 接线）、
  openWorkbench、probeInstance/AgPageState/classifyAgResponse、快捷操作台
  （探测/直达页面/复制 URL）、「为什么必须外部浏览器」说明卡——App 内不再
  有任何 WebView/Custom Tabs 入口（ZCode OAuth 的 Custom Tabs 通道不受影响，
  那是另一条腿）。AppController 删 `antigravity.customTabsLauncher` 接线；
  loginFromUrl 保留但返回明确引导（「AG 唯一路径 = agy acp CLI 连接器」）。
- **AG Shell 重构**：连接前主页 = 连接器表单 + 精简指南（单路线三步）；
  连接后 = 侧栏会话（搜索/新会话/刷新/额度）+ 转录区 + composer（附件/语音/
  配置 chip/发送打断）。旧 8 个组件类删除（_QuickOps/_StateCard/_ConnectHome
  的 Custom Tabs 区段等）。设置页 AG 行改「连接器重连」语义；主页 AG 卡
  详情改连接器状态。
- 测试：antigravity_adapter_test 7 用例（状态镜像/listSessions 投影/open/
  审批 optionId/interrupt/switchModel 类别映射/统一事件/loginFromUrl 引导/
  未连接空列表）——旧 antigravity_probe_test（测已删 API）随之移除。

### 项 5：主页跨平台搜索只能搜到 DSH

- **根因（三处数据源缺口）**：
  1. `AntigravityAdapter.listSessions()` 恒返回 `const []`——适配器还是
     Custom Tabs 时代的壳，连接器里的会话从未进统一列表（本轮项 4 的重构
     顺带修复：投影 connector.sessions）；
  2. **VCP 根本不是适配器**（黑海岸桥数据面直连）——VCPChat 话题从未进
     `registry.allSessions()`；
  3. 搜索 sheet 只有本地标题过滤——DSH 引擎的全能力 `session/search` 全文
     检索没有接进统一入口（只有 DSH 侧栏内部在用）。
- **修复**：
  - core：`AgentPlatform` 增 `vcp`（label 'VCP'；ocean_tokens 按 AG 档取色；
    completion_notify/app_controller 标注补 VCP；PlatformSkin.vcp 皮肤仅用于
    搜索角标——主页轮播 `all` 不变，VCP 仍经 orb 进入）；
  - `AppController.refreshSessions` 并行聚合 `registry.allSessions()` +
    **VCP topics**（桥 `/api/topics`，30s TTL 防刷新风暴，无时间戳用 epoch
    沉底、靠标题命中）；
  - 搜索 sheet 重写：本地标题/副标题过滤（四平台）+ **DSH 全文检索并入**
    （420ms 防抖 → `session/search` ≤20 条，snippet 进 subtitle，按
    platform/sessionId 去重）；
  - 深链：DSH/ZCode 带 initialSession，AG 走连接器 openSession（新
    initialSession 参数 + 连接就绪自动打开），VCP 进 Shell 后点选。
- ZCode 行为复核：listSessions 投影 `_sessionRows`（V4 桥行缓存）——配对
  在线时即进统一列表，无需额外接线（未配对时空是诚实状态）。

### 第十一轮测试台账

core 4 / dsh_client 44（+10 speech）/ zcode_client 77 / app 66（voice 8、
agy_connector_client 8、antigravity_adapter 7）= **191 全绿**；四包 analyze
0 error / 0 warning（app 46 条 info 均为既有 SDK 弃用类）。连接器
`node --check` + 纯函数自测（ISO/毫秒解析、三种附件块形）+ 固定 token 落盘
复用实测通过。

## 5j. 第十二轮真机复测（8 条，本轮收口）

> 上轮（3e1ca8e）5 项后用户真机复测提出 8 条。关键活体取证：`agy acp` 探针
> （initialize 290ms 正常返回 authMethods 非空；authenticate/session/new 全部
> 挂起 60s+）+ DSH 引擎活体探针（`speech/catalog` 404 not found；
> `pluginManager/listBundles` 实证 voice-input bundle `enabled=false
> installed=false availability=installation`）+ 网络探针（google.com 000 /
> antigravity.google.com 超时，无代理监听常用端口；而
> `~/.gemini/antigravity-cli/conversations/*.db` mtime = 2027-01-01 14:55
> 说明 IDE 曾可用——网络时有时无）。

1. **语音「语音后备不可用」（双层根因，App 侧已修）**：
   - **App 侧（真根因）**：#17 实现了 `SkWavRecorderImpl`（record 插件
     16kHz WAV）却**从未接线**——`SkVoice.recorderFactory` 生产环境恒为
     null，真机后备路径永远弹「语音后备不可用（本机录音组件缺失）」。修复 =
     取值处默认回落插件实现（`effectiveRecorderFactory`，测试仍可注入）。
   - **PC 侧（如实记录）**：本机引擎 `speech/*` 未挂载（catalog 404）——
     `@deepseek-ai/dsh-experimental-voice-input-bundle` 在引擎插件注册表中
     `enabled=false installed=false`。**需在引擎插件页安装「语音输入」实验包**
     （装好后首次使用自动下载 SenseVoice 模型）。App 侧 `speechDictate`
     对 404 现报精确原因（`speech_face_missing`：指明装哪个包），
     不再笼统 transport failure。
2. **AG 发送后看不到自己的消息**：根因 = 全链路无本地回显（agy 活体回合
   不回 user_message_chunk，历史重放才有）→「切走再切回来才看到」。修复 =
   连接器 prompt 收到即广播 user turn（发送即显示）+ 本回合内抑制真实
   user_message_chunk 回声防重复（历史重放路径不受影响）。
3. **AG 无「正在回复/恢复中」指示**：旧指示只覆盖「流式中」与「重放历史」
   两态——prompt 已发但 agent 尚无输出帧的**静默窗口**无任何指示（真机上
   agy 挂起时看起来像死机）。修复 = 客户端等待态（`isAwaitingReply` +
   `awaitingSince`）+ 连接器 `turn_state` 帧（waiting→streaming→idle）+
   UI「正在回复… · N 秒」呼吸指示；发送钮在等待期即切打断（回合确实已在
   agent 侧）；180s 兜底定时防帧丢失。
4. **ZCode 自动进分支/草稿工作区**：桌面端 activeWorkspace 本身常是
   `draft-*` 草稿（为临时对话开的 worktree），旧实现跟随 activeWorkspace
   静默进入且用户选择不持久化。修复 = ①用户显式选择按设备持久化
   （`zcode.workspace.last.<deviceId>`），重连后回用户上次选择，不再跟桌面跑；
   ②兜底顺序 = 用户选择 → 桌面 active → **第一个非草稿**可桥接 → 第一个；
   ③草稿明示——侧栏工作区行与选择 sheet 均带「草稿」徽标
   （`isDraftWorkspace`：purpose=conversation 或路径落
   `.zcode\workspace\draft-*`）。
5. **三平台「编辑后重新回复」**：
   - **ZCode（协议原生）**：V4 命令表本就有 `editUserQuery`
     （target={rowId,entityId}，workspaceMode=rewind；ack disposition
     rewind/fork/blocked）与 `retryTurn`。落地：V4Row 增 entityId +
     actions{canEdit,canRetry,canFork} 投影；长按用户消息 → 编辑后重发
     （编辑框预填原文 → editUserQuery）；长按回复 → 重新回答（retryTurn）；
     flags=false 时菜单置灰，桌面拒绝 reasonCode 透传 toast。
   - **DSH（dsh-go 同款语义）**：`session/fork` 在目标用户消息**之前**精确
     分叉（forkPointBeforePrompt：从 promptSeq-1 回走跳过
     turn/step-start、system/message、agent/inbox/spliced 投递族）→ 自动打开
     新分叉。长按用户消息 → 编辑后重发（原文回填输入框）；长按回复 →
     重新回答（找到前一条提问 → fork → 原文重发；进行中 live 非空时拒绝、
     带附件提问暂不支持）。原对话原样保留（引擎日志 append-only）。
   - **AG（ACP 边界内）**：ACP v1 无历史截断/retry 接口 → 编辑后重发 =
     填回输入框修改后作为新消息发送；重新回复 = 找前一条 user turn 重发。
     菜单提示如实说明「原回合保留在上下文中」。
6. **AG 发送后一直不回复**（与 2/3/7 同一次连不上回复的排查）：
   - **根因（活体探针实证）**：连接器从未发 ACP `authenticate`——initialize
     返回非空 `authMethods` 时规范要求先 authenticate；未认证时 agy acp 1.6.7
     的 authenticate/session/* 全部**无限挂起**（后端网络不可达时同样挂起），
     而 prompt 的 30 分钟超时期间 App 无任何反馈 →「一直不回复且看不到原因」。
   - 修复（连接器）：initialize → authenticate（30s 快超时）→ 会话方法；
     失败抛精确错误（指向代理/网络/`agy login`）；prompt 无输出看门狗
     （90s 首份诊断系统帧 + 每 5 分钟再提示，回合不杀）；stopReason 非
     end_turn 时如实透出；spawn error 事件接住（ENOENT 不再干等超时）。
   - **环境阻塞（需你处理）**：本机当前访问不了 Google 后端（curl 实测
     000/超时、无代理在跑）——AG 活体回复需恢复网络/代理后复测。
7. **AG 附件无效**：两个断点都修了——①**WS 帧解析丢帧尾**（旧实现清整个
   buffer，完整帧+不完整帧尾同批到达时帧尾被丢：大附件 prompt 帧跨 TCP 段
   必损坏，且损坏帧被静默丢弃）；现按消费字节数保留余量（fake agy + 真 WS
   客户端 1.2MB 帧按 8KB 分片冒烟通过）。②Agent 能力已确认
   （`promptCapabilities{image,audio,embeddedContext}` = 支持），
   App 侧链路（选文件→chip→prompt 帧 attachments）复核完好。
8. **VCP 附件**：桥（ShorekeeperWeb v0.3.9）新增 `POST /api/upload`
   （base64 → `uploads/` 落盘，返回 VCPChat 同款 `{type,src:file://…,name,size}`），
   `/api/send` 带 `attachments`（写进用户消息 message.attachments——**桌面端
   VCPChat 打开同一话题可见**），图片附件随生成请求走多模态 content
   （data URL，GLM OpenAI 兼容面）。App 侧：输入栏 `+` → 选文件 → 上传 →
   chips（≤6 个、≤20MB）→ 发送上行引用；`/file` 代理放行 uploads 目录。
   **需重启桥加载新端点**。

### 第十二轮测试台账

core 4 / dsh_client 46（+2 speech 404 映射）/ zcode_client 79（+2 payload
与 actions 投影）/ app 71（+3：AG 等待态 2 + 语音工厂 1；zcode_link +2：
editUserQuery/retryTurn 命令形状 + 草稿工作区识别）= **200 全绿**；四包
analyze 0 error / 0 warning。连接器 `node --check` + fake agy 端到端冒烟
（auth→大帧分片 prompt→回显→turn_state→抑制回声→turn_end）通过；桥
`node --check` 通过。

