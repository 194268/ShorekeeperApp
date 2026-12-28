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
| 文件上传/工作区文件浏览 | ✅ 第八轮解除阻塞：文件面一直在（doc 13 已勘误）——`fileUploads/upload` 的 `agentId` 是网关强校验的 lookup 参数（schema 不列），旧实现没带 → `missing "agentId"`；现双路由（binary 首选 + 内联回退），receiptId 绑定活跃会话 |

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
