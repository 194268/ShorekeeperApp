# Phase 0 · 交付物 10 — dsh-Go 功能对等验收清单（穷尽式调研）

> 对象：`ccch1mneyyy/dsh-Go`，默认分支 `main`，commit `11d104aaf9761bf74846d23638ac6d9c81964d43`（2026-12-20 拉取；App 版本 `2.1.2`，Dart `^3.13.4`，引擎 pin DSH `0.3.0-rc.2`）｜AGPL-3.0（品牌素材除外，见 `ASSETS.md`）
> 用途：ShorekeeperApp 的 DSH 平台 UI 验收清单。原则：**dsh-Go 有的，我们都要有；本文件每一条都是验收项。**
> 方法：partial clone 拉取 10,250 个文本源码文件（`app/lib`、`packages/dsh_client`、`packages/dsh_remote`、`runtime/`、`docs/` 等）到 `D:\VCP\_tmp_dshgo\repo2\` 后逐文件阅读。脚本在 `D:\VCP\_tmp_dshgo\scripts\`。未读到的只有二进制素材和被排除的 vendor 包。
> 与既有文档的关系：`02-dsh-go-reference.md` 是模块级摘要，本文件是逐条展开；`07-dsh-protocol-ground-truth.md` 是引擎侧真相，本文件描述 dsh-Go 客户端的实际写法，两者冲突处在 §4.1 标注。

---

## 0. 一页结论

| 问题 | 结论 |
|---|---|
| `dshgo` 局域网代理/启动器组件是否存在 | **不存在**。仓库没有任何 Go 源码（无 `.go`/`go.mod`/`go.sum`）、没有名为 `dshgo` 的可执行组件、没有 `dshgo: 局域网地址 http://x.x.x.x:3081 （上游 127.0.0.1:3080）` 这类日志。"dsh-Go" 是品牌名（DSH on the go），不是 Go 语言。仓库里的 `dshgo` 只有三义：URL scheme `dshgo://`、分享文件扩展名 `.dshgo`、UDP 发现报文 `{"dshgo":1,...}`。 |
| 「只填 `http://host:3081` 即可连接」的入口 | **dsh-Go 没有这种连接方式**。远程连接只有 SSH（托管 DSH / 已有 DSH+登录令牌）、DSH Remote（账号登录 + Noise IK）、桌面版配对码三条路，每条都要凭据。 |
| token 由谁处理 | 引擎启动行 `dsh web: http://127.0.0.1:<port>/?token=…` 的 token 由**原生层**（本机）或**SSH 引导脚本**（远程托管）解析后交给 Flutter；Flutter 用 `GET /?token=` 换 cookie。桌面版网关把 DSH token **只在加密通道内**下发。没有任何组件替用户"自动注入 token"。 |
| 功能规模 | 11,698 条中文界面文案（`app/lib/l10n/app_zh.arb`），`app/lib/ui/` 40 个功能域目录。本文件 §1 列出 **204 条**用户可见功能（分组计数见 §1.14）。 |

---

## 1. 用户可见功能全量清单（按界面组织）

每条格式：`ID` ｜ 功能 ｜ 交互细节 ｜ 出处。出处路径均相对仓库根。

### 1.1 首启引导与「连接」页（O）

出处：`app/lib/ui/onboarding/`（`onboarding_flow.dart` `enum OnboardingStep { welcome, officialChannels, runtime, slim, appearance, access, apiKey, finishing }` L21）、`docs/guide/zh/03-engine-hosts.md`、`docs/guide/zh/10-settings.md`。

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| O-01 | 欢迎页 | 首次打开的品牌欢迎页；底部有匿名使用统计说明行（默认开启，可关）。 | `welcome_page.dart`、`usage_notice_row.dart` |
| O-02 | 官方渠道页 | 列出官方社群/下载渠道。 | `official_channels_page.dart` |
| O-03 | 运行方式三选一 | **本机**（写明所需存储与内存、`推荐`标签；内存/存储不足时写"不可用"并推荐远程）/ **远程主机**（"连接电脑或服务器上的 DSH"）/ **和角色聊天**（只用酒馆，什么都不装，以后启动直接进酒馆）。 | `runtime_choice.dart` `enum RuntimeOption { local, remote, tavern }` L19 |
| O-04 | 精简模式询问 | 选好本机/远程后问一次"要精简一点吗？"：`完整` 什么都不变；`精简模式` 再勾选要收起的（伙伴小屋/酒馆/桌宠/鲸屿卡片/社区）→ `收起所选`。 | `slim_step.dart`、`state/slim_mode_state.dart` |
| O-05 | 外观步骤 | 引导中选明暗与配色（同 S-11 的子集）。 | `appearance_step.dart` |
| O-06 | 能力与权限步骤 | "想让 DSH Go 帮你做哪些事"：逐项开启功能并走到系统权限（手机操控等）；可跳过。 | `access_step.dart` |
| O-07 | **连接 DeepSeek 页** | 四个动作：`用 DeepSeek 账号登录`（浏览器登录；仅本机运行环境）/ `用 API Key` / `其他渠道`（Base URL + Key）/ `稍后设置`。本机运行环境仍在解压时显示"就绪后自动打开 DeepSeek 登录"；App 切到后台时登录页等回来再开。 | `connect_page.dart`（类注释 L22-30；`_Choose` L225、`_SigningIn` L294、`_AwaitRuntime` L323） |
| O-08 | API Key / 渠道表单 | 直接填 DeepSeek API Key 即保存，无需引擎；其他渠道走渠道表单。 | `api_key_page.dart`、`ui/providers/provider_form_page.dart` |
| O-09 | 本机运行环境安装与进度 | 解压进度胶囊、失败卡片（重试 / 以安全模式启动 / 查看日志 / 导出诊断包）。 | `runtime_setup_page.dart`、`setup_progress.dart`、`local_install.dart` |
| O-10 | 引导框架 | 顶部细步骤条；仅首装有编号，升级/重置/只补 Key 不显示步骤条；返回键回到 root gate。 | `onboarding_scaffold.dart`、`ui/shell/root_gate.dart` |
| O-11 | 补装入口 | 之后随时：引擎页 `安装运行环境`，或切换主机时点 `本机`，装好自动启动。 | `ui/engine/engine_screen.dart` |

### 1.2 会话列表（左侧抽屉 SessionsDrawer）（L）

出处：`app/lib/ui/shell/sessions_drawer.dart`、`session_search_page.dart`、`visit_calendar.dart`、`talk_heatmap.dart`、`quick_panel.dart`、`app/lib/state/sessions_state.dart`、`session_deletion_state.dart`、`docs/guide/zh/01-chat.md`「整理对话列表与来过的日子」。

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| L-01 | 打开抽屉 | 聊天页左上角 `≡`，或**屏幕左缘右滑**；宽屏常驻侧栏（无手势）。抽屉为 `sheet` 层玻璃，带视差位移；跟手拖动，松手按速度弹到位。 | `home_shell.dart` `_openDrawer` L169、`_drawerGestures` L270；`sessions_drawer.dart` L359-361；`drawer_drag.dart` |
| L-02 | 切换模式键 | 抽屉顶部键 → `模式` 弹层：`工作` / `伙伴` / `酒馆` / `切换到网页界面`。 | `ui/modes/mode_switch.dart`（文件头注释 L1-5）；l10n `modeSheetTitle`/`modeWork`/`modeCompanionShort` |
| L-03 | 来过的日子 | 抽屉顶部 `来过 N 天` 标头 → 月度日历 + `过去一年的对话` 热力图 + 项目 GitHub Star 计数。 | `visit_calendar.dart`、`talk_heatmap.dart`、`state/visit_days_state.dart` |
| L-04 | 筛选 | 顶部按 `全部` / `运行中` / `待确认` / `未读` 筛选（已归档在搜索里找回）。 | `state/session_modes.dart`；l10n `shellUnread`/`shellArchived`/`shellPinned` |
| L-05 | 文件夹 | 文件夹行尾 `⋯`：按 `最近活动` / `创建时间` 排序；`新建文件夹` / `管理文件夹`（重命名、删除、`标记`+`颜色 N`）。 | l10n `shellFolders`/`shellSort`/`shellNewFolder`/`shellManageFolders`/`shellFolderColor` |
| L-06 | 会话行 | 标题、工作区、最后活跃时间、状态胶囊：运行中 / 待确认 / `N 条未读` / 已置顶 / 已归档 / 出错；子代理对话以父会话标题为返回键。 | `sessions_drawer.dart`；l10n `shellUnreadCount`/`shellPinned`/`hubSessionError` |
| L-07 | 长按会话菜单 | `置顶` / `重命名` / `移到文件夹`（或 `移出文件夹`/`移到其他文件夹`）/ `分享`（同一分享面板，默认范围整段对话）/ `多选` / `归档` / `永久删除`。 | l10n `shellPinFailed`/`shellRenameChat`/`shellMoveToFolder`/`shellArchive`/`shellDeletePermanently`；`ui/share/share_entry.dart` |
| L-08 | 多选模式 | 批量置顶/取消置顶、批量归档（`进行中的一轮会停止`）、批量删除；底部操作条；返回键退出多选。 | `home_shell.dart` `PopScope` L432-445（`selection.active` → `selection.end()`） |
| L-09 | 归档 | 停止进行中的一轮；**4 秒内点 `撤销` 可原样恢复**（切出 App 立即归档）；已归档对话在 `搜索对话` 里 `恢复并打开`。 | `session_api.dart` `archiveSession`/`unarchiveSession` L387-403 |
| L-10 | 永久删除 | 删除前先读 `/dsh-go/v1/sessions/deletion` 的 `supported`；不支持的主机提示 `这台主机不支持永久删除，可以先用归档`（不静默改为归档）；运行中需先停；挂定时任务的对话被主机拒绝；连同子代理对话一起删；工作目录/产出文件/分叉/分享保留；多选删除遇断线未确认会停掉剩余批处理。约 15 种失败原因各有文案。 | `packages/dsh_client/lib/src/session_deletion_api.dart` L12-13、L20-31、L46-53；l10n `shellDelete*` |
| L-11 | 新对话 | 抽屉 `新对话` 与聊天页右上角新对话键；**发出第一条消息时才建立对话**，只打开不留下空对话。新对话可选预设与工作区。 | `chat_header.dart` `onNewChat` L415；`ui/chat/new_chat_options.dart` |
| L-12 | 搜索对话 | `按标题查找` 或 `按标题和内容查找`（主机 FTS5 可用时），含已归档；空格分多个词；无结果提示换关键词；点结果直接打开。 | `session_search_page.dart`、`state/session_search.dart`；`session_api.dart` `searchSessionsPage` L445-458 |
| L-13 | 列表加载与空态 | 下拉刷新、加载更早；空态：`启动后显示你的对话` / `连不上「name」`（附 `启动引擎`）/ `新对话会出现在这里`；缺事件时仅前台可见列表补读。 | `state/session_list_refresh.dart`；l10n `shellChatsAfterStarting`/`shellHostUnreachable`/`shellStartEngine` |
| L-14 | 抽屉底部栏 | 当前主机名（点开 `切换主机`）；主机名左侧状态点 → 主机详情（名称/连接状态/网络路径/延迟测量；本机则进本机引擎页）；`设置` 齿轮（**长按 = 搜索设置**）；`全部功能` 圆键。 | `home_shell.dart` L496-498；`ui/remote/host_switcher.dart` |
| L-15 | 抽屉内横幅 | 账号通知卡、`重启后恢复` 横幅（`全部接着做` / `看看` 勾选要继续的对话）、用量升级提示。 | `account_notice_card.dart`、`auto_resume_banner.dart`、`usage_upgrade_notice.dart`；`session_auto_resume_api.dart` |

### 1.3 对话页（C）

出处：`app/lib/ui/chat/`（`chat_header.dart`、`composer.dart`、`chat_list.dart`、`chat_screen.dart`、`widgets/*`、`dock/*`、`render/*`）、`app/lib/state/chat_state.dart`、`docs/guide/zh/01-chat.md`。

**顶栏与输入区**

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| C-01 | 顶栏 | `≡`（开抽屉）、标题（点 = 重命名；子代理对话显示 `‹ 上级对话标题`）、状态行（`正在启动`/`正在连接`/`连接已断开`/`重新连接中`/`生成中`）、**模型胶囊**（宽屏在顶栏右侧，手机在输入框下方）、子代理/团队胶囊（有子代理在跑时小点亮）、语音通话键、新对话键。 | `chat_header.dart` L156-420；l10n `chatStarting`…`chatGenerating` |
| C-02 | 输入框 | 占位 `给 DSH 发消息…`。**全屏编辑**：长按输入框左侧 `+`，等它变成 `↑` 再松手；滑开手指取消；全屏里 Enter 只换行、发送快捷键不生效；`完成` 或返回保留草稿/引用/附件。 | `composer.dart`、`fullscreen_draft.dart`；l10n `chatComposerHint` |
| C-03 | 发送键三态 | 空闲 = 发送；生成中且输入框为空 = **停止键**（停当前这一轮，随后自动开始排队消息）；生成中且有文字 = 直接发送即**插话**。 | l10n `chatStopGenerating`、`chatGeneratingSteerHint`（`生成中 · 可直接插话`）、`chatStoppingTurn` |
| C-04 | 发送方式（插话/打断/队列） | **长按发送键** → `发送方式` 弹层：`插话`（不打断，AI 下一步会看到）/ `中断并发送`（停下当前任务，先处理这条）/ `排队`（本轮结束后发送）/ `接着说`（说的话加进草稿）。开了 `弹出工具栏动效` 时是输入框上方的玻璃胶囊工具栏。 | `widgets/send_mode.dart` `showSendModeSheet` L23、`SendModeToolbar` L74；`state/chat_state.dart` `enum SendMode { now, steer, queue, interrupt }` L29 |
| C-05 | `+` 面板 | 磁贴：`相册` / `拍照` / `文件`；下方按主机能力出现 `语音通话`、`生成`（媒体插件）、插件工具；`本对话` 区：`权限`、`计划模式`、手机操控开着时的 `确认方式`、系统操作确认、上下文占用。 | `widgets/plus_panel.dart` `enum AttachSource { gallery, camera, files }` L52、`showPlusPanel` L107、`_ThisChatCard` L310 |
| C-06 | 附件 | 每条消息最多 **9 个**附件；预览条可单个移除；缺相册/相机权限时提示去系统设置；单文件上限 200 MB（Remote/TURN 通常 20 MB）。 | `widgets/attachments.dart`；l10n `chatAttachmentLimit`、`chatAttachmentPermission` |
| C-07 | 语音输入 | 输入框无文字时**长按输入框或麦克风说话、松手停**；点麦克风开始听写、再点停止；有草稿时长按发送键 `接着说`，结果插入光标处；取消听写恢复原稿；识别结果填入输入框、不自动发送。识别来源：DeepSeek（账号或 Key）/ 系统 / 离线语音模型 / 其他云端。 | `ui/chat/voice/`、`app/lib/speech/`、`state/streaming_asr_state.dart`；l10n `chatListening`/`chatTranscribing`/`chatCancelVoiceInput`；`speech_api.dart` |
| C-08 | 斜杠指令 | 输入 `/` 弹出指令列表（`commands/list` + 内置指令）；常用：`/compact`、`/export`、`/plan`、`/goal`、`/permission`、`/new`、`/model`、`/features`、技能名如 `/phone-find-item`。指令结果以命令行卡片呈现，各指令有成功/失败/取消文案。 | `slash_palette.dart`、`widgets/command_row.dart`、`command_result_text.dart`、`state/commands_state.dart`；l10n `chatCommand*`；`session_api.dart` `executeCommand` L950-961 |
| C-09 | `@` 引用 | 输入 `@` 列出**文件/文件夹**（`fileReferences/list`）与**其他对话**（`sessionReferenceResolver/candidates`）；`↑/↓` 选择、Enter/Tab 插入、选中文件夹时 Tab 进入；Esc 先关列表。引用在输入框上方显示为 chip，可 `×`。 | `mention/*`；`references_api.dart` L107-114；l10n `chatMention*`、`chatQuote`、`chatRemoveQuote` |
| C-10 | 新对话建议 | 空对话页的聊天建议 chips（设置可关）。 | `empty_state.dart`、`empty_actions.dart` |
| C-11 | 模型 chip | 手机点进输入框后，输入框下方的模型名 → `选择模型`；也可输入 `/model`。 | `model_sheet.dart` |
| C-12 | 外接键盘 | 默认 Enter 换行、Ctrl+Enter / ⌘+Enter（含小键盘 Enter）发送；设置可改为 Enter 发送、Shift+Enter 换行；**生成中 0.5 秒内连按两次 Esc 停止本轮**；输入法组字/选词期间快捷键不触发。 | `composer.dart`；`settings/interface_page.dart` |
| C-13 | 连接态提示 | 未连接时占位 `连接引擎后即可发送`；发送需已连上且有文字或附件。 | l10n `chatConnectToSend` |
| C-14 | 待答问题输入模式 | 仅剩一个待答问题且无待审授权/附件/引用/生成模式时，输入框提示 `发送文字将回答待答问题`，直接发送即回答；否则是 `发送新消息`。 | l10n `chatAnswerMode`/`chatMessageMode`/`chatAnswerHint` |
| C-15 | 用户消息 | 玻璃质感用户气泡（主色调）；**长按自己已发的消息** → 文字工具栏 `编辑后重发`，`更多` 开完整菜单；失败发送显示 `未送达 · 已保留` + `编辑后重发`。 | `widgets/user_bubble.dart`；l10n `chatUnsent`/`chatFailedSubmission`/`chatEditAndResend` |
| C-16 | 未送达/撤回/排队的本地消息 | 插话显示 `插话中`（`插话 · 下一步生效`），排队显示 `排队中`（`排队中 · 本轮结束后发送`）；底部待发条可 `立即发送` / `改为插话` / `撤回`（内容回输入框，`已撤回，可修改后再发`）。 | `state/chat_state.dart` L1404、L2107（`sendNow`）、L2247-2279（steer/withdraw）；l10n `chatSteerNextStep`/`chatQueuedAfterTurn`/`chatWithdraw` |

**渲染**

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| C-17 | Markdown 正文 | `gpt_markdown`：段落、列表、引用、链接、脚注、告示块（`注意`/`提示`/`重要`/`警告`/`小心`）、任务列表。流式期间边写边出，未闭合标记由 `stream_repair` 修补。 | `render/markdown_body.dart`、`markdown_blocks.dart`、`markdown_split.dart`、`stream_repair.dart`；l10n `chatAlert*` |
| C-18 | 代码块 | 语言标签、`复制代码`、`自动换行`/`不换行` 切换、`re_highlight` 高亮、unified diff 视图、ANSI 色彩文本（非 SGR 序列剥离）、超长输出折叠、行范围 `第 a–b 行`。 | `render/code_block.dart`、`diff_view.dart`、`ansi_text.dart`、`long_text.dart`；l10n `chatCopyCode`/`chatWrapLines`/`chatUnwrapLines`/`chatToolLineRange` |
| C-19 | 表格 | 表头加粗（`table_syntax.dart` 在解析前把表头包成粗体）；可选 `表格底色`；`全屏查看`（双指缩放、左右滑动）。 | `render/table_syntax.dart`、`ui/common/*`、`state/table_tint_state.dart`；l10n `viewFullTable`/`viewFullChartHint` |
| C-20 | 数学公式 | `val_latex_flutter` 渲染，字号为正文的 1.2 倍（对齐 x-height）；解析失败静默回退为文本。 | `render/markdown_math.dart`（头注释）、`math_syntax.dart` |
| C-21 | Mermaid | 回复里显示可复制源码；点 `预览` 进全屏 WebView，由 Mermaid 自己画（CDN：npmmirror → jsDelivr → unpkg，`需要联网`）；图表源码不出手机。 | `render/mermaid_preview.dart`（头注释） |
| C-22 | `html` 围栏代码块 | 整页（doctype/`<html>`/`<body>`）写完即以网页打开；片段默认显示代码、头部有 `预览`；二者一键互换；页面在沙箱卡片运行（无桥、仅 https）；页面报错可一键 `让 AI 修复`。 | `render/html_block.dart`（头注释） |
| C-23 | 链接 | 外链系统打开；`dshgo://open/<page>` 打开 App 内页面（AI 回复可说"在这里打开"）；工作区相对路径与 `/api/…` 图片内联显示。 | `links/page_links.dart`（L1-13）、`links/link_router.dart`、`render/markdown_body.dart` |
| C-24 | 图片 | 内联；轻点全屏：双指缩放最高 8×、双击触点放大 2.5× 再双击还原；同一组附件/同一条回复/同一次工具输出左右滑切换；`保存到相册`、`分享`；长按图片菜单同上；加载失败 `轻点重试`；工具读图时内联预览与微缩图条。 | `widgets/image_gallery.dart`、`image_actions.dart`、`tool_images.dart`、`render/markdown_image.dart`；`widgets/message_menu.dart` `enum ImageAction { save, share }` L63 |
| C-25 | 思考块（过程折叠·思考） | `思考中`/`思考` 胶囊；模型思考时**固定高度显示最近 3 行**，点开全文再点收回；回复完成后按设置 `完成后收起过程` 收成一行；可选 `思考文字扫光` 动效；思考展开后可 `翻译`（思考过程翻译，可切回 `查看原文`）。 | `widgets/thinking_pill.dart`、`turn_process.dart`；`state/cot_translation_state.dart`、`cot_translation_api.dart`；l10n `chatThinking`/`chatThinkingActive`/`chatTranslate`/`hubSettingsCollapseSteps` |
| C-26 | 工具行/工具组（过程折叠·工具） | 每步一行：图标 + 名称 + 状态（`正在执行…`/`需授权后才能执行`/`已拒绝这次调用`/`N 个失败`）+ 输出摘要；完成后收进工具组；点开详情：`参数`/`输出`/`改动`/`错误` 页签；输出过长中间省略，`查看全部`/`复制全文`/`跳到末尾`/`回到开头`；文件搜索目录读不了时提示 `结果可能不全`。 | `widgets/tool_row.dart`、`turn_process.dart`、`tool_view.dart`、`output_page.dart`、`step_detail_page.dart`；l10n `chatToolRunning`/`chatOutputViewAll`/`chatSearchIncomplete` |
| C-27 | 改动卡片 | `改动了 N 个文件`（`还有 N 个文件`）→ `查看改动` → 差异页；行内 `path，新增 N 行，删除 M 行`，`新建` 后缀；注：`用 shell 命令改的文件不在这里`。 | `widgets/change_card.dart`、`diff_page.dart`；l10n `chatChangedFiles`/`chatFileChangeSemantics` |
| C-28 | 交付/生成文件卡片 | `交付了 N 个文件` / `生成了 N 个文件` → `全部 N 个文件`；每项：预览、`分享`、`存到「下载」`（`下载/DSH-Go` 文件夹）、`用手机上的应用打开`、`复制路径`、下载进度。 | `widgets/artifact_card.dart`、`artifact_preview.dart`、`ui/files/`；l10n `chatDeliveredFiles`/`chatSaveToDownloads`/`chatDownloadingPercent` |
| C-29 | 回答操作行 | 每条 AI 回答下方：`复制`、`分享`、`分叉`、`重新回答`、`⋯`（= 长按菜单）、`上一版回答`/`下一版回答`（有版本时）。 | `widgets/message_actions.dart`（L203-204）、`message_menu.dart` |
| C-30 | 长按 AI 回答菜单 | 底部弹层：顶部消息预览，然后两组。第一组（本条）：`复制`、`选择文字`、`引用`、`分享`、`朗读`、`再看一眼`（蜂巢）；第二组（开新对话）：`重新回答`、`从这里分叉`、`编辑后重发`，各带说明；末尾是插件追加项（按插件名分组）。长按并拖动选中一段文字后可直接 `引用` 该片段。 | `widgets/message_menu.dart` `enum MessageAction { copy, selectText, quote, share, readAloud, secondLook, regenerate, branch, edit }` L21、`showMessageMenu` L81、`message_selection.dart` |
| C-31 | 轻点消息 | 轻点任意消息在下方展开发送时间（AI 回复同时显示模型名），再点收起，不影响选字/链接/代码操作。 | `widgets/message_stamp.dart` |
| C-32 | 重新回答 | 仅对最后一条可用；生成中、有插话/排队、或提问带文件时不可用；`保留原回答，在同一对话里切换版本`。 | `state/regenerate.dart`、`state/reply_versions_state.dart` |
| C-33 | 编辑后重发 | 原消息回输入框修改（附件需重加），提示条 `返回原对话`；发送后新增一个版本并保留原版。 | 同上 |
| C-34 | 从这里分叉 | `在新对话中继续，原对话不变`（按事件序号 fork，带走提示条 `N 条排队消息未能带走`）。 | `messages_api.dart` `forkAt` L148；`session_api.dart` `forkSession` L416-423 |
| C-35 | 版本切换 | 两种操作产生的版本在同一对话条目里，`上一版回答`/`下一版回答` 切换，选中哪版从哪版续聊；删对话只删当前选中版本；版本索引只存本机。 | `state/reply_versions_state.dart` |

**审批、提问、失败**

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| C-36 | 授权卡（Approval） | 标题按动作：`允许运行这条命令？`/`允许写入这个文件？`/`允许修改这个文件？`/`允许打开这个网页？`/`允许联网搜索？`/`允许使用「name」？`；按钮 `允许本次`、`拒绝`，另有 `允许此类`（带规则）、`本对话都允许`；核对命令/文件/原因。 | `widgets/approval_card.dart`；l10n `chatApprove*`/`chatAllowOnce`/`chatAllowSimilar`/`chatAllowForChat`/`chatDecline`；`session_api.dart` `respondApproval` L743-746 |
| C-37 | 自动允许 | 选 `本对话都允许` 后输入框上方出现 `自动允许中` 胶囊（点它关闭；重启 App 恢复询问）；`自动允许命令`；顶部权限胶囊在 `完全权限`/`自动审查` 时常显，点它切换。 | `widgets/auto_approve_pill.dart`、`permission_pill.dart`；l10n `chatAutoApproving` |
| C-38 | 提问卡（UserQuestion） | `有个问题想问你`/`有 N 个问题想问你`；选项单选/`可多选`；`其他回答` 自写后 `提交`；`不回答`；回答后保留 `已回答` 回执；`有个待答问题时输入框可直接回答`（见 C-14）。 | `widgets/question_card.dart`、`question_reply_card.dart`；`session_api.dart` `answerQuestion` L749-753、`rejectQuestion` L757-765；`models.dart` `UserQuestion` L1085、`QuestionAnswer` L1127 |
| C-39 | 提问计时等待 | 主机 `wait.timed` 的提问显示倒计时（`userQuestions/attachWait` 认领）；超时转为 `continued`，可事后用 `userQuestions/answer` 补答并插话进对话。 | `session_api.dart` `claimQuestionWait` L769-770、`answerContinuedQuestion` L774-781 |
| C-40 | 失败回合 | 错误分类文案：API Key 无效/权限不足/余额不足/账号额度用完/请求太频繁/对话太长/模型不可用/超时/连不上/空回复/需新版引擎/登录失效，配 `换模型`/`重新登录`/`改用 DeepSeek 账号`；`请求失败，正在重试（n/max）`；失败回合可直接 `继续` 或 `重试`。 | `turn_failure_text.dart`、`state/turn_failure_text.dart`、`state/chat_error_text.dart`；l10n `chatErr*`；`conversation_continuation_api.dart` L11-20 |
| C-41 | 本轮被拦截/中断 | `本轮已被拦截`、`本轮已中断，或仍在其他引擎进程中运行`、`已中断`、`已达单次输出上限`。 | l10n `chatTurnBlocked`/`chatTurnEngineRestarted`/`chatInterrupted`/`chatOutputLimitReached` |
| C-42 | 回合脚注 | 模型名、`约 N tokens/秒`、`N 步`、缓存命中、每轮用量、`查看本轮轨迹`；`没在出字` 时也显示。 | `widgets/turn_footnote.dart`、`run_info.dart`；l10n `chatTokensPerSecond`/`chatTurnSteps`/`chatViewTurnTrace` |

**状态条、用量、时间线**

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| C-43 | Dock 状态条 | 输入框上方叠放：**待办条**（`正在：`/`下一步：`/`全部完成`、进度、展开/收起）、**目标条**（编辑/暂停/恢复/清除目标、`第 n / max 轮`、受阻）、**时间线条**（见 C-45）、**后台任务通知**；多张可 `收起状态条`、`展开`、`上一张`/`下一张`。 | `dock/dock_stack.dart`、`todo_bar.dart`、`goal_bar.dart`、`goal_sheet.dart`、`widgets/background_task_notice.dart`；l10n `chatTodo*`/`chatGoal*`/`chatDock*` |
| C-44 | 用量/配额显示 | 顶栏/脚注的 `上下文已用 N%` 环；`用量` 弹层：上下文占用、已用 tokens、`输入含缓存命中`、每轮用量、`DeepSeek 余额`、`订阅额度`（`主要额度`/`次要额度`，可 `刷新额度`）；`上下文将满，发送 /compact 可压缩`。 | `usage_sheet.dart`、`widgets/context_ring.dart`、`balance_widgets.dart`、`state/balance_state.dart`；l10n `chatKeyContextSemantics`/`activityUsage*`/`activityQuota*` |
| C-45 | 时间线（任务树与过程干预） | DSH 0.3.0+ 多步任务时输入框上方出现进度条（任务名 + 完成度）；点开 `任务`/`报告` 两栏：任务树状态（进行中/待开始/已完成/受阻/待你处理/还不确定的）；可对计划或单个任务 `暂停`/`恢复`、调 `优先级`、`留言`；`时间线编年`视图。 | `dock/timeline_bar.dart`、`timeline_sheet.dart`、`timeline_detail.dart`、`timeline_chronicle_view.dart`；`timeline_api.dart`、`timeline_models.dart`、`state/timeline_state.dart`、`timeline_actions.dart` |
| C-46 | 滚动与流式 | `回到底部`（有待确认时 `N 项待确认，回到底部`）；阅读列最大宽 720；流式出字节奏（`stream_pacer`/`stream_motion`）、`文字乱序出场` 动效；抽屉滑动时聊天不重建。 | `chat_list_follow.dart`、`chat_list_landing.dart`、`widgets/stream_pacer.dart`、`stream_motion.dart`；`ui/theme/shapes.dart` `readingWidth` |
| C-47 | 加载更早历史 | 向上翻页（`session/page`）；断线后先快照再用历史补洞。 | `session_api.dart` `history` L699-723、`_SessionWatch._fill` L1450-1475 |

**其他对话内元素**

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| C-48 | 子代理对话 | 顶栏胶囊写派出个数；子代理对话顶部 `一次性子代理，只能查看` 只读条；不显示模型选择（跟随上级）；左上返回键回上级。 | `widgets/read_only_bar.dart`、`state/agents_state.dart`、`agents_api.dart` |
| C-49 | 结果未知横幅 | `有工具调用中断、结果未知（可能已执行）`，先处理才能继续。 | `widgets/unknown_results_banner.dart`、`state/unknown_results.dart` |
| C-50 | 回复点赞/点踩 | 对回复评分并写备注（仅记日志，模型看不到）。 | `messages_api.dart` `messageFeedback/*` L190-229 |
| C-51 | 朗读（TTS） | 每轮回复下方 `朗读` 键（点一下读、再点停）；长按菜单里也有；读前自动去掉代码块、表格、链接地址；默认 DeepSeek 声音（`stella`/`tide`），未登录用 API Key，可换手机自带声音。 | `app/lib/speech/read_aloud.dart`、`deepseek_speech.dart`（桥 `/dsh-go/v1/speech/tts`，否则直连 `api.deepseek.com/v1/tools/tts`，L276、L197） |
| C-52 | 语音通话页 | 加号里 `语音通话`：直接说话、停顿即发送；回答边写边读；AI 说话时开口即打断（可关）；轻点中间光球跳过本段；`静音`/`挂断`/`免提`/`听筒`；确认与提问卡出现在通话页；右上角换 `通话背景`（深海/我的图片/伙伴）；默认 `后台保持通话`，通知栏显示通话状态与静音/挂断。 | `ui/speech/voice_call_page.dart`、`app/lib/voice/`、`state/voice_state.dart`、`voice_settings.dart`；判停模型 `smart-turn-v3.2` + `silero_vad`（`ASSETS.md`） |
| C-53 | `/compact` 压缩 | `正在压缩上下文…`，可取消（`正在取消压缩，等待主机确认…`）；`查询状态`/`恢复`；`已压缩 N 条历史记录（约 N tokens）`；各种失败态文案。 | `state/chat_compaction.dart`（`harness.remote.compaction.submit` L210）；l10n `chatCommandCompaction*`/`chatCommandCompacted` |
| C-54 | 计划模式 | 加号 `本对话` 里开关；`已进入计划模式`/`下一步起进入`/`已退出`/`已取消进入`；`计划评审` 作为提问卡的一种意图。 | `session_modes.dart`、`features_api.dart`；`runtime/patches/dsh-plan-mode.diff`；l10n `chatCommandPlan*` |
| C-55 | 目标 `/goal` | 设置/查看长期目标；`已有目标，请编辑或清除后再设置`、`已暂停目标`、`等待处理`；侧栏 `计划与目标`。 | `goals_api.dart`（`goals/get|create|edit|pause|resume|complete|clear`）、`dock/goal_*` |
| C-56 | 定时任务单独授权卡 | 新建/修改定时任务时单独弹确认卡（完整指令、规则、时区、实际触发时间）→ `授权 / Authorize`；2 分钟超时按拒绝；完全权限/自动审查/本对话自动允许都不能代替。 | `widgets/schedule_question_body.dart`、`ui/features/schedule_editor/`；`docs/guide/zh/18-schedules.md` |
| C-57 | 手机技能草稿卡 | 手机任务结束后输入框上方出现草稿卡（`收下`/`改一改`/`不要`）。 | `widgets/phone_skill_banner.dart`、`state/phone_skills_state.dart` |
| C-58 | 原生插件界面注入位 | 7 处：输入框按钮胶囊（点按只填入或执行，不直接发送）、状态条（多插件轮流）、消息菜单追加项、面板、加号面板工具、对话操作（右侧栏 `信息`）、回合尾注。可在插件详情逐处关闭。 | `ui/plugins/`、`app/lib/plugins/seams/`、`plugins/native/`；`docs/guide/zh/08-plugins.md`「插件的原生界面」 |
| C-59 | 可视化回复（dsh-ui） | 图表（折线/柱状/散点/雷达/仪表/热力/甘特/漏斗/瀑布/箱线/K 线）、函数图、对比卡、可点选项回答、计算器/小测验/计时器（后台到点提醒）/清单、`dsh-app` 网页小应用；边写边出；图表和表格全屏放大；长按卡片存图/分享/复制数据。 | `dsh_ui/*`（59 个文件）；`docs/design/dsh-ui-live-cards.md`、`dsh-ui-rich-replies.md` |
| C-60 | 媒体生成结果 | 标注 `AI 生成`、模型、比例、估算费用；图片下方 `保存`/`分享`/`重新生成`，更多 `编辑`/`复制提示词`/`详情`；审核未过 `修改`；加载失败 `重新加载`（只重读文件）；视频 App 内播放/暂停/拖动。 | `media/*`、`state/media_generation.dart`、`state/media_catalog.dart`；`runtime/media/dsh-media/` |
| C-61 | 生成模式 | 加号 `生成` → 输入框上方参数胶囊（如 `图像 · 3:4 · 2 张`）：类型/模型/比例/数量/清晰度，视频时长与声音；`×` 退出保留草稿；视频首张为首帧、第二张为尾帧；主机未装插件时 `在此主机上安装`。 | `media/*`、`composer.dart` |
| C-62 | 蜂巢同伴消息行 | 对话里其他 Agent 的来回消息。 | `widgets/peer_message.dart`、`packages/dsh_client/lib/src/peer_message.dart` |
| C-63 | 选择文字 | 长按菜单 `选择文字` 进入消息内选区，可拖动选择后 `引用`。 | `widgets/message_selection.dart` |

### 1.4 右侧快捷面板（QuickPanel）与对话详情（P）

出处：`app/lib/ui/shell/quick_panel.dart`、`app/lib/ui/session/`、`app/lib/ui/terminal/`、`state/quick_panel_state.dart`、`docs/guide/zh/01-chat.md`「左滑快捷入口与对话侧栏」、`16-terminal.md`。

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| P-01 | 左滑打开右面板 | 聊天页**从右向左滑**打开右侧面板（横向滚动的代码块/表格优先滚动内容；侧栏常驻的宽屏无此手势）；设置可关 `左滑打开`。 | `home_shell.dart` `_quickPanel` L104、`_onDragEnd` L221；`settings/interface_page.dart`、`settings/quick_panel_items_sheet.dart` |
| P-02 | 面板结构 | 打开着对话时分 `信息` / `插件` 两栏；右上角直达 `终端` 与 `对话详情页`。 | `quick_panel.dart`、`state/drawer_view_state.dart` |
| P-03 | 基本信息 | 完整标题（点它重命名）、`用时`、`步骤`、`改动文件`、`tokens/秒`、`上下文占用` 与 `已用 tokens`；点数字直达详情页对应页签。 | `session/conversation_overview.dart`、`conversation_panel.dart`；l10n `hubSession*` |
| P-04 | 快捷切换 | `工作区`、`执行在`（本对话在当前主机或已配 SSH 远程主机的指定目录执行）、`模型`、`思考深度`、`权限`、`计划模式`、`Agent 预设`、`主机`、`DSH 版本`；前四项可直接改。 | `session/exec_host_sheet.dart`、`state/session_tab.dart`、`exec_hosts_api.dart` |
| P-05 | GitHub PR 追踪 | 工作区为 GitHub 仓库且当前分支有 PR 时显示 `PR` 行（开/草稿/已关闭/已合并 + CI 圆点）；点开看失败检查（其余折叠至 100 项）、评审、合并状态或在 GitHub 打开；公开仓免登录（60 次/时）；私有仓 `登录 GitHub`。 | `session/pull_request_panel.dart`、`state/pull_request/` |
| P-06 | 状态卡片 | `进度`（目标与待办）、`后台任务`（运行中置顶，点看输出）、`子代理`；点标题进对话详情。 | `conversation_panes.dart` |
| P-07 | 插件栏 | 集中所有插件面板，多个时顶部切换；底部收纳勾选的快捷入口（默认 `插件`/`本机引擎`/`设置`，可勾选、拖动排序）。 | `quick_panel.dart`、`state/quick_panel_state.dart` |
| P-08 | 对话详情页 | 以页 / 半屏 / 侧栏三种形态出现；页签：`轨迹`（已结束轮次默认折叠并显示开始时间，点卡片跳回聊天对应轮，箭头展开步骤；`加载更早的轮次`）、`改动`、`文件`（浏览/搜索/上传/预览，AI 改动自动刷新）、`进度`、`上下文`、`子代理`（谱系树）、`后台任务`、`插件`。 | `session/session_detail_page.dart`、`conversation_panel.dart`、`session_artifacts.dart`、`workspace_files.dart`、`session_tab.dart`；`state/session_detail_state.dart` |
| P-09 | 终端页 | `全部功能 › 终端` 或面板直达。顶部 `终端` + 当前目录，页签行 = 主机上的常驻终端（每个独立，离开只是断开显示，关页签才结束进程）；键盘上方一行控制键（中断/退出/补全/方向，组合键先点修饰键）；点终端唤起软键盘；长按选字 `复制`；`更多` → `粘贴`/`唤起键盘`。 | `terminal/terminal_page.dart`、`terminal_api.dart`（`terminal/create|list|attach|write|resize|rename|close`） |
| P-10 | 工作区切换 | 侧栏点 `全部对话` 或当前工作区名；≥5 个工作区可按名称/路径/分组搜索，点结果才切换。 | `state/workspaces_state.dart`、`workspaces_api.dart` |
| P-11 | 轨迹/输出/差异页 | `trajectory_sheet.dart`、`output_page.dart`、`step_detail_page.dart`、`diff_page.dart`。 | 同左 |

### 1.5 设置页（S）

出处：`app/lib/ui/settings/`、`ui/settings/index/spots.dart`（`SettingSpot` 枚举 L71-111）、`index/settings_pages.dart`、`docs/guide/zh/09-appearance.md`、`10-settings.md`。

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| S-01 | 入口 | 抽屉底部 `齿轮`；**长按齿轮 = 搜索设置**；`全部功能` 末尾常用设置；网页模式下点 App 标志 → `App 设置`。 | `settings_screen.dart`、`settings/search/` |
| S-02 | 分组与状态 | 六组：`AI` / `能力` / `外观` / `通用` / `主机` / `帮助与关于`；进入子页的每一行右侧显示当前状态值。 | l10n `hubGroup*`；`settings_widgets.dart` |
| S-03 | 搜索设置 | 输入中英文名或常见说法（`深色`/`保活`/`别问我`/`api key`），改过名的旧称也能搜到；点结果直达对应行；搜不到交给 AI 在新对话里回答。 | `settings/search/`、`index/spot_anchor.dart` |
| S-04 | 顶部卡片 | DeepSeek 账号或 API Key + 余额（→ 账号页）；底行本机引擎状态（→ 本机引擎页）；未装本机且在用远程时显示当前远程主机；下方 `鲸屿 · 专属 3D 小屋` 入口。 | `settings_screen.dart`、`ui/account/` |
| S-05 | AI 组 | `模型`、`Agent 渠道`、`权限`、`个性化`（`个人偏好` 仅本机引擎、`可视化回复` 仅本机引擎、`Agent 预设`）、`回复偏好`、`Agent 预设`。 | `SettingSpot { hub, models, agentChannels, permission, personalization, replyPrefs, agentPresets }`；`ui/providers/`、`ui/features/permission_page.dart`、`personalization_page.dart`、`reply_prefs_page.dart`、`agent_presets_page.dart` |
| S-06 | 能力组 | `手机操控`（含 `应用名单`/`始终允许`/`Android Shell`/`不打扰模式`/`手机技能`/`解除限制`）、`系统操作`、`Linux 环境`（iOS）、`联网搜索`、`图像与视频`、`插件`（部分插件在此组下加独立设置项）。 | `SettingSpot { phone, phoneAppRules, phoneAlwaysAllow, phoneAndroidShell, phoneDnd, phoneSkills, phoneUnlocks, systemActions, linuxEnvironment, webSearch, media, plugins }` |
| S-07 | 外观组 | `主题`、`宠物`。 | `SettingSpot { appearance, pets }` |
| S-08 | 通用组 | `界面`（`精简模式`、`模式`与首页、`聊天建议`、`外接键盘按 Enter 发送`、`表格底色`、`左滑快捷入口`、`声音与触感`：触感反馈/回复输出时轻震/界面音效/启动音、`手机布局`、`打开网页版`、网页版显示与发送）、`语言`、`通知`、`语音`、`性能`、`后台运行`、`系统权限`、`隐私与分享`。 | `interface_page.dart`、`language_tile.dart`、`notification_settings.dart`、`voice_settings_page.dart`、`performance_page.dart`、`background_guide_page.dart`、`system_access_page.dart`、`privacy_page.dart`、`slim_mode_section.dart` |
| S-09 | 主机组 | `本机引擎`、`远程主机`、`引擎参数`（`运行`：子代理/Agent 循环/命令执行；`插件`：插件清单及各插件自有设置）。 | `ui/engine/`、`ui/engine_settings/`、`direct_engine_settings.dart`；`engine_settings_api.dart` |
| S-10 | 帮助与关于 | `使用帮助`（把"这个 App 能做什么"带入新对话）、`社区`、`诊断`、`关于 DSH Go`（版本 `x.y.z (build)`、`检查更新`、`自动检查更新`、`安装路线`、`给 DSH Go 点个 star`、`开源许可`、鲸屿铭牌与卡片）。 | `about_page.dart`、`diagnostics_page.dart`、`stargazer_plaque.dart`、`voxel_badge.dart`、`ui/update/` |
| S-11 | **主题**（六套主题色） | `明暗`：`浅色` / `深色` / `跟随系统`（默认）。`配色`：**雾蓝、黛青、暮紫、松石、琥珀、石墨**，或 `自定义`（拖色相条 / 点推荐色）；Android 12+ `跟随壁纸`（取壁纸颜色，Android 专有 `dsh/dynamic_color`）。`功能图标`：扁平双色 / 极简几何 / 玻璃渐变。`桌面图标`：雾蓝 / 夜幕 / 霜白 / 墨（另有 `图片快捷方式`：选图、拖动/双指缩放、起名、`添加到桌面`）。`启动画面`：默认（约 4 秒小鲸鱼跃水动画，减少动画时静止图标）/ 自定义（图片、动图 ≤8 MB、视频 ≤30 MB；`适配方式`、`背景色`、`预览`、`播放声音`）。`壁纸`：默认 / 自定义（PNG/JPEG/WebP/GIF ≤15 MB，MP4 ≤30 MB；`调整位置`、`模糊`、浅色`提亮`/深色`压暗`、`视频声音`、`播放视频`；自定义壁纸下气泡/卡片/行内代码/表格表头柔化融合）。`主题包与主题工作室`：内置预设、导入/导出 `.zip`、背景渐变与纹理、浮起表面预设、渐变用户气泡、玻璃助手卡片、渐隐分割线、气泡最大宽度、撤销/模板/随机配色/和谐调色；创意工坊 `临时预览`/`应用到全 App 试看`/`直接安装`。 | `settings/appearance/`、`app/lib/themes/`、`ui/theme/`、`ui/wallpaper/`、`state/appearance_state.dart`、`state/wallpaper_state.dart`、`state/app_icon_state.dart`、`app/launch/`、`docs/design/theme-packs.md` |
| S-12 | 对话字号 | 输入 8–32（如 12.5），`预览` 后 `保存`；`恢复默认` = 16；内容仍跟随系统字体缩放，不影响顶栏和输入框。 | `chat_text_size_tile.dart` |
| S-13 | 完成后收起过程 | 默认开；AI 回答完成后思考与工具调用收成一行。 | `reply_prefs_page.dart`；l10n `hubSettingsCollapseSteps`/`hubSettingsCollapseStepsHint` |
| S-14 | 通知 | `允许通知` 后勾选：`一轮完成`、`出错或被停下`、`等你确认`、`向你提问`、`显示实时活动`（状态栏/灵动岛）；`发送测试通知`；系统关闭时的逐项提示。 | `notification_settings.dart`；l10n `pluginsAllowNotifications`/`pluginsSendTestNotification`/`pluginsApprovalNotificationsOff`/`pluginsDoneNotificationsOff`/`pluginsFailedNotificationsOff` |
| S-15 | 语音 | `朗读的声音`（回复朗读/伙伴小屋/语音通话共用）；识别方式 `自动`/`DeepSeek`/`系统`/`语音模型`/`其他云端服务`；离线语音模型下载；通话 `通话背景`/`插话打断`/`停顿多久算说完`/`口语回答`/`默认免提`/`思考提示音`/`后台保持通话`。 | `voice_settings_page.dart`、`remote_speech_settings.dart`、`state/voice_settings.dart`、`voice_model_state.dart` |
| S-16 | 性能 | `自动` / `完整` / `轻量`（调玻璃模糊与动效）；`动效细节`：`渐进边缘模糊`、`思考文字扫光`、`文字乱序出场`、`弹出工具栏动效`；`刷新率`（自动/最高/系统；iPhone 不显示）。 | `performance_page.dart`、`state/adaptive_layout_state.dart`、`ui/theme/motion.dart`（`AppMotion` 门控） |
| S-17 | 后台运行 | 电池优化指引、保留 `引擎运行中` 通知、最近任务锁定；`静音音频保护`、`后台定位保护`（均默认关）；未配好时右侧 `需设置`；iOS 持续任务/音频保护/定位保护。 | `background_guide_page.dart`、`app/lib/runtime/background_*`、`app/lib/notify/background_*` |
| S-18 | 系统权限 | 逐项列出功能用到的系统权限及状态，可跳系统设置。 | `system_access_page.dart`、`ui/access/` |
| S-19 | 隐私与分享 | `我的分享链接`、`分享配置`（勾选设置/插件/工坊作品/技能/个人偏好 → 链接、二维码或文件）、`发送匿名使用统计`（默认开）、`向 DeepSeek 上传对话日志`（主机提供时）。 | `privacy_page.dart`、`ui/share_hosted/`、`ui/share_code/`、`app/lib/usage/` |
| S-20 | 语言 | `跟随系统` / `简体中文` / `English`（App 内置 zh/en/ja/ru/es/ko 六语界面）。 | `language_tile.dart`、`state/locale_state.dart`、`app/lib/l10n/` |
| S-21 | 精简模式 | 可收起：`伙伴小屋`、`酒馆`、`桌宠`、`鲸屿卡片`、`社区`；收起后从侧栏/模式/设置/全部功能/小技巧里消失，数据保留。 | `slim_mode_section.dart`、`state/slim_mode_state.dart` |
| S-22 | 权限页 | `当前对话`（有对话时显示）、`新对话默认`：`仅可查看` / `工作区内修改` / `完全权限`（选完全权限前确认 `开启完全权限？`）、`访问手机文件`（仅本机引擎，挂载到 `/sdcard`，开关会重启引擎）、`手机操控确认`。 | `ui/features/permission_page.dart`、`state/settings_state.dart`、`permission_default_repair.dart` |
| S-23 | 模型与渠道页 | `新对话默认（上次选择）`：`沿用上次` / `固定默认`（保存后回读确认）。渠道三组：`官方`（DeepSeek → 账号页；官方 ChatGPT 登录）、`订阅`（ChatGPT/Claude 订阅登录、`退出登录`）、`自定义`。`添加渠道`：`兼容协议` OpenAI/Anthropic/Responses、Base URL、API Key、名称（留空用域名）、`获取模型`、`手动添加` 模型 ID。模型设置：`名称`、`上下文长度`（默认 256K，32K–1M 或自填）、`最大输出`（32K）、`输入类型`（文本 / 文本和图片）、`思考`（勾选可选档位）。渠道详情：`测试连接`、编辑（铅笔或 Key 行）、`删除渠道`。 | `ui/providers/providers_page.dart`、`providers_api.dart`（`settings/describe`/`settings/mutate`、`llm/discoverModels`、`llm/listConfigurableProviders`）、`model_defaults_state.dart` |
| S-24 | 账号页 | `用 DeepSeek 账号登录`、`DeepSeek API Key`（`更换 Key`/`清除`）、余额与充值、订阅登录、账号通知。 | `ui/account/`、`state/account_api.dart`（`account/getState` L308、`account/startSignIn` L363、`account/getBalance` L388）、`subscriptions_api.dart`（`appAuth/*`） |
| S-25 | 诊断页 | 查看环境、`导出诊断包`、`让 AI 看诊断`、`自动故障分析`（默认关）、输入法诊断、`开发者选项`（tawcroot 加速启动 / 直接启动本机引擎）。 | `diagnostics_page.dart`、`app/lib/diagnostics/` |
| S-26 | 更新 | `有新版本` → `更新内容` → `立即更新` → 下载校验 → `安装`；`跳过这个版本`；`安装路线`：系统安装 / Shizuku / 本机 ADB / `导出安装包`；`自动检查更新`（24 小时内不重复）。 | `ui/update/update_sheet.dart`、`update_launch_check.dart`、`app/lib/update/`；`docs/design/delta-update.md` |
| S-27 | 彩蛋 | 隐藏彩蛋弹层。 | `easter_egg_sheet.dart`、`state/easter_egg_state.dart` |

### 1.6 主机、远程与连接（H）

出处：`app/lib/ui/remote/`、`app/lib/state/hosts_state.dart`、`connection_state.dart`、`unified_hosts.dart`、`app/lib/remote/`、`docs/guide/zh/03-engine-hosts.md`。

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| H-01 | 切换主机 | 抽屉底部点主机名 → `切换主机`：`本机` 或一台远程主机；没有远程主机时 `连接电脑或服务器`，已有则 `管理远程主机`。打开 App 连回上次主机；远程主机页可关 `连接上次使用的主机`。 | `remote/host_switcher.dart`、`state/hosts_state.dart`（`ActiveHostController` L447、`RemoteAutoConnectController` L329） |
| H-02 | 主机详情 | 点主机名左侧图标：远程显示主机名、连接状态、当前网络路径，支持时可手动测延迟；本机打开本机引擎页。 | `remote/host_status.dart`、`network_details_sheet.dart`、`link_progress.dart` |
| H-03 | 远程主机页 | 顶部账号卡（登录方式 + `退出`）；主机列表（在线状态，点不在线的再查一次）；右上角刷新；`已登录的设备`；`对话备份`；`精简历史`；`SSH 主机` 区（`添加 SSH 主机`）；`连接设置`；`网页控制台`。 | `remote/remote_screen.dart`（L206-340）、`devices_page.dart`、`session_backup_page.dart` |
| H-04 | **添加/编辑 SSH 主机** | 表单：`基本信息`（名称可空、主机、用户名、端口默认 22）、`验证`（`密码` ｜ `私钥` + `从文件导入` + `私钥密码（可选）`；已保存时显示 `已保存…（留空保持不变）`、显隐切换）、`连接方式` 三选一：`仅 Agent`（不连 DSH）/ `托管 DSH`（+ `启动命令` 默认 `dsh web`）/ `已有 DSH`（+ `远端 DSH 端口` + `DSH 登录令牌`）、`工作目录（可选）`、`SSH 压缩`（默认开）、蜂巢 TOFU 开关；`测试连接` → 首次 `信任这台主机？`（核对指纹）→ `信任并连接`；`保存`；`删除这台主机`；`重启托管 DSH`；`重置` 主机密钥。 | `remote/ssh_host_form.dart`（L523-789）、`host_key_dialog.dart`、`remote/ssh/ssh_host_config.dart`（`SshHostConfig` L16-34、`enum SshDshMode { managed, attachOnly, none }` L10） |
| H-05 | 连接失败处理 | 远程主机页按原因给出 `重新连接` / `重新登录` / `重新信任` 按钮；文案覆盖：指纹变化、令牌被拒（不自动重启）、远端端口连不上、未装 dsh、共享实例不替换等。 | `remote/remote_screen.dart` L441-530；l10n `remoteErr*` |
| H-06 | 网络详情 | 点连接卡或网络标签：实际路径（`LAN 局域网`/P2P/TURN/Relay）、连接耗时、往返延迟、回落原因、ICE 候选的 IP 版本与 UDP/TCP（不显示原始 IP）。 | `remote/network_details_sheet.dart`、`app/lib/remote/network_watch.dart`、`link_status.dart` |
| H-07 | DSH Remote 登录 | 选登录方式（如 `使用 GitHub 登录`）或 `在浏览器中登录`；自托管服务器可 `邮箱密码` 登录；首次连接核对身份指纹 → `信任并连接`；`扫码配对电脑`（相机/相册/粘贴配对链接，8 位验证码）。 | `remote/relay_login_sheet.dart`、`pairing_page.dart`、`app/lib/remote/relay/`、`packages/dsh_remote/lib/src/account/remote_account.dart`、`pairing/device_pairing.dart` |
| H-08 | 已登录的设备 | 列出登录过这台主机的手机/电脑/浏览器（含当前设备、在线状态、最近登录时间），可 `退出登录`。 | `remote/devices_page.dart`、`device_hub_api.dart`（`deviceHub/list` L208、`deviceHub/requestLogout` L224、`deviceHub/presence` 流 L233） |
| H-09 | 对话备份与恢复 | `备份到手机`（选工作区 + 单条或整个工作区）→ 切到目标主机 → 恢复；加密保存；`待核对的恢复`（`查询`/清除）。 | `remote/session_backup_page.dart`、`app/lib/remote/session_backup/`、`packages/dsh_remote/lib/src/session_transfer.dart` |
| H-10 | 精简历史 | 默认关；开启后 Remote 主机把历史工具参数与输出转摘要；切换主机后生效。 | l10n `remoteCompactHistoryHint`；`remote_account.dart` `remote.history.configure` L1490 |
| H-11 | 桌面版配对 | `扫描电脑上 DSH Go 显示的二维码，或粘贴它的配对链接`；支持桌面配对码与 DSH Remote 二维码自动识别；`仅局域网` 标记与跨网提示。 | `remote/pairing_page.dart`、`app/lib/remote/computer/`、`packages/dsh_remote/lib/src/gateway/`、`computer_api.dart`；`docs/design/desktop.md` |
| H-12 | Remote 主机网页版 | 需插件 ≥0.6.6；内置页面免登录，落在首页；一次性访问凭据；`重试`；`人太多了，请稍后重试`。 | `remote/remote_web/`、`state/remote_web_state.dart`、`packages/dsh_remote/lib/src/dsh_web.dart` |
| H-13 | 外部 Agent 主机 | `Agent 设置`、`Agent API Key`（列表/添加/编辑/登录方式）、`模型渠道`（Claude/Codex/agy/Pi/Gemini/OpenCode/自定义 ACP）、`指令文件`、`清单`（MCP/技能/子代理）、`自定义 ACP`、Agent 聊天页（模型、权限模式、用量弹层、指令面板）。 | `remote/agent_*`、`remote/channels/`、`remote/agents_page.dart`、`ui/chat/agent_chat_screen.dart`；`agent_backends_api.dart`、`agent_host_ops.dart` |
| H-14 | 本机引擎页 | `启动` / `停止`（先确认）/ `重启`；`打开 App 时自动启动`（默认开）；`自动进入安全模式`（连续两次启动失败）；`以安全模式启动` / `恢复正常模式`；`日志`（实时输出）；`安装运行环境` / `重置运行环境`（可选保留界面配置和技能/保留已装插件和设置）/ `卸载运行环境`；`启用工作区索引救援`；`开放工作区共享` / `Ubuntu 根目录（维护模式）` / `在文件管理器中查看`；分层引擎更新。 | `ui/engine/engine_screen.dart`、`ui/engine/file_sharing_settings.dart`、`file_sharing_actions.dart`、`root_maintenance_banner.dart`、`app/lib/runtime/runtime_state.dart`、`ui/safe_mode/`、Android `runtime/RuntimeController.kt` |

### 1.7 插件页（G）

出处：`app/lib/ui/plugins/`、`packages/dsh_client/lib/src/plugins_api.dart`、`plugin_config_api.dart`、`docs/guide/zh/08-plugins.md`。

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| G-01 | 插件页结构 | 两个页签 `已安装` / `插件市场`；顶部写 `安装到：本机` 或主机名；安全模式/Remote/未连引擎时写明原因；下拉或右上角刷新。 | `plugins/plugins_screen.dart` |
| G-02 | 已安装 | 两组：你装的插件 / `DSH 官方`组件（部分需先点 `获取`）；每行 `启用` 开关；详情里 `设置`、`更新`、`卸载`；`从本地导入`（仅 Android 本机，`.tgz` ≤32 MB、解压 ≤128 MB，需 `dsh.bundle`，同名拒绝）；卸载 4 秒 `撤销`。 | `plugins_api.dart`（`pluginManager/listBundles|listPlugins|setBundleEnabled|setPluginEnabled|installBundle|removeBundle|inspect|cancelInstall|waitForInstall|registries`） |
| G-03 | 插件市场 | 首次进入 `插件市场风险提示与免责声明`（`我已阅读，进入市场` / `暂不进入`）；两个视图：`DSH Go 市场`（官方/适配 DSH Go 筛选，`提交插件`，缓存 6 小时）与 `社区目录`（DSH Market Pro / dshfind，`显示网页版插件`）；搜索、`排序`（默认/热门/最多安装/最多赞/最新）、分类、多选标签；`重置筛选`。 | `plugins/market_tab.dart`、`state/plugins_state.dart`、`state/market_stats.dart`、`market/` |
| G-04 | 插件详情 | 介绍、`适配能力`、来源、所需 DSH 版本、安装量、`赞`、`标签`、风险标记、`大家怎么看`口碑短签、最低 App 版本、截图、双语介绍、分享链接；`安装到…` / `更新到…` / `卸载`；构建脚本被拦时 `允许构建脚本并重试`；安装前核对 npm 摘要；中高风险先列原因再确认。 | `plugins/plugin_detail_sheet.dart`、`engagement_widgets.dart` |
| G-05 | 重启提示 | 需要重启时：本机 `重启引擎` / `稍后`；远程主机提示到那台电脑重启；Remote 下只能开关，安装/卸载给 `获取安装命令`/`获取卸载命令`。 | `state/plugin_reload.dart`、`plugin_load_status.dart` |
| G-06 | 连接器与 MCP | 官方连接器（飞书/钉钉/Notion 等）账号登录；MCP 服务器状态（已连接及工具数 / 连接中 / 需要授权 / 缺少凭据 / 已停止 / 出错）；`测试连接` / `重启`；自定义 MCP 服务器表单与 `高级` 页；主机设置里的 MCP 服务器。 | `plugins/connectors_page.dart`、`official_connectors.dart`、`connector_accounts.dart`、`plugins/mcp/`；`connectors_api.dart`、`custom_mcp_api.dart`、`mcp_servers_api.dart` |
| G-07 | 插件原生设置页 | schema 驱动表单（开关/选项/文本/数字）；有的选好即生效，有的需底部 `保存`（`未保存` → `已生效`）；只能在网页版编辑的行标 `在网页版编辑此项`；锁定/只读/断线时不可改。 | `plugin_config_api.dart`（`/dsh-go/v1/plugin-config`）、`state/plugin_config/` |
| G-08 | 原生界面位置开关 | 详情里逐处关闭某个显示位置；`原生界面` 页看运行状态与问题；首次读取输入框/剪贴板/某条回复先询问 `允许`。 | l10n `plugslotsWantsMessage`；`app/lib/plugins/seams/` |
| G-09 | Cordis 页 | 动态运行器清单、`停止`、`undefine`。 | `ui/cordis/`、`cordis_api.dart`（`dynamicCordisRunner/inventory|stopFromPanel|undefineFromPanel`） |
| G-10 | Web 岛屿 | 插件 WebView 沙箱面板。 | `plugins/islands/`、`app/assets/islands/` |

### 1.8 「全部功能」目录（F）

出处：`app/lib/ui/features/feature_catalog.dart`、`all_features_page.dart`、`docs/guide/zh/14-all-features.md`。

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| F-01 | 入口 | 对话列表底部圆键，或对话中输入 `/features`；按六组排列：当前对话 / 自动化 / 插件 / 社区与分享 / 工具 / 设置。 | `features/all_features_page.dart` |
| F-02 | 当前对话组 | `对话详情`、`产出的文件`、`文件`、`终端`、`导出对话日志`（ZIP）、`后台任务`、`计划与目标`、`技能`、`子代理`、`引用`；需先打开对话，否则提示 `还没打开对话`。 | `session_export.dart`（`GET /api/session.export?sessionId=…&includeDescendants=true` L35）、`features/jobs_page.dart`、`skills_page.dart`、`session_export_page.dart` |
| F-03 | 自动化组 | `定时与周期任务`（见 X-05）。 | `features/schedules_page.dart` |
| F-04 | 插件组 | `插件管理与市场`、`Cordis`、`智能体团队`、`思考过程翻译`、`语音输入`；带原生界面的插件在组末尾追加自己的面板。 | 同 G、X-06 |
| F-05 | 社区与分享组 | `论坛`、`社区`、`DS Bot`、`分享配置`。 | `ui/forum/`、`ui/community/`、`ui/bots/`、`ui/share_code/` |
| F-06 | 工具组 | `搜索对话`、`工作区`、`网页版`。 | 同 L-12、X-02、X-12 |
| F-07 | 设置组 | 直达常用设置页（模型、权限、手机操控、远程主机），底部进全部设置。 | `settings/index/settings_pages.dart` |

### 1.9 其他页（X）

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| X-01 | 工作区页 | 列表按置顶/分组/其余排列，显示路径与对话数；≥5 个可搜索；点一项开操作面板：`重命名工作区`、置顶/取消、`移入分组`、`在该目录新建对话`、`从 DeepSeek 导入对话`（账号导入或选导出 ZIP）、`移除工作区`（文件夹与对话保留）；`添加工作区` 选主机目录后自动设为当前。 | `ui/workspace/workspaces_page.dart`、`workspaces_api.dart`、`deepseek_import_api.dart` |
| X-02 | 文件页 | 按目录浏览、按名搜索、向工作区根上传；点文件 App 内预览：文本/代码/Markdown/表格、图片（缩放/分享/保存）、网页 HTML 与 SVG、音频视频、ZIP 目录；不能预览的可分享/保存/其他应用打开。 | `ui/files/files_page.dart`、`files_api.dart`（`workspaceFiles/list|read|readBytes|stat`、`/api/file`） |
| X-03 | 后台任务页 | 查看后台命令输出，随时 `停止`。 | `features/jobs_page.dart`、`features_api.dart`（`job/list`、`job/follow`、`job/kill`） |
| X-04 | 定时任务页 | 按 `已开启`/`已结束` 筛选，搜名称/指令/规则；显示规则与下次运行时间；`新建`（名称、指令、运行时间；需先打开普通对话）、点开看 `规则`/`指令`/`运行历史`，`编辑`/`立即运行`/删除；已结束不可改；单独授权（见 C-56）。 | `features/schedules_page.dart`、`schedule_editor/`、`features_api.dart`（`schedule/catalog|history|update|delete|run|edit`）、`schedule_list_api.dart` |
| X-05 | 子代理页 / 智能体团队页 | 团队页三栏：`成员`（负责人/当前，点进对话）、`任务`（待办/进行中/完成；状态、依赖、写入范围、`写入范围重叠`）、`消息`（成员互发，`重试`）；`开启团队模式`/`关闭团队模式`；旧主机的降级文案。子代理设置：运行限制（层数、并发）、模型选择。 | `ui/agents/team_page.dart`、`agent_team_api.dart`（`agentTeams/setEnabled`、经 `session/control` 读任务板）、`engine_settings_api.dart` |
| X-06 | 技能页 | 技能目录与变更通知；在对话里以 `/技能名` 调用。 | `features/skills_page.dart`、`features_api.dart`（`skills/list`） |
| X-07 | 分享面板 | 从回答操作行 `分享`、长按会话 `分享` 或交付文件菜单进入。步骤：① 范围 `这条回复` / `选中消息`（`调整` 增减，长按拖动选一段）/ `整段对话`；② 包含 `思考过程` / `工具调用` / `图片`（默认全含；预览卡随之更新，下方显示消息条数与 `密钥已隐藏`）；③ 方式 `链接` / `图片` / `文件` / `文字`。链接：端到端加密，`有效期` 7 天 / 30 天（默认）/ 永久，`生成链接` → `复制链接` / `二维码` / `分享` / `停止分享`（4 秒 `撤销`）。图片：模板 `纸张` / `玻璃` / `卡片`（未选时按主题明暗取浅色/深色默认版；`ShareTemplate { light, dark, paper, glass, card }`），可选显示 `提问` 与 `模型与过程`，`保存图片` / `分享`。文件：`对话文件`（`.dshgo`）/ `网页`（离线可开）/ Markdown，可 `预览`、`保存`（`下载/DSH-Go`）、`分享`。文字：这条回复发原文，否则发 Markdown 文字稿。链接与文件内容上限 4 MB。脱敏：Key、令牌、网址密码、主目录用户名 → `~`。 | `ui/share/share_panel.dart`、`share_panel_pages.dart`、`share_card.dart`、`share_image_page.dart`、`share_export.dart`、`share_content.dart`、`share_gallery.dart`；`app/lib/share_code/`（`conversation_redact.dart`）、`app/lib/share_hosted/`（AES-256-GCM，密钥仅在 `#k=`）；l10n `viewShare*`/`viewTemplate*`/`viewLink*`；`docs/design/sharing.md` |
| X-08 | 我的分享链接 | 列出本机生成的链接与到期时间；删除只能在本机；删除 4 秒 `撤销`；过期链接保留 30 天。 | `ui/share_hosted/hosted_links_page.dart` |
| X-09 | **对话回放** | 打开 `.dshgo` 文件或分享链接进入只读回放：顶栏 `‹` · 标题 · `全文`；控制胶囊 `▶/⏸`、进度条（可拖动）、`0:42 / 3:10`、`倍速 n×`（**1× / 2× / 4×** 循环）；播完 `重新播放`；对话用聊天自己的行绘制（含待办/目标条）；底部 `接着聊`（新建对话并附 Markdown 文字稿，输入框预填一句，检查后再发）。分享前的预览没有 `接着聊`。 | `ui/replay/replay_page.dart`（头注释 L1-9；`static const speeds = [1, 2, 4]` L73）、`replay_timeline.dart`、`replay_frame.dart`、`continue_chat.dart`、`replay_list.dart`、`replay_scope.dart`、`conversation_out.dart`；网页版查看器由 `app/tool/make_replay_viewer.py` 从 `site/share/` 生成（`share_code/replay_viewer.g.dart`） |
| X-10 | DS Bot | 每个 Bot 有职责、对话和记忆；单聊/群聊；`引用片段`；`工作目录`（含 `团队工作区`/`每位 Bot 各自的目录`）；`复制 Bot`；不支持手机接口时 `在网页版打开`/`重试`。 | `ui/bots/`、`dsbot_api.dart`（`/api/bot/*`） |
| X-11 | 蜂巢 | Agent 互通、群、看板；拉群；对话里的来往。 | `ui/hive/`、`state/hive_state.dart`、`packages/dsh_client/lib/src/hive/`、`hive_watch.dart` |
| X-12 | **网页模式** | 首页选 `原生` / `网页`；或抽屉 `切换模式` → `切换到网页界面`；切换时带上当前对话（Remote 主机例外落在首页）；WebView 左上角 App 标志开 DSH 菜单：`切回原生界面` / `App 设置` / `切换主机`；`手机布局` 重排网页版（窄屏侧栏收进页头菜单键）；`只打开一次网页版`；网页版自己的显示与发送选项存主机。 | `ui/web/mode_home.dart`、`dsh_web_launcher.dart`、`state/ui_mode_state.dart`、`state/web_target.dart`；`docs/guide/zh/05-web.md` |
| X-13 | 论坛 / 社区 | Discourse 论坛（登录、通知、发帖）与社区页（交流群、论坛入口）。 | `ui/forum/forum_home_page.dart`、`app/lib/forum/`、`ui/community/` |
| X-14 | 思考过程翻译 | 展开思考后点 `翻译`；设置里可配目标语言与服务（`cotTranslation/limits|translate`）。 | `cot_translation_api.dart`、`state/cot_translation_state.dart` |
| X-15 | 安全模式 | 引擎以安全模式启动时不加载插件；页内 `恢复正常模式`。 | `ui/safe_mode/`、`state/safe_mode_state.dart` |
| X-16 | 插件门控 Root（Android） | Root 设置弹层、Root 终端；未装 `host-root` 插件时零入口；放宽均过 `RiskLevel.high`。 | `ui/root/root_settings_sheet.dart`、`app/lib/root/`、Android `root/` |
| X-17 | 引用面板 | 从 `全部功能 › 引用` 浏览可引用的文件与其他对话。 | `ui/chat/mention/`、`references_api.dart` |
| X-18 | 产出文件页 | 这段对话交付的文件列表，预览/分享/保存。 | `session/session_artifacts.dart`、`state/artifacts.dart` |

### 1.10 手机操控（手机端操控工具）（T）

出处：`app/lib/ui/phone/`、`app/lib/phone/`、`app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/phone/`、`docs/guide/zh/04-phone-control.md`、`docs/design/phone-control.md`、`phone-runtime.md`。

**注意：手机操控只在本机引擎可用**（AI 操控**这台手机自己**的屏幕），不是"遥控电脑上的工具"。经 SSH/Remote 连接的远程主机没有此功能。

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| T-01 | 开启 | 设置顶部开关；首次说明读取哪些内容发给谁 → `同意并开启`；开关会重启引擎并中断回复。 | `phone/phone_control_screen.dart`、`state/phone_state.dart` |
| T-02 | 准备 | `无障碍服务` `去开启`（侧载包另有 `无障碍开关点不动？` 品牌指引）、`通知` `去开启`、`读一下当前屏幕`（不发给模型）。 | l10n `a11y_restore_zh.arb` 等 |
| T-03 | 确认方式 | `每次都询问`（默认）/ `本任务免确认`（本轮只问一次，空闲 30 分钟过期）/ `始终免确认`。确认卡与通知栏固定三档：`允许一次` / `本轮允许` / `取消`；30 秒不选按取消。 | `state/phone_operator_settings.dart`、`phone_approval.dart` |
| T-04 | 始终允许 | 总开关 + App 列表（`添加应用`/`移除`）；硬规则（系统设置、密码验证码、支付、不碰名单）仍拦。 | `state/phone_state.dart` |
| T-05 | 应用名单 | 每个 App 选 `不碰` / `每一步都确认` / `照常`；支付/银行/券商默认不碰；放宽需 `我知道风险，仍然修改`。 | 同上 |
| T-06 | 解除限制 | `系统设置` / `密码和验证码` / `DSH Go 自身` 三项；**按住 `我了解风险，开启` 约 1.5 秒**才生效，带免责声明。 | `ui/phone/`（`phone_unlocks` 页） |
| T-07 | 悬浮条 | 胶囊（应用图标 + 当前步骤与耗时 + `暂停`/`继续` + `回到 DSH Go`；按住 1 秒画圈停止；拖动换位、拖出边缘收成小球）/ 卡片（AI 想法、最近步骤、插话框、`收成小球`/`停止`）/ 小球（3 秒变淡半缩进边缘）；系统灵动岛（小米超级岛/ColorOS 流体云/荣耀）；后台屏小窗。设置：闲置不透明度 30–100%、屏幕边缘光效、闲置自动收起、用系统灵动岛显示、完成后返回 DSH Go。 | Android `phone/a11y/ControlOverlay.kt`、`OverlayCapsule.kt`、`notify/LiveActivity.kt`、`XiaomiFocus.kt` |
| T-08 | 停止 | 按住暂停键或小球 1 秒；卡片 `停止`；手机操控页 `停止`；通知栏 `停止手机操控`（同一通知的 `停止引擎` 停整个引擎）。只停本轮。 | `PhoneStopWatcher`（`home_shell.dart` L375、L429） |
| T-09 | 任务边界 | 熄屏停止；连续 3 分钟无操作自动结束；需要你操作时屏幕出现 `需要你来操作`，完成后点 `继续`。 | `phone/` Kotlin `PhoneCore.kt`、`SafetyGate` |
| T-10 | 手机技能 | 任务正常结束且 ≥3 步被接受后起草技能卡（`收下`/`改一改`/`不要`；最多 20 份、30 天过期）；`我的技能`；`导入手机技能`（`.md`）；`回放脚本`（带参数、本地快速回放）；最近五次评价自动停用。 | `state/phone_skills_state.dart`、`phone/phone_skill*.dart`、Android `phone/skills/` |
| T-11 | 更多设置 | `自动恢复无障碍`（Shizuku/Sui/root/自连 ADB 授权）、`Android Shell`（`android_shell` 工具，每条命令原生确认：允许一次/本轮允许/取消；30 秒默认、60 秒上限）、`不打扰模式`（Android 14+，Shizuku/自连 ADB/Root/Sui 后台屏）、`快速操控`、`自动点掉弹窗`、`文字识别`（ML Kit 本机 OCR）、`检查手机操控`、`最近操作`（`全部记录`）、`后台确认与返回`。 | `ui/phone/`、`phone/android_shell_channel.dart`、Android `phone/background/` |
| T-12 | 系统操作 | 定闹钟、建日程、导航、分享等不需要无障碍；系统操作确认方式。 | `ui/phone/system_actions_page.dart`、`state/system_actions_state.dart` |
| T-13 | 引擎侧挂载 | 引擎 MCP 工具调用 → `dsh/phone` 通道 → `SafetyGate` 最终审批门 → 无障碍/Shizuku/ADB/shell 执行；每步确认卡走普通审批流。 | `docs/architecture.md` §2.3 第 3 条；Android `PhoneGuest.kt`、`PhonePlugin`；`packages/dsh_client/lib/src/phone_callback.dart`（`/dsh-go/v1/phone/<action>` L379）、`phone_session.dart` |

### 1.11 通知与后台行为（N）

出处：`app/lib/notify/`、`app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/notify/`、`app/lib/runtime/`、`docs/guide/zh/10-settings.md`、`11-faq.md`。

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| N-01 | 系统通知分类 | `一轮完成`、`出错或被停下`、`等你确认`、`向你提问`、`显示实时活动`（进行中任务的状态栏/灵动岛常驻）；远程主机提醒需 App 在运行且连接在线。 | `ChatNotifier.kt`（`CHANNEL_ATTENTION`/`CHANNEL_FAILED`）、`LiveActivity.kt`（`CHANNEL = "dsh-live"` L203） |
| N-02 | 通知栏动作 | 审批/提问可直接在通知或气泡里处理（`LIVE_APPROVAL`、`LIVE_STOP` L212-213）；`停止引擎` / `停止手机操控`；`任务完成 · 查看结果` 深链回对话。 | `NotifyActionReceiver.kt`、`NotifyPlugin.kt`、`app/lib/notify/answer_native_request.dart`（`$events/result` L14） |
| N-03 | App 内提醒 | 不同状态（完成、待确认、提问、出错）各有震动节奏与提示音；Android 跟随媒体音量、iPhone 跟随铃声音量；横幅/声音/锁屏在系统设置调。 | `notify/chat_alert_host.dart`、`app/lib/feel/`、`state/notify_state.dart` |
| N-04 | 后台保活 | 远程连接由独立前台服务维持（切后台/熄屏无 App 自设时限）；本机引擎前台服务通知；可选 `静音音频保护`、`后台定位保护`；系统回收后有启动选项的引擎尝试恢复（不重放中断命令）；iOS 持续任务/可选画中画。 | `runtime/background_protection.dart`、`background_pause.dart`、`background_net.dart`、Android `DshService.kt`、`remote_background` |
| N-05 | 重启后恢复 | 主机重启时对话停在半路，重连后顶部 `重启后恢复` 横幅 → `全部接着做` / `看看` 勾选。 | `auto_resume_banner.dart`、`session_auto_resume_api.dart`（`sessionAutoResume/watch|decide`） |
| N-06 | 桌面入口 | 桌面小组件（伙伴小屋）、桌面快捷方式（`dsh/launcher_icon`、`links/launcher_entries.dart`）、灵动岛、定时器到点提醒（`TimerAlarm.kt`）。 | 同左 |
| N-07 | 外部进入 | `dshgo://` 深链（AndroidManifest L185）、`.dshgo` 文件（系统"打开方式"/分享接收）、配对链接、插件分享链接 → 统一 `LinkHost` 路由。 | `app/lib/links/link_router.dart`、`share_intake.dart`、`share_consumption.dart`、Android `share/ShareActivity.kt` |
| N-08 | 生命周期 | 回前台或网络变化时：失败的连接重试，正在退避的重连立即执行。 | `connection_state.dart` L94-105（`networkKicksProvider`）、`app/lib/remote/network_watch.dart` |

### 1.12 非"工作"模式的页面（M）——同属 dsh-Go，但不是 DSH 对话 UI

出处：`docs/guide/zh/06-pets.md`、`13-tavern.md`、`19-companion.md`、`docs/design/companion.md`、`pets.md`、`whale-island.md`、`roleplay.md`、`agent-hive.md`、`workshop.md`。按"有什么就要有什么"一并列出；它们**不经过 DSH 协议**（酒馆/伙伴轻量模式直连模型 API），依赖单独列出。

| ID | 功能 | 交互细节 | 出处 |
|---|---|---|---|
| M-01 | 伙伴小屋 | Live2D 整页；五页签 `小屋`（互动舞台：摸头/点脸/三连戳/双指缩放/喂点心/倾斜摇晃；聊天输入条；记录抽屉半屏↔全屏，全屏 `玻璃球` 悬浮视窗可拖动缩放复位）/ `记忆`（她记得的事）/ `交代`（日程与提醒）/ `门廊`（外出名片、结契码/二维码/`dshgo://` 链接、串门、信箱明信片、手账本）/ `她`（设定、对话方式 轻量/完整、`她的模型`、`她的声音`、小屋外观、关系、主动频率、设备权限）。桌面小组件。Android：`陪你看屏幕`、通知留意、系统数字助理。 | `ui/companion/`、`app/lib/companion/`、`state/companion_agent_state.dart`；桥 `/dsh-go/v1/companion/*`；`services/share-worker`（`/api/fish/v1/*`、`/api/ocean/v1/pulse`） |
| M-02 | 酒馆（角色扮演） | SillyTavern 兼容，零运行时直连模型渠道。`导入`（PNG/JSON/CHARX 角色卡、世界书、预设、正则、快速回复、`.dshpack`、ST 聊天 `.jsonl`、链接；`从 DeepSeek 接回来`）；`书架`/`对话`/角色页三栏（开场白左右滑、`开始`/`继续上次`、`编辑角色`）；`资源库`（世界书/预设/正则/人设/快速回复/玩法包/脚本库/草稿）；对话页（长按发送：以旁白身份发 / 只发不回复；`帮我写`/`接着写`/`快速回复`/`掷骰`）；左右滑切换回答、最后一条滑到头 `重新生成`；长按消息：复制/编辑/从这里分叉/重新生成/接着写/加书签/对模型隐藏/只删这一条/删除这条及以后/看看发了什么；`舞台` 四栏（本局/状态/导演/本回合）；`群聊`；酒馆设置（模型与连接/生成/工具/显示 排版 气泡·小说·视觉小说/安全/数据 备份恢复/你）。 | `ui/tavern/`、`app/lib/tavern/`、`packages/dsh_tavern/` |
| M-03 | 状态宠物 | `Deepy 小鲸鱼` / `鲸娘` / `小粉鱼` / `不显示`；大小 小/标准/大/自定义 50–300%；安静模式；`让 AI 做一只宠物`；站在输入框上方可左右拖；气泡点击跳转、上滑关闭；长按 `换宠物`/`藏起来 1 小时`/`宠物设置`；Android App 外悬浮（点一下逗、连点两下打开最需要你看的对话、贴边、`今天不再显示`）、长按半轮盘、`截图并问 DSH-Go`、`问一句`悬浮输入条、气泡内直接确认。 | `ui/pets/`、`app/lib/pets/`、Android `pet/PetOverlay.kt` |
| M-04 | 鲸屿 3D 盒庭 | 离线 360° 程序化 3D；Star 后领全球唯一顺号 → 3D 像素观星者铭牌；三种氛围（深夜/落日/清晨）、三种机位；`鲸屿卡片` 六种纸色保存/分享。 | `ui/whale_island/`、`app/lib/whale_island/`、`settings/stargazer_plaque.dart`、`voxel_badge.dart` |
| M-05 | 创意工坊 | `发现`（双列卡片、搜索、按主题包/像素宠物/伙伴筛、排序、分类与标签；详情；`赞`；口碑短签；主题包 `临时预览`/`应用到全 App 试看`/`直接安装`）、`已安装`（更新/卸载；`分享我的桌搭`）、`我的投稿`（GitHub 登录；`作品数据`；`投稿`/`撤回投稿`）。 | `ui/workshop/`、`app/lib/workshop/`、`state/workshop_*`；`/api/workshop/v1/*` |
| M-06 | 蜂巢 | 多 Agent 群聊与看板（见 X-11）。 | 同 X-11 |
| M-07 | 桌面端专属界面 | Windows 桌面版：自绘标题栏、托盘、左栏 `对话 · 蜂巢 · 设备 · Agent`、设备页（配对二维码、SSH 主机、自建中继、DSH Remote 卡片）、快捷键 Ctrl+K/N/1…4/B/`,`。 | `app/lib/desktop/`；`docs/design/desktop.md` |

### 1.13 指定项逐条确认

| 指定项 | 是否存在 | 交互细节 | 对应条目 |
|---|---|---|---|
| 插话 / 打断 / 队列（steer / interrupt / queue） | **存在** | 生成中直接发送 = 插话；长按发送键四选一：插话 / 中断并发送 / 排队 / 接着说；输入框空时发送键变停止；排队与插话消息在对话底部可 `立即发送` / `改为插话` / `撤回`；停止后自动开始排队消息。 | C-03、C-04、C-16 |
| 过程折叠（thinking / tool 折叠） | **存在** | 思考块思考时固定高度显示最近 3 行，点开/收回；`完成后收起过程`（默认开）把思考与工具调用收成一行；工具行可展开参数/输出/改动。 | C-25、C-26、S-13 |
| 分享卡（share card） | **存在** | 分享面板 → `图片`：模板 纸张/玻璃/卡片（默认按主题明暗取浅/深色版，共 5 种 `ShareTemplate`），可选显示提问与模型与过程；`分享卡` 也是海报组件（`share_card.dart`，固定宽度、品牌 lockup + 项目主页二维码），用于回复/对话片段/文件/插件；鲸屿卡片六色。 | X-07、M-04 |
| 对话回放（replay） | **存在** | `.dshgo` 文件或分享链接 → 只读回放页：播放/暂停/拖动进度/倍速 1×·2×·4×/重新播放/`全文`/`接着聊`。 | X-09 |
| 语音输入 | **存在** | 长按说话松手停；点按听写；`接着说`；DeepSeek/系统/离线模型/云端；另有语音通话页与 TTS 朗读。 | C-07、C-51、C-52、S-15 |
| 插件界面（plugins） | **存在** | 插件页（已安装/市场）、连接器与 MCP、原生设置页、原生界面 7 个注入位、Web 岛屿、Cordis。 | 1.7 全节、C-58 |
| 手机操控（mobile control） | **存在，但语义不同** | dsh-Go 的"手机操控"是 **AI 操控本机手机屏幕**（无障碍/Shizuku/ADB），仅本机引擎；**没有**"用手机遥控电脑上的工具/屏幕"的独立功能——远程主机上的工具调用仍走普通对话与审批。 | 1.10 全节 |
| 附件 / 图片 / 文件 | **存在** | 相册/拍照/文件，每条 ≤9 个，200 MB；图片查看器；文件页与上传；Remote 主机分块上传。 | C-06、C-24、X-02 |
| 模型 / 模式 / 权限切换 | **存在** | 模型胶囊 → 选择模型（渠道 + 思考深度）；`+` 面板 `本对话` 切权限与计划模式；右面板可切模型/思考深度/权限/计划模式/Agent 预设/执行在；`/model` `/permission` `/plan`。 | C-05、C-11、C-54、P-04、S-22、S-23 |
| 用量 / 配额显示 | **存在** | 上下文占用环、已用 tokens、每轮用量、缓存命中、tokens/秒、DeepSeek 余额、订阅额度。 | C-44 |
| 会话新建 / 重命名 / 删除 / 置顶 / 搜索 | **全部存在** | 另有归档、文件夹、多选、筛选、永久删除、来过的日子。 | L-07…L-12 |
| 主题切换（六套） | **存在** | 雾蓝 `#4B67B4`、黛青 `#236185`、暮紫 `#726291`、松石 `#34766F`、琥珀 `#8D6636`、石墨 `#2C2E32`（浅色主色），另有自定义与跟随壁纸。 | S-11、§5 |
| 深浅色 | **存在** | 浅色 / 深色 / 跟随系统。 | S-11 |
| 字体 / 字号 | **存在** | 正文字号 8–32 可调（默认 16）；等宽 JetBrainsMono；界面字体随系统缩放。 | S-12、§5.6 |
| Markdown / 代码块 / 表格 / 数学 | **存在** | gpt_markdown + re_highlight + val_latex_flutter；Mermaid（WebView）、HTML 预览、ANSI、diff。 | C-17…C-22 |
| 复制 / 导出 | **存在** | 复制代码/全文/路径；`/export` 与 `导出对话日志`（ZIP）；分享为 `.dshgo`/网页/Markdown。 | C-18、C-26、F-02、X-07 |
| 历史分页 | **存在** | `session/page` 向上翻页；重连补洞。 | C-47、§4.2 |
| 多实例 / 多主机切换 | **存在** | 切换主机面板；同时只有一台活动主机；DSH Remote 一次只连一台；记住了上次主机。 | H-01 |
| SSH / DSH Remote | **存在** | SSH 三种连接方式 + TOFU；DSH Remote 账号登录/扫码配对，LAN/P2P → TURN → Relay 自动回落，Noise IK 端到端加密。 | H-04、H-07、§3 |
| 本机 PRoot 运行 | **存在** | Android：PRoot / direct / tawcroot 跑 Ubuntu rootfs + Node，`dsh web --host 127.0.0.1 --port <n> --no-open`；iOS 同进程 NodeMobile；OHOS 同进程 N-API Node。 | H-14、§3.2 |

### 1.14 条目计数

| 组 | 条数 |
|---|---|
| O 首启与连接页 | 11 |
| L 会话列表 | 15 |
| C 对话页 | 63 |
| P 右面板与对话详情 | 11 |
| S 设置页 | 27 |
| H 主机与远程 | 14 |
| G 插件页 | 10 |
| F 全部功能 | 7 |
| X 其他页 | 18 |
| T 手机操控 | 13 |
| N 通知与后台 | 8 |
| M 非工作模式 | 7 |
| **合计** | **204** |

---

## 2. 导航模型

### 2.1 外壳与路由

- **单一 `MaterialApp` + 分散式路由**：页面各自 `Navigator.push`，转场由 `app/lib/ui/theme/page_transitions.dart` 统一；只有三张集中表：深链 `app/lib/links/page_links.dart`、设置索引 `app/lib/ui/settings/index/spots.dart` + `settings_pages.dart`、功能目录 `app/lib/ui/features/feature_catalog.dart`。出处：`docs/architecture.md` §2.1。
- **启动链**：`main.dart` → `app.dart` → `ui/shell/root_gate.dart`（`initialOnboardingStep()` 决定进引导还是首页）→ `ModeHome`。
- **三模式**：`工作`（首页 = `HomeShell`，或网页模式 `WebHome`）/ `伙伴` / `酒馆`。伙伴与酒馆是推在首页之上的整页（`DistortionWaveRoute` 转场）；切换模式先弹回首页再推目标页，所以**从模式页返回总是落到工作首页**。出处：`ui/modes/mode_switch.dart` L1-5、L38-46；`state/app_mode_state.dart`。
- **次级页框架 `AppPage`**（`ui/shell/page_frame.dart` L31-50）：无 AppBar，左上角悬浮玻璃返回钮，大标题在内容顶部，滚动时大标题渐隐、紧凑标题升入栏；宽于内容宽（平板/折叠屏）时标题与内容居中限宽。所有设置/引擎/远程/诊断页都用它。

### 2.2 首页 `HomeShell` 的三块可滑面

出处：`app/lib/ui/shell/home_shell.dart`。

| 面 | 打开 | 内容 | 关闭 |
|---|---|---|---|
| **左：会话抽屉**（宽 `min(320 + 左安全区, 屏宽 − 56)`） | `≡`；屏幕左缘右滑；跟手拖动 | 见 1.2 | 点空白；左滑；返回键；打开任一目标页后自动收起（延迟 `AppMotion.slow` 480ms） |
| **中：`ChatScreen`** | 默认 | 见 1.3 | — |
| **右：`QuickPanel`**（宽 `QuickPanel.width` 或 `conversationWidth`） | 聊天页从右向左滑 | 见 1.4 | 点空白；右滑；返回键 |

- `≡` 的行为随窗口：`overlay`（拉出抽屉）/ `expand`（展开侧栏）/ `collapse`（折叠侧栏），由 `AdaptiveLayout.menuAction` 决定（`_onMenu` L191-201）。
- 拖动松手：速度 ≥ `kMinFlingVelocity` 用 `flingSpring` 弹到目标；否则按开度 ≥ 50% 决定开/关（`_onDragEnd` L221-243）。
- 抽屉与快面板开合都是 `AppMotion.glide` 曲线，开 `emphasized` 340ms、关 `standard` 240ms（`_slideOpen`/`_slideClosed` L159-167）。

### 2.3 自适应断点

出处：`app/lib/ui/shell/adaptive/adaptive_layout.dart`。

| 窗口类 | 条件 | 布局 |
|---|---|---|
| `compact` | 宽 < 600，或高 < 480（横过来的手机） | 手机：无左栏，会话列表是覆盖式抽屉，对话详情是推入的整页，无右面板 |
| `medium` | 600 ≤ 宽 < 840（展开的折叠屏、竖屏小平板） | 同 compact 的列布局（无左栏/右面板），但对话详情是**两档高度的宽底部弹层** |
| `expanded` | 宽 ≥ 840（横屏平板、大屏） | 左侧 `rail`（宽 12+44+12=68）或常驻 `sidebar`（320），对话最小 400（舒适 600 时才保持侧栏展开），右侧详情常驻 `panel`（理想 360、320–420、占 30%、4dp 取整；空间不足先让到最小再隐藏） |

- `AdaptiveMetrics.sidebarWidth = 320`、`railWidth = 68`、`chatMin = 400`、`chatComfort = 600`、`panelMin/Max = 320/420`、`panelFraction = 0.3`。桌面版另有独立布局（`app/lib/desktop/`）。

### 2.4 各页怎么到达

| 页面 | 路径 |
|---|---|
| 会话列表 | `≡` / 左缘右滑 / 宽屏常驻侧栏 |
| 对话 | 列表点一行；`新对话`；深链；通知点按；其他模式返回 |
| 设置 | 抽屉底部齿轮；**长按齿轮 = 搜索设置**；`全部功能 › 设置`；网页模式 App 标志 → `App 设置` |
| 全部功能 | 抽屉底部圆键；`/features` |
| 切换主机 / 远程主机 | 抽屉底部主机名 → `切换主机` → `管理远程主机`；或 `设置 › 远程主机`；`DrawerDestination.remote` |
| 本机引擎 | 抽屉主机状态点（本机）；`设置 › 本机引擎`；`DrawerDestination.engine` |
| 插件 | `DrawerDestination.plugins`；右面板底部快捷入口；`设置 › 插件` |
| 网页版 | `DrawerDestination.web`（抽屉 `切换模式 › 切换到网页界面`、`全部功能 › 网页版`、`设置 › 界面 › 打开网页版`） |
| 对话详情 / 终端 | 右面板右上角；`全部功能 › 当前对话` 组 |
| 伙伴 / 酒馆 | 抽屉 `切换模式`；或 `启动时进入` |

`DrawerDestination { web, remote, plugins, engine, settings, settingsSearch, features }`（`state/drawer_destination.dart`；`home_shell.dart` `_openDestination` L245-267）。

### 2.5 返回键行为

出处：`home_shell.dart` `PopScope` L432-445。

```
canPop = 抽屉没开 && 快面板没开 && !(侧栏多选进行中)
onPopInvoked: 先关快面板 → 否则结束多选 → 否则关抽屉
```

- 模式页（伙伴/酒馆）：返回落到工作首页。
- 子代理对话：左上角返回键回上级对话（不是系统返回栈）。
- 全屏查看器（图片/图表/函数图/表格）：返回或双击复原。
- 输入框 `@` 列表打开时：Esc 先关列表；关闭后再连按两次 Esc 才停止回复。

### 2.6 深链

- Scheme `dshgo`（`AndroidManifest.xml` L185）。三族：`dshgo://open/<page>`（打开设置页/行、全部功能页、伙伴、酒馆；`page_links.dart`）、`dshgo://pair?…`（桌面配对）、`dshgo://` 伙伴结契链接。另有 `.dshgo` 文件扩展名处理。

---

## 3. 连接与鉴权模型

### 3.1 用户到底输入什么

dsh-Go 有**四类主机**（`enum HostKind { local, ssh, relay, computer }`，`state/hosts_state.dart` L30），**没有任何一类让用户填 `http://host:port`**：

| 主机类型 | 用户输入 | 凭据从哪来 | 出处 |
|---|---|---|---|
| **本机** `local` | 无需输入（装运行环境即可） | 引擎 stdout 的 `dsh web: http://127.0.0.1:<port>/?token=…`，由原生层解析 | `state/connection_state.dart` `LocalConnectionController` L86-188；Android `runtime/DshProcess.kt` `detectToken` L421-434、`TOKEN_URL` L532 |
| **SSH** `ssh` | 主机、用户名、端口、密码或私钥(+口令)、连接方式、工作目录 | **托管 DSH**：App 经 SSH 启动 `dsh web --host 127.0.0.1 --port 0 --no-open`，从远端日志 grep 出 token；**已有 DSH**：用户填 `远端 DSH 端口` + `DSH 登录令牌`（启动链接里 `?token=` 的值） | `ui/remote/ssh_host_form.dart` L523-789；`remote/ssh/remote_bootstrap.dart` L77、L258-278、L361-368；`remote/ssh/ssh_host_config.dart` `SshSecrets.attachToken` |
| **DSH Remote** `relay` | 选登录方式（OAuth）或在浏览器登录；或邮箱密码；或扫码 | 账号登录后由 Server 签发设备 token；到主机用 Noise IK，无需 DSH token | `packages/dsh_remote/lib/src/account/remote_account.dart`、`server/server_api.dart`（`/api/v1/auth/*`） |
| **桌面版电脑** `computer` | 扫桌面版二维码或粘贴配对链接 | 配对口令（5 分钟、一次性）→ Noise IK 握手，主机在**加密连接里**下发 `{token}` | `packages/dsh_remote/lib/src/gateway/`、`remote/computer/computer_link.dart` L283；`docs/design/desktop.md` |

> **结论**：dsh-Go 里没有"只填 `http://host:3081` 即可连接"的入口，也没有让用户粘贴带 token 的完整 URL 来添加远程主机的界面（`DshLaunchUrl.tryParse` 只用于解析引擎输出行，不用于用户输入框）。

### 3.2 本机引擎（PRoot）怎么拿到 token

出处：`app/android/app/src/main/kotlin/io/github/ccch1mneyyy/dsh_app/runtime/DshProcess.kt`、`DirectLaunch.kt`、`TawcrootLaunch.kt`、`RuntimeController.kt`。

1. 启动方式三选一：**PRoot**（兼容）、**direct**（glibc 直启，默认关）、**tawcroot 加速**（默认开）；任一失败回落兼容启动。`DirectLaunch.kt` L200-201 强制 `--host` 必须是 `127.0.0.1`。
2. 命令：`dsh web --host 127.0.0.1 --port <空闲端口> --no-open`（`runtime/lib/rtbuild.py` L1808 同）。
3. 原生层读 stdout，用正则 `https?://[^\s'"]*[?&#]token=[A-Za-z0-9._~%-]+` 抓启动行（L532-533），等到端口可连（token 后 90 秒内），回调 `onReady(source, baseUrl, token)`（L35、L434）。
4. token 只在内存：`RuntimeController.kt` L89-90 的 `@Volatile baseUrl/token`，经 `dsh/runtime/events` 发给 Dart；**不落盘**，每次进程启动换新。
5. Dart 侧 `DshClient.connect(baseUri, token)` → `GET /?token=` 换 cookie，再等 mux `ready`（20 秒）。token 变化 → `LocalConnectionController` 重建连接。
6. iOS：同进程 NodeMobile（`--jitless`）；OHOS：同进程 N-API Node。出处：`docs/architecture.md` 三端对照表。

### 3.3 token → cookie（`packages/dsh_client/lib/src/connection.dart`）

```dart
// L329-350
Future<DshCookie> login(String token) async {
  final uri = resolve('/', {'token': token});
  final response = await _exchange('GET', uri, followRedirects: false);
  if (response.statusCode == 401) {
    throw const DshHttpException(401, 'launch token rejected (stale token, other dsh process, or wrong host:port)');
  }
  if (response.statusCode != 303 && response.statusCode != 302) { throw … }
  final minted = response.setCookies.map((raw) => _parseSetCookie(raw, authority))
      .whereType<DshCookie>().where((c) => c.name.startsWith('dsh-auth-')).firstOrNull;
  cookie = minted;
  return minted;
}
```

- Cookie：名 `dsh-auth-<base64url(sha256(authority))>`，值 `v1.<payload>.<signature>`，`Max-Age=2592000`（30 天）、`HttpOnly`、`SameSite=Strict`、`Path=/`（`DshCookie` 类注释 L23-29）。
- **authority 绑定**：`authority => hostHeader ?? authorityOf(baseUri)`（L284）。经 SSH 隧道/网关转发时 `baseUri` 是 `127.0.0.1:<本地转发端口>`，但 `hostHeader` 设为远端的 `127.0.0.1:<remotePort>`，cookie 按后者命名。
- **Host fence**：DSH 要求 `Host` 是回环或 `--trusted-host`；拒绝与 Host 不同的 `Origin` 与 `sec-fetch-site: cross-site`。`dart:io` 默认不发 `Origin`，本类也不加；需要时用 `hostHeader` 覆盖 `Host`（`_applyHost` L747-756）。
- **cookie 持久化**：`DshCookie` 有 `toJson/fromJson`（供调用方安全存储），但 **`app/lib` 内未发现任何调用**——App 不持久化 DSH cookie，只驻留内存；重启/重连用 token 重新登录。（搜索：`DshCookie`、`cookie:`、`.cookie` 全仓。）
- **健康检查**：`GET /` 带 cookie，200 = ok，401/403 = 需重登，其他/超时 = 不可达（`checkHealth` L357-368）。
- 超时：连接 10s、请求 120s、流式空闲 20s；>1 MiB JSON 在 Isolate 解码。

### 3.4 持久化了什么、存哪

出处：`state/hosts_state.dart`、`remote/secret_store.dart`、`secrets/secure_storage.dart`。

| 数据 | 位置 |
|---|---|
| SSH 主机配置（无密钥）：名称、host、port、user、auth 方式、launchCommand、dshMode、remotePort、compression、joinHive、workingDirectory、**已固定的主机密钥指纹**（TOFU） | `SharedPreferences`（JSON 列表，`prefsKey`） |
| SSH 密码 / 私钥 / 私钥口令 / **attach token（`DSH 登录令牌`）** | `SecretStore`（keystore 后端的 `flutter_secure_storage`），键 `ssh.<hostId>.{password,privateKey,passphrase,attachToken}`（`_writeSecrets` L205-227） |
| 活动主机、连接上次主机、Remote 服务器选择、精简历史 | `SharedPreferences` |
| DSH Remote 的账号 token、设备身份、主机 pin | `RemoteAccount` 的 `SecretStore`，按 origin 分区 |
| DeepSeek API Key、自定义渠道 Key | App 安全存储，并同步进引擎凭据库（`credentials/set`） |

### 3.5 失效与重连

| 情形 | 行为 | 出处 |
|---|---|---|
| HTTP 401 / 403（cookie 失效或 Host 不符） | mux 进入 `unauthorized`，**停止自动重连**直到 `mux.reconnect()`；SSH 链路标记 `_needsRelogin` 并报 `loginFailed`（`remoteErrDshSignInExpired`）；界面按原因给 `重新连接` / `重新登录` / `重新信任` | `mux.dart` `_refuse` L381-385；`ssh_link.dart` `_watchMux` L427-434 |
| 本机引擎重启换 token | `LocalConnectionController` 监听 runtime 状态，token 变化即重建连接 | `connection_state.dart` L107-113 |
| SSH 托管 DSH 的 token 被拒 | **不自动重启**远端实例（保护共享实例）；需在编辑主机里手动 `重启托管 DSH` | `ssh_link.dart` L402-408；l10n `remoteErrDshTokenRejected` |
| SSH 主机密钥变化 | 失败关闭 `hostKeyMismatch`，提示旧/新指纹；重新钉住后重连 | `ssh_link.dart` `checkHostKey` L36-40、`hostKeyMismatchError` |
| 网络抖动 / 回前台 | mux 退避重连；回前台或网络变化时跳过退避立即重试 | `mux.dart` `_scheduleRetry` L485-501；`connection_state.dart` L94-105 |
| Remote 终止性失败（账号失效、pin 变化、被顶号、版本不符） | 粘住不重连，用户处理后 `remoteCarrier.reconnect()` | `DshCarrierRefusedException`（`errors.dart` L90）；`dsh_remote/README.md` 状态表 |

### 3.6 重连策略（`packages/dsh_client/lib/src/mux.dart`）

- 退避上限：**500ms → 1s → 2s → 4s → 8s → 10s**，每次乘 50–100% 抖动，最后一个重复（`MuxOptions.retryCaps` L94-101；`_scheduleRetry` L485-501）。
- `ready` 超时 15s（`readyTimeout`），超时关 4001。
- ping：非回环 15s（`pingInterval`）；直连回环（`127.0.0.1`/`::1`/`localhost` 且无 `hostHeader`）不发客户端 ping（`loopbackPingInterval = null`）。
- 客户端关闭码：`4000` reconnect requested、`4001` ready timeout、`4002` protocol failure、`4003` `$events` closed、`1000` client closed。
- 会话 watch：瞬态失败连续 6 次无快照即结束；`401/403` 等新 generation；断线后重开 `session/follow` 得到新快照，缺的 `seq` 用 `session/page` 补齐（`_SessionWatch._recover` L1261-1274、`_fill` L1450）。
- SSH 链路：keepalive 15s、10s 无应答计一次丢失；首次打开失败默认重试，`测试连接` 不重试（`retryFirstOpen`）。
- **不重放**：断线期间的单向通知丢失；挂起的审批/提问按同 `eventId` 重投；结果未知的写操作不自动重放（架构不变量，`docs/architecture.md` §2.3 第 1 条）。

### 3.7 `dshgo` 组件调查结论

**搜索过的关键词**：`3081`、`局域网地址`、`上游`、`upstream 127`、`dshgo`（整词）、`dsh-?go`（路径名）、`0.0.0.0`、`--host`、`DSH_HOST`/`DSH_WEB_HOST`、`--listen`、`.go`/`go.mod`/`go.sum`、`.exe/.so/.dll/.bin`、`proxy`、`listen(`（runtime/）。

**结果**：

1. **没有 Go 源码**：树里 12,695 个 blob，`.go`/`go.mod`/`.go.sum` 为 0。
2. **没有名为 `dshgo` 的组件**：`dshgo` 整词只出现在——URL scheme（`AndroidManifest.xml` L185、`app/lib/links/*`）、文件扩展名 `.dshgo`（分享/回放）、市场插件 `market/plugins/dshgo-daily-brief.json`、UDP 发现报文 `{"dshgo":1,"find":…}`/`{"dshgo":1,"here":…,"port":n}`（`runtime/agent-host/lib/gateway/gateway.js` L22 `DISCOVERY_PORT = 47115`、L953）。路径含 `dsh-go` 的 442 个条目按目录名核对，全部落在 `dsh-go-guide`/`dsh-go-plugin`/`dsh-go-bridge`/`dsh-go-agents`/`dsh-go-support` 等技能、桥与主机目录内，无一为独立可执行组件。
3. **端口 3081** 只有两处，都不是监听：`packages/dsh_client/test/engine_url_test.dart` L22/L57（测试用例 URL）与 `DshService.kt` L295（`ALERT_ID = 3081`，通知 ID）。
4. **日志串 `局域网地址` / `上游 127` / `upstream 127`**：全仓 0 命中（`局域网` 只出现在界面文案与 `docs/design/desktop.md` 的叙述里）。

**最接近的三样东西**（都不是"透明局域网代理"，也都不替用户注入 token）：

| 组件 | 语言 | 监听 | 鉴权 | 与 token 的关系 |
|---|---|---|---|---|
| **桌面版 Agent 主机网关** `runtime/agent-host`（命令 `dsh-go-agents`） | Node.js | 默认不对外监听；打开配对页才监听所有网卡（`DSH_GO_GATEWAY_HOST` 可改），TCP + UDP 47115 发现 | `Noise_IK_25519_ChaChaPoly_SHA256`，prologue `dsh-go-gateway/1`；配对口令 5 分钟一次性；双方以长期公钥为身份 | 握手回包 `{v:1, name, id, platform, version, token, caps?, iceServers?}`，**DSH token 只在加密连接里给**（`gateway.js` L217、L644）；`/dsh-go/v1/dsh` 的 `{action:"start"}` 返回 `{v:1, installed, version, running, port, token}` |
| **dsh-go-bridge** `runtime/bridge/dsh-go-bridge/` | Node.js（引擎插件） | 不监听，挂在引擎 WebServer 的 `/dsh-go/v1/*` | **沿用引擎自己的鉴权**（cookie / Host fence）；"Private bridge routes require the owner admitted by WebServer" | 不涉及 token；`/sessions/delete`、`/speech`、`/companion` 等复用同一条已登录连接 |
| **HTTP carrier 的 Host 覆盖** `DshConnection(hostHeader:)` | Dart | — | — | 隧道场景下把 `Host` 改写成远端 `127.0.0.1:<port>`，让 DSH 的 fence 接受经转发的请求；cookie 也按这个 authority 命名 |

`dsh-go-agents` 命令行（`runtime/agent-host/bin/dsh-go-agents.js` L12-27）：

```
start [--host 127.0.0.1] [--port 0]   status   stop   autostart on|off   update   uninstall
serve [--host] [--port]               pair [--relay <url>] [--relay-token <tok>] [--json]
join <link> [--relay-token <tok>]     relay status | set <url> [--token <tok>] | on | off
devices                               remote status | login […] | pair […] | confirm <code> | hosts | connect <hostId> | disconnect | logout
```

其 HTTP 鉴权：`Bearer <token>` 或 cookie `dsh-go-agents-auth=<token>; HttpOnly; SameSite=Strict`（`lib/server.js` L23、L62-65、L90）。

### 3.8 对"只填 `http://host:3081`"的可行性判断（供我们设计参考，非 dsh-Go 现状）

如果用户环境里确有一个监听 `0.0.0.0:3081`、上游 `127.0.0.1:3080` 的代理，要让手机"只填地址即可连接"，必须同时满足三点，而 dsh-Go 的代码逐条说明了一点：**缺一不可**。

1. **Host fence**：DSH 只信回环或 `--trusted-host` 的 `Host`。代理若原样转发手机发来的 `Host: x.x.x.x:3081`，会得到 **403**。代理必须把 `Host` 改写为 `127.0.0.1:3080`（等价于 dsh-Go 的 `hostHeader`）。
2. **鉴权**：没有 cookie 的请求得 **401**。代理必须替手机完成 `GET /?token=` 登录并在后续请求上带上 cookie——即"自动注入 token"。dsh-Go 里没有这样的客户端逻辑：它的做法是手机自己拿 token 登录，或根本不走 HTTP（走加密隧道，token 在隧道内下发）。
3. **WebSocket**：`/api/remote.mux` 升级请求也要经过同样的 Host 改写与 cookie 注入。

所以 dsh-Go 的答案是"**不做透明代理，做带鉴权的加密隧道 + 端内发 token**"。我们要支持"只填地址"，就得自己定义这一层（见 §7 末"GAP"条目）。

---

## 4. 每个功能对应的协议调用

以 `packages/dsh_client/lib/src/` 与 `packages/dsh_remote/lib/src/` 的实现为准。

### 4.1 传输层

**Unary RPC**（`carrier.dart` `DshHttpCarrier.call` L117-165；`rpc.dart`；`rpc_envelope.dart`）

```text
POST /api/<endpoint>        content-type: application/json   cookie + 可选 Host 覆盖，从不带 Origin
{"type":"client-request","rpcId":"<uuidV4>","method":"<endpoint>","payload":{"args":{…}}}

200 {"type":"server-response","rpcId":"<原样回显>","result":{"ok":true,"value":{…}}}      // value 省略 = void
200 {"type":"server-response","rpcId":"…","result":{"ok":false,"error":{"code","message","details"}}}
```

- 业务失败与网关失败**都是 HTTP 200**；只有传输层拒绝用状态码：401（cookie）/ 403（fence）/ 404（未挂载）/ 415（content-type）。
- `rpcId` 不匹配（`ok:true` 时）→ `DshProtocolException`；网关校验失败可能回 `invalid-request` 代替 rpcId。
- 带二进制附件的结果是 `multipart/form-data`（`binary_response.dart`）。
- 已见错误码：`gateway/bad-request`、`gateway/arguments-invalid`、`gateway/internal`、`gateway/invocation-unavailable`、`session/not-found`、`session/model-unavailable`、`session/writer-held`、`session/agent-busy`、`credential/rejected`、`settings/conflict`、`settings/rejected`（`errors.dart` L22；后两个见 `engine_settings_api.dart` L656-657）。

**WebSocket mux `/api/remote.mux`**（`mux.dart` L1-29、`carrier.dart` L259-287）

```text
client → host  {"type":"open","streamId":"<uuid>","endpoint":"session/follow","payload":{"args":{…}}}
               {"type":"item","streamId":"…","value":…}      上行（仅 supportsUplink 的 carrier）
               {"type":"end","streamId":"…"}                  上行半关
               {"type":"cancel","streamId":"…"}
host → client  {"type":"item","streamId":"…","value":…}
               {"type":"end","streamId":"…"}
               {"type":"error","streamId":"…","error":{"code","message","details"}}
```

- 每条连接 generation 先开 `$events`（`payload:{args:{}}`），**首帧必须是主机发来的 `ready`**，否则 4002 协议错；15 秒不来 4001。
- `$events` 的 item（`models.dart` `HostEvent.fromFrame` L1982-2009）：

```json
{"type":"ready","clientId":"…","host":{"home":"…"}}
{"type":"emit","event":"api-session/added","args":[SessionSummary]}
{"type":"emit","event":"api-session/removed","args":["<sessionId>"]}
{"type":"emit","event":"api-session/status","args":["<sessionId>", true]}
{"type":"emit","event":"api-session/activity","args":["<sessionId>", 1797535939681]}
{"type":"emit","event":"api-session/error","args":["<sessionId>","message"]}
{"type":"emit","event":"credentials/reference-updated","args":["REF"]}
{"type":"emit","event":"settings/document-updated","args":["ns", revision]}
{"type":"waterfall","event":"approval/request","eventId":"…","agentId":"<sessionId>","request":{"toolName","callId?","reason?","displayReason?":{"en":…}}}
{"type":"waterfall","event":"user-questions/request","eventId":"…","agentId":"…","request":{"questions":[{"id","question","detail?","header?","options":[{"label","description?"}],"multiSelect?","intent?":{"kind":"plan-review","approve"}}],"wait?":{"callId","timed"}}}
{"type":"cancel","eventId":"…"}
```

- 客户端 generation 计数：每次 `ready` +1（`MuxGeneration.number`，L46-55）；换代后所有逻辑流重开。
- **与 07 文档的差异说明**：07 说"mux 层无 generation、客户端首帧发 ready 不成立"——指的是**服务端**。dsh-Go 的 generation 是**客户端**概念（`mux.dart`），ready 也确实是等服务端发（`_onEventsFrame` L416-440），与本文件一致。关闭码 4000–4003 是 dsh-Go **客户端主动关**时用的码，与服务端关闭时的标准码不冲突。

### 4.2 功能 → 调用（method 与 payload 源码截选）

**流式输出**

```dart
// session_api.dart L1218-1223  follow 请求
{'address': {'kind':'session','sessionId': id}, 'assistantStream': true, 'maxMessages': 500, 'turnWindow': {'minMessages': 50, 'minTurns': 2}}
// mux.open('session/follow', {'request': …})   L1305
```

follow 流的 item 三型（`models.dart` `parseFollowFrame` L2114-2127）：
- `{type:'snapshot', header, cursor, records:[{event}], hasMore, projections, assistantStream:{revision, activeAttempt?}}` —— 每 generation 第一帧
- `{type:'event', event:<SessionLogEvent>}` —— 持久事件，`seq` 严格连续
- `{type:'assistant-stream', frame:{attemptId, revision, type:'start'|'chunk'|'end', startedAfterSeq?, index, chunk?, committedSeq?}}` —— 增量，`revision` 每帧 +1

`SessionLogEvent.type` 全集（`models.dart` L1364-1478）：`turn/start`、`turn/end`（reason: completed/aborted/error）、`step/start`、`step/end`、`user/message`、`assistant/message`、`assistant/attempt`、`tool/call`、`tool/result`、`session/title`、`model/selection`、`approval/asked`、`approval/decided`、`approval/policy`、`permission/preset`、`sandbox/mode`、`agent/inbox/spliced`、`llm/retry`、`todo/write`。
`StreamChunk.type`（L338-362）：`block-start{blockType}`、`text-delta{text}`、`reasoning-delta{text}`、`tool-call-delta{args}`、`block-end`、`usage`、`finish`。`Part.type`：`text`/`reasoning`/`image`/`file`/`tool-call`。

**打断与插话、队列**

```dart
// session_api.dart L467-495
await rpc.call('session/prompt', {'request': {
  'requestId': id, 'sessionId': sessionId, 'mode': mode.wire,   // 'queue' | 'steer'
  'content': [ {'type':'text','text': text}, {'type':'image','mediaType','data','name'?}, {'type':'file','receiptId'} ],
  'clientTimeZone': ?timeZone }});
// L499-504
await rpc.call('session/cancel', {'request': {'sessionId': sessionId}});
// L670-690
{'request': {'sessionId', 'itemId', 'action': {'kind':'remove'} | {'kind':'steer'} | {'kind':'edit','content':[{'type':'text','text':…}]}}}
```

- `interrupt`（中断并发送）= `session/cancel` → 等 `turn/end` 落定（`_stopSettled`）→ `session/prompt` mode `queue`；取消失败则降级为 `steer`（`chat_state.dart` L1537-1554）。
- `requestId` 幂等：重试同 ID 只确认一次；回显在 `user/message.source.rpcId`。
- 失败回合继续：空 `content` 的 `session/prompt`（`conversation_continuation_api.dart` L11-20）。

**审批与用户提问**

```dart
// session_api.dart L743-765, L789-802
respondApproval: rpc.call(r'$events/result', {'clientId': generation.clientId, 'eventId': eventId,
                    'outcome': {'kind':'result','value':'allowed-once'|'rejected'} })   // pass → {'kind':'next'}
answerQuestion:  … 'outcome': {'kind':'result','value': {'answers': [{'id','selected':[labels],'custom'?}]}}
rejectQuestion:  … 'outcome': {'kind':'rejected','error': {'name':'UserQuestionError','message':'declined','code'?}}
// L769-770  认领计时等待（流）
mux.open('userQuestions/attachWait', {'agentId': sessionId, 'callId': callId})   // items {remainingMs}
// L774-781  事后补答
rpc.call('userQuestions/answer', {'agentId': sessionId, 'callId': callId, 'answer': {'answers': [...]}})
```

"本对话都允许"**不是协议里的 always**（`ApprovalDecision` 注释：rc.2 只有 `allowed-once`/`rejected`/`next`），而是客户端开关 `_autoApprove`：对后续每个 `approval/request` 自动回 `allowed-once`，同 `eventId` 重投只答一次（`app/lib/state/chat_state.dart` `_trackApprovals` L1131-1141、`allowAll` L1163-1167）。"允许此类"带一条规则文案（`chatAllowSimilarRule`），同样是客户端拦截。

**会话列表 / 创建 / 改名 / 删除 / 置顶 / 归档 / 搜索**

```dart
'session/list'    {'_request': {}}                        → {items:[SessionSummary]}   // L347；含已归档与子代理
'session/create'  {'request': {'workspaceId'?,'cwd'?,'sessionId'?,'agentPreset'?}} → {sessionId, agentPreset}  // L378-379
'session/rename'  {'request': {'sessionId','title'}}      → {title}（改名后自动标题停止）  // L408-409
'session/fork'    {'request': {'sessionId','atSeq'?}}     → {sessionId}   // L418-419
'session/search'  {'request': {'query'}}                  → {items:[{sessionId,snippet}], hasMore}  // 最多 20 条  // L447-449
'session/projections' {'request': {'sessionId'}}          → SessionProjections  // L427-429
'workspace/archiveSession'   {'request': {'sessionId','stopActivity'?}} → {archivedSessionIds:[…]}  // L389-391
'workspace/unarchiveSession' {'request': {'sessionId'}}   → {archivedSessionIds}  // L398-400
'workspace/pinSession'   {'request': {'sessionId'}}       → {pinnedSessionIds:[…]}  // workspaces_api.dart L169-175
'workspace/unpinSession' {'request': {'sessionId'}}       → {pinnedSessionIds}      // L179-184
'workspace/rename'  {'request': {'workspaceId','title'}}  // L139-141
'workspace/delete'  {'request': {'workspaceId'}}          // L149-151
'workspace/insertBefore' {'request': {'workspaceId','beforeWorkspaceId'?}} → {workspaceIds}  // L158-163
'workspace/create'  {'request': {'path'}} → {workspace, created}        // session_api.dart L968-970
// 永久删除走桥（仅 HTTP carrier）
GET  /dsh-go/v1/sessions/deletion        → supported: true|false        // session_deletion_api.dart L12, L20-31
POST /dsh-go/v1/sessions/delete   body {"sessionId": id}  → {deleted:true, sessionId}  // L13, L46-67
// 导出对话日志
GET /api/session.export?sessionId=…&includeDescendants=true  → ZIP 字节   // session_export.dart L35-37
```

**历史分页**

```dart
// session_api.dart L699-723
'session/page' {'request': {
  'address': {'kind':'session','sessionId': id},   // 子代理为路由地址（agents_api.dart L235-236）
  'throughSeq': <你手里最新的 seq>, 'beforeSeq': ?<你手里最旧的 seq，向上翻页时传>,
  'maxMessages': ?500, 'turnWindow': ?{'minMessages':50,'minTurns':2}}}}
→ {records: [{event: <SessionLogEvent>}], hasMore: bool}
```

`throughSeq` 定尾页，`beforeSeq` 取更早；重连补洞时循环 `_fill(from, before, through)`（L1450-1475）。

**模型 / 模式 / 权限切换**

```dart
'models/catalog'（旧主机 'session/modelCatalog'）      → ModelCatalog{providers…}   // L808-824
'session/selectModel' {'request': {'sessionId','provider','model','reasoningEffort'?}}
                     → {selected:{provider,model,reasoningEffort}, defaultSave?}      // L863-873
'models/initializeDefaultModel'（旧 'session/initializeDefaultModel'）                 // L828-841
'llm/listProviders'                 → [{id,name}]                                       // L880
'llm/listConfigurableProviders'     → [ConfigurableProvider]                            // providers_api.dart L684
'llm/discoverModels'                → [DiscoveredModel]  // "获取模型"                   // providers_api.dart
'settings/describe'                 → 各命名空间 + schema（密钥打码）                    // engine_settings_api.dart L652
'settings/mutate'   {'ns','ops':[{op:'set'|'unset', path, value}],'expectedRevision'?} // L664-669
'settings/update'   {ns, …}        // features_api.dart L632
'credentials/set'   {'ref':'DEEPSEEK_API_KEY','value': key}；'credentials/unset' {'ref'}   // L904, L909
'credentials/describe' {'refs':[…]} → {ref: {configured, source, writable}}             // L893
'permissionPresets/catalog'         → {options, defaultOptions, defaultPreset}          // L921-940
'commands/execute'  {'agentId': sessionId, 'line': '/permission <preset>', 'submittedAttachments': []}
                   → {commandId, result:{kind:'success', text}}   // L950-961；/compact 超时放宽到 30 分钟
'commands/list'                    → 斜杠指令列表   // app/lib/state/commands_state.dart L312
'agentPresets/list' | 'agentPresets/read' {'id'} | 'agentPresets/select'              // features_api.dart L601-619、editors_api.dart L203
'agentTeams/setEnabled' {'rootSessionId'?,'enabled'}（经 RpcResult，可缺席）             // agent_team_api.dart L50
```

计划模式：上游 `/plan` 命令 + `exit_plan_mode` 工具（`runtime/patches/dsh-plan-mode.diff`）；团队任务板与模式变化走 `session/control`。

**控制流 `session/control`**（L1000-1018，经 `_resilient` 自动重开）

```json
{"type":"baseline","value":{"projections":{"<sessionId>": {title, running, inbox, model, permissions, goal, agentTeam, conversationContinuation, …}}}}
{"sessionId":"…","seq":12,"key":"running","value":true}            // 0.2.x
{"sessionId":"…","seq":12,"changes":[{"key":"…","val":…}, …]}     // 0.2.2+ 批量
```

**附件 / 图片 / 文件**

```dart
// 首选原始字节路由（流式落盘），404 则回退
POST /api/session/uploadFileBinary?sessionId=…&name=…   content-type: application/octet-stream   // L536, L571-580
   → {ok:true, value:{receiptId, file:{…}}}；超时 10 分钟
'fileUploads/upload' {'agentId': sessionId, 'request': {'data': <base64>, 'name'?}}   // 内联回退，≤30 MiB  // L511-514, L557
'session/attachment' {'request': {'sessionId', 'attachment': ImageAttachment | 'attachmentId'}} → {attachment, data:<base64>}  // L638-643
'workspaceFiles/list' | 'workspaceFiles/read' | 'workspaceFiles/readBytes' | 'workspaceFiles/stat'    // workspace_api.dart L197-224、files_api.dart L70
GET /api/file?path=…   // 引擎文件路由（files_api.dart L175-177）
// Remote 主机的分块上传（ds-harness-remote workspace.upload.v1）
'workspace.upload.open' | 'workspace.upload.chunk' | 'workspace.upload.commit' | 'workspace.upload.abort'  // workspace_upload.dart
```

**插件**

```dart
'pluginManager/listBundles' | 'pluginManager/listPlugins'                                   // plugins_api.dart L642-650
'pluginManager/setBundleEnabled' {'name','enabled'}；'pluginManager/setPluginEnabled' {'id','enabled'}  // L655-660
'pluginManager/inspect' {'spec','options'?:{'registry'}}                                     // L666-669
'pluginManager/installBundle' {'spec','options'?:{enabled?,saveExact?,requestId?,approvedBuilds?,registry?}}  // L692-694
'pluginManager/cancelInstall' {'requestId'}；'pluginManager/waitForInstall' {'requestId'}   // L702, L717
'pluginManager/removeBundle' {'name'}；'pluginManager/registries'                           // L723-726
'pluginInventory/list' → Loader 条目、预设组成                                             // engine_settings_api.dart L676
// 进度：$events emit "plugin-manager/*"（installing / install-log / changed）          // plugins_api.dart PluginManagerEvent
// 原生插件桥
/dsh-go/v1/{capabilities,inventory,occupancy,contributions,views,invoke,assets,stream(WS),media,files,mentions/query,fence/render,hooks/before-send,hooks/event,attachments,canvas,storage}
/dsh-go/v1/plugin-config（及子路径）                                                       // dsh_go_api.dart L44-56、L105、plugin_config_api.dart L31
// 连接器 / MCP
'connectors/saveServer' | 'connectors/removeServer' | 'connectors/setServerEnabled' | 'connectors/scanImports' | 'connectors/importServers'   // custom_mcp_api.dart L94-113
'connectorAccounts/start' | 'connectorAccounts/cancel'；流 'connectors/watchServers'、'connectorAccounts/watch'  // connectors_api.dart L104-110
'mcpManager/probe' | 'mcpManager/restart'；流 'mcpManager/watch'                            // mcp_servers_api.dart L151-156
'dynamicCordisRunner/inventory' | 'stopFromPanel' | 'undefineFromPanel'                     // cordis_api.dart L261-278
```

**语音**

```dart
'speech/catalog' → {providers:[{id, phase, …}], providerId, limits{maxSeconds…}}      // speech_api.dart L207
'speech/prepare' {'providerId','downloadSource'?}；'speech/cancelPreparation' {'providerId'}   // L225-234
'speech/configure' {'providerId'?,'language'?}                                           // L239
'speech/transcribe' <16 kHz mono PCM16 WAV> → SpeechTranscript；流 'speech/follow'     // L247
// DeepSeek 朗读/识别：登录账号时走桥（token 不出引擎），否则手机直连
POST /dsh-go/v1/speech/tts  {"text","voice":"stella"|"tide"} → 24 kHz PCM16            // app/lib/speech/deepseek_speech.dart L276-277
POST /dsh-go/v1/speech/asr  <WAV multipart>（≤118 s、≤8 MiB）                            // L305
POST https://api.deepseek.com/v1/tools/tts | /v1/tools/asr（无账号时）                   // L197, L231
```

**分享 / 回放**

分享与回放**不走 DSH 协议**：客户端从 follow/历史拿到对话后本地脱敏（`app/lib/share_code/conversation_redact.dart`）、打包为 `.dshgo`、渲染分享卡、生成回放；托管链接经 Cloudflare Worker（`services/share-worker`）端到端加密上传，密钥只在 URL `#k=`。唯一的服务端交互是 Worker 的托管链接 API 与 `usage/collect`（`/dsh-go/v1/usage/collect`，仅 loopback）。

**手机操控**

手机操控**不走 DSH 远程协议**：引擎侧 MCP 工具调用 → 桥回调 `/dsh-go/v1/phone/<action>`（`phone_callback.dart` L379）→ App 平台通道 `dsh/phone`（+ `/events`、`/preview`、`/operator`、`/trace`）→ Android `PhonePlugin` → `SafetyGate` → 无障碍/后台屏/shell。每步确认卡仍以普通审批（`approval/request`）或原生确认卡形式出现。

**用量 / 配额**

```dart
// 用量随 session/control 投影与 follow 事件下发（projections.tokenUsage / contextPressure / contextBreakdown）
'account/getBalance' | 'account/getProfile' | 'account/getState'        // app/lib/state/account_api.dart L388, L380, L308
'account/startSignIn' | 'account/cancelSignIn' | 'account/signOut'      // L363, L372, L376
'appAuth/usage'（订阅额度）| 'appAuth/list' | 'appAuth/begin' | 'appAuth/poll' | 'appAuth/answer' | 'appAuth/cancel' | 'appAuth/signOut'  // subscriptions_api.dart L200-234
'account/getNotifications' | 'account/getNotificationContent' | 'account/reportNotificationEvent'  // account_notifications_api.dart
流 'account/watch'
POST /dsh-go/v1/usage/collect   // 匿名统计，仅 loopback   // app/lib/usage/usage_stats.dart L353
```

**其他常用端点**（均在 `harnessRemoteAllowlist` 内，Remote 隧道可用）

```dart
'goals/get' | 'goals/create' | 'goals/edit' | 'goals/pause' | 'goals/resume' | 'goals/complete' | 'goals/clear'   // goals_api.dart L316-370
'/timeline/edit' {…}（importTree / removeTree / control / delivery / annotate / priority）  // timeline_api.dart L113
'job/list'（流）| 'job/follow' {'…','from'?}（流）| 'job/kill' {'…','jobId'}    // features_api.dart L555-563
'terminal/environment' | 'terminal/shells' | 'terminal/list' | 'terminal/create' {'…','id','shellPath'?} | 'terminal/rename' | 'terminal/resize' {'…','cols','rows'} | 'terminal/write' | 'terminal/close'；流 'terminal/attach'（本机）/ 'terminal/follow' + 'terminal/retain'（Remote）；主机终端 'hostTerminal/capabilities|create|list|rename|resize|write|close|environment'，流 'hostTerminal/follow|retain'   // terminal_api.dart
'skills/list'；$events 'skills/change'                                    // features_api.dart L580
'schedule/catalog' | 'schedule/history' | 'schedule/update' | 'schedule/edit' | 'schedule/delete' | 'schedule/run'   // L423-536
'subagents/prompt' | 'subagents/list' | 'subagents/interruptByParent' | 'subagents/interruptByUser'   // agents_api.dart L294
'deviceHub/list' | 'deviceHub/requestLogout'；流 'deviceHub/presence'    // device_hub_api.dart
'sessionAutoResume/watch'（流）| 'sessionAutoResume/decide' {'resume':[…],'dismiss':[…],'acknowledge'?}   // session_auto_resume_api.dart L111-170
'messageFeedback/list' | 'messageFeedback/put' | 'messageFeedback/delete'   // messages_api.dart L190-229
'fileReferences/list' | 'sessionReferenceResolver/candidates'                // references_api.dart L107-114
'cotTranslation/limits' | 'cotTranslation/translate'                         // cot_translation_api.dart L109-120
'execHostOption/state' | 'execHostOption/listDirectories' | 'execHostOption/setSelection' | 'execHostOption/clearSelection'  // exec_hosts_api.dart L98-125
'directoryPicker/list' {'path'?} | 'directoryPicker/createDirectory'        // workspaces_api.dart L123-128
'workspace/follow'（流）；'workspaceFiles/changes'（流）                     // session_api.dart L997、workspace_api.dart L260
'deepseekChatImport/limits'；GET /api/deepseek-chat-import/account；POST /api/deepseek-chat-import/archive（NDJSON 流）   // deepseek_import_api.dart L94-128
```

### 4.3 Remote 隧道特有（`packages/dsh_remote`）

- 隧道内 RPC：`harness.remote.call`（`tunnel_carrier.dart` L446）；大消息 `harness.remote.transfer.{open,chunk,read,close,commit}`（512 KiB 分块，上限 288 MiB；L563-580）。
- 能力探测：`harness.transport.describe` 必须声明 `harness.remote.v3`；可选 `remote.secure.16m.v1`、`remote.history.compact.v1`（`remote.history.configure {compact}`）、`remote.compaction.async.v1`（`harness.remote.compaction.submit`）、`dsh.web.v1`、`harness.terminal.v1`、`session.transfer.export.v1|import.v1`、`workspace.upload.v1`、`workspace.read.binary.v1`、`workspace.download.binary.v1`。
- 会话备份：`session.transfer.export.{open,read,close}` / `session.transfer.import.{open,chunk,commit,status}`（`session_transfer.dart`）。
- 账号服务端：`/api/v1/auth/{oauth/providers,oauth/start,oauth/status,oauth/qr/start,oauth/qr/<id>,login,me,refresh}`、`/api/v1/devices`、`/api/v1/devices/register`、`/api/v1/devices/self`、`/api/v1/devices/<id>/presence`、`/api/v1/routing/hosts/<hostId>`（网关发现）、`/api/v1/turn/credentials`、`/api/v1/device-pairing/{resolve,sessions/…}`、`/api/v1/device-memberships/<id>`。
- 控制 WS：`hello` → `connect.request` → `connect.accepted` →（可选）Relay 节点 `relay.attach` → `relay.ready` → `transport.selected` → Noise IK。
- **允许清单 `harnessRemoteAllowlist`**（`carrier/remote_endpoints.dart` L120-214）：仅清单内端点可过隧道，其余 `METHOD_NOT_ALLOWED`（`details.remote = true`）；隧道**无上行 item**（`supportsUplink = false`）；每连接最多 16 条流。清单全文见该文件：24 条流端点 + 90 个 unary 端点（含 2 个符号常量），合计 114 条。

### 4.4 桥路由 `/dsh-go/v1/*` 一览

出处：`runtime/bridge/dsh-go-bridge/lib/index.js`（`CAPABILITIES` L52-56）、`docs/architecture.md` §2.4。

| 家族 | 路由 |
|---|---|
| 能力 | `capabilities`、`runtime-capabilities`、`inventory`、`occupancy` |
| 原生插件 | `contributions`、`views`、`invoke`、`assets`、WS `stream`、`media`、`files`、`mentions/query`、`fence/render`、`hooks/before-send`、`hooks/event`、`attachments`、`canvas`、`storage`、`plugin-config` |
| 会话 | `sessions/deletion`、`sessions/delete` |
| 语音 | `speech`、`speech/tts`、`speech/asr` |
| 执行主机 / 终端 | `exec-hosts`、WS `exec-hosts/channel`、`hostTerminal/*` |
| 外部 Agent | `agent-backends`、`agent-backends/sessions`、`agent-backends/image`、WS `agent-backends/channel`、`agent-host`、`lifecycle` |
| 伙伴 | `companion/*`（memory、recall、signals、tasks、prompt-context、screen-lines、usage、session-tools、auxiliary、lookup） |
| 网关（桌面） | `gateway`、`dsh`（`{action:"start"|"install"}`）、`remote-account` |
| 其他 | `phone/<action>`、`usage/collect` |

统一错误 `{error:{code,message}}`；未知路由 404 `route-not-found` 作为旧桥降级判据。

---

## 5. 视觉规范

### 5.1 设计原则

- "雾蓝玻璃（Mist Glass）"：**手工构造 ColorScheme，不用 `ColorScheme.fromSeed`**（M3 tonalSpot 会把种子推成高彩度）。比例：70% 中性面（渐变+玻璃）、25% 文字与细线、≤5% 强调色（`themes/palette.dart` L12-30）。
- 浅色不用纯白、深色不用纯黑做大面积面色；纯白只出现在玻璃高光与主按钮字上。
- 浅深两套都关掉 M3 elevation 着色（`surfaceTint: Colors.transparent`），层次靠玻璃与细线。

### 5.2 六套主题色（`themes/accent.dart`）

OKLCH 推导，所有配色同一把尺子：主色 L 0.53（黛青 0.47、石墨 0.30）、彩度封顶 0.13。每套含浅/深两套 seed、pressed、container/onContainer、bubble、glow、haze（左下角光晕）与中性色相/彩度。

| 名称 | id | 浅色主色 `seed` | 深色主色 `seedDark` | 浅色容器 | 用户气泡（浅/深） | 光晕 glow（浅/深） | haze（浅/深） | 中性色相 / 彩度倍数 | 出处 |
|---|---|---|---|---|---|---|---|---|---|
| **雾蓝**（默认） | `mist` | `#4B67B4` | `#97B1F0` | `#DEE8FF` | `#D9E4FD` / `#293144` | `#ABC3FC` / `#51679D` | `#D5CBEB` / `#514765` | 266°（基准）/ 1.0 | L127-148 |
| **黛青** | `daiqing` | `#236185` | `#8CB9D7` | `#DBEAF5` | `#D6E7F3` / `#26333C` | `#A2CAE5` / `#466E88` | `#C7D0EC` / `#444C66` | 238° / 0.9 | L150-170 |
| **暮紫** | `dusk` | `#726291` | `#B8ABD2` | `#EAE5F4` | `#E6E1F1` / `#332F3B` | `#C8BDE1` / `#6D6284` | `#E6C7D7` / `#5F4353` | 295° / 0.85 | L172-193 |
| **松石** | `turquoise` | `#34766F` | `#8DBEB7` | `#DBECE9` | `#D6E8E6` / `#263533` | `#A3CEC8` / `#47726D` | `#B9D7E3` / `#34525E` | 190° / 0.7 | L195-216 |
| **琥珀** | `amber` | `#8D6636` | `#CCAC87` | `#F2E6D9` | `#EEE2D3` / `#392F24` | `#DCBE9D` / `#7F6343` | `#EAC8C1` / `#64443D` | 75° / 0.75 | L218-239 |
| **石墨** | `graphite` | `#2C2E32` | `#E5E8ED` | `#E3E6EC` | `#E0E3E8` / `#2E3034` | `#BBBEC3` / `#616368` | `#CED1D6` / `#4A4D52` | 262° / 0.25 | L241-261 |

- 顺序：`presets = [mist, daiqing, dusk, turquoise, amber, graphite]`（L263）。另有 `custom`（`AppAccent.derive`，任意取色推整套，L353）与 `wallpaper`（Android 12 动态取色）。
- 浅色主色上一律白字（≥4.5）；深色主色上用同色相深墨字（≥7）。`guard()` 沿明度二分 24 步保证 3:1 / 4.5:1（L392-405）。

### 5.3 页面背景与中性色（`themes/palette.dart`）

| 角色 | 浅色（晨雾蓝纸面） | 深色（深海石板） |
|---|---|---|
| 渐变顶 / 底 | `#EBF1FE` / `#F6F7FC` | `#1D222C` / `#1B1C23` |
| 不透明面 `mist`/`night` | `#F0F4FD` | `#1C1F28` |
| 面阶 lowest…highest | `#FBFCFF` `#F6F9FE` `#EEF1F9` `#E7EBF4` `#DFE4EE` | `#14171E` `#232730` `#272C36` `#2D323C` `#343944` |
| 主文字 | `#1E232E` | `#E6E9F0` |
| 次级 / 三级 / 禁用 | `#4F5562` / `#646974` / `#A1A5AC` | `#B6BBC5` / `#9A9EA9` / `#656971` |
| 交互边界 / 分割线 | `#7E838D` / `#DCE0E8` | `#737781` / `#343841` |
| secondary（板岩蓝灰） | `#545E6F`，容器 `#E2E6F0` | `#B3BED2`，容器 `white@9%` |
| tertiary（暮紫：计划/目标/子代理） | `#6B578F`，容器 `#ECE5FB` | `#BEAEDE`，容器 `#3E3451` |
| 错误 | `#A54743`，容器 `#FFE2E0` | `#E69089`，容器 `#542C29` |
| 遮罩 `scrim` | `#0B111F` | 同 |

换配色时中性色由 `NeutralTones` 同明度、换色相得到；暮紫 tertiary 与错误色不随配色转。浅色渐变彩度 ≤ 0.019。

### 5.4 玻璃材质（`themes/surfaces.dart`）

四层 `enum GlassTier { chrome, sheet, card, pill }`（L21）。**只有 chrome / sheet 真模糊**（背后是会滚动的内容）；card / pill 只用半透明填充。

| 层 | 用途 | 浅色 fill | 深色 fill | blur σ | 饱和度 | 发丝线（浅/深） | 顶边高光 rim（浅/深） | 出处 |
|---|---|---|---|---|---|---|---|---|
| `chrome` | 顶栏胶囊、圆钮、输入条、底栏 | white 0.70 | smoke 0.72 | **18** | 1.3（深 1.2） | ink 8% / white 9% | white 85% / white 12% | L238-249、L292-303 |
| `sheet` | 底部弹层、菜单、**抽屉/侧栏** | mistLow 0.82 | sheetDark 0.86 | **24** | 1.4（深 1.2） | ink 7% / white 8% | white 90% / white 10% | L250-258、L304-312 |
| `card` | 设置卡、审批卡、工具组 | white 0.62 | white 0.05 | 0 | 1 | ink 6% / white 7% | white 70% / white 6% | L259-265、L313-318 |
| `pill` | 思考胶囊、模型胶囊、chip | white 0.55 | white 0.06 | 0 | 1 | ink 7% / white 8% | white 75% / white 8% | L266-273、L319-323 |

- 发丝线宽 0.5；阴影只画在形状**外部**（chrome：`ink@8% blur 24 offset(0,8)` + `ink@5% blur 3 offset(0,1)`；sheet：`ink@10% blur 32 offset(0,8)`）。
- `fallbackFill`：关模糊时用接近不透明的实色（chrome `mistLowest@96%`，深 `smoke@97%`）。
- **侧栏填充**：抽屉用 `GlassTier.sheet`（`sessions_drawer.dart` L359-361：静止 `GlassSurface(tier: sheet)`，滑动时 `SlidingGlass`），下拉时带视差（`home_shell.dart` `_SideParallax` L614）。
- 自定义壁纸下 `forWallpaper()` 把 card/pill 调成 white 36%/34%（浅）、white 6%/7%（深），并开启文字保护（L181-213）。
- 绘制顺序（`ui/theme/glass.dart` 头注释）：模糊背后 → 叠半透明填充 → 发丝描边 + 顶边高光 → 外投影。

### 5.5 背景 `ui/theme/backdrop.dart`

- 结构：`Stack[ IgnorePointer > RepaintBoundary > CustomPaint(_BackdropPainter) , (壁纸视频层) , Material(transparency)(child) ]`（`AppBackdrop.build` L87-148）。水波纹画在背景**之上**。
- 底层：`backdropTop → backdropBottom` 竖向渐变；主题包可换 `linear(vertical|diagonal|horizontal)` / `radial(center 0,-0.35)`（L1605-1623）。
- **两团光晕**（`corners` 布局，L1627-1642）：主色光晕圆心 `(0.92·W, 0)`、半径 `0.62·longestSide`；次光晕圆心 `(0, H)`、半径 `0.55·longestSide`；径向渐变 `color → alpha 0`，透明度浅色 0.42 / 0.38、深色 0.28 / 0.24（已含在 `glowPrimary/glowSecondary`）。另有 `top` / `bottom` / `center` 三种布局。
- **纹理**（`_PatternTiles`，L805-925）：`lines` 周期 28、`diagonal` 16、`waves` 32（振幅 = 周期 × 0.16，24 步）、`grain` 0.5、默认 24，再乘 `patternScale` 与 `patternOpacity`。噪点用 **xorshift32，固定种子 `0x2545F491`，128×128 像素一张补丁**，每台设备每一帧都一样（L913-923）。
- **雾罩 `BackdropVeil`**（L962-1075）：在浮动控件（输入条、顶栏）下方重画一条与整屏背景严丝合缝的背景带——`solidHeight`（实心高度，由布局后写入、不触发重建）+ `feather`（默认 **14**，羽化淡出）；顶部版 `BackdropVeil.top`。可选 `progressiveBlur`（`AppMotion` 门控）叠 `ProgressiveBlur`，`blurSigma` 默认 **8**，用 `SingleChildLayoutDelegate` 定位（L1091-1157）。不用遮罩裁内容，因为列表里的玻璃卡片要采样真背景。
- 壁纸：图片预先烘焙软化（上限 2048px）；视频帧模糊 σ 与明暗调色随帧画（`_ClipLayer` L264-350）。
- 所有页面共用同一张背景：切页时背景不动，只有前景变。

### 5.6 字体与字号（`ui/theme/typography.dart`）

- 界面字体：系统默认 sans（`sansFamily = null`），不用自定义字体；等宽 **JetBrainsMono**（`monoFamily`，关闭 `calt`/`liga` 连字，`monoFeatures` L43-47），字体文件 `assets/fonts/JetBrainsMono-{Regular,Medium,Bold,Italic}.ttf`（OFL）。
- 文字阶（`textTheme` L231-262）：display 36/32/28 w300；headline 26/22/20 w600；title 18/16/14 w600；body 16/14/12 w400（行高 1.65/1.55/1.5）；label 14/12/11 w600。统一 `TextLeadingDistribution.even`。
- 对话正文字号用户可调 8–32（默认 16），等比缩放，仍跟随系统字体缩放。
- 鲸屿另有 `WhaleIslandSerif`/`WhaleIslandItalic`。

### 5.7 图标（`ui/theme/app_icons.dart`、`dsh_glyphs.dart`）

- **Phosphor Regular**（1.5 描边、圆端、圆角、几何），选中/点亮/开启态用同一骨架的 **Fill**。自建子集字体 `assets/fonts/DshIcons.ttf`（`app/tool/make_icon_font.py` 生成，`DshGlyphs` 约 240 个字形，`AppIcons` 约 379 个语义别名）。业务代码只写 `AppIcons.xxx`，不写 `Icons.*`。
- 按角色命名不按图形命名（`regenerate` 与 `refresh` 都是逆时针箭头）；`send = arrowUp`、`more = dotsThree`、`allFeatures = dotsNine`、`steer`/`interrupt`/`queued`/`voice`/`fork`/`quote`/`readAloud` 等各有字形。
- "功能图标"磁贴另有三种样式（扁平双色 / 极简几何 / 玻璃渐变），见 `state/tile_style_state.dart`、`ui/features/feature_widgets.dart`。

### 5.8 圆角与间距（`ui/theme/shapes.dart`）

| 档 | 半径 | 用途 |
|---|---|---|
| xs | 6 | 行内代码、角标、进度条端头 |
| sm | 10 | Chip、工具图标块、小按钮、菜单项高亮 |
| md | 14 | 卡片、代码井、输入框、菜单、主按钮 |
| lg | 20 | 用户气泡、审批卡、设置分组卡 |
| xl | 28 | 输入条 composer、底部弹层（仅上两角）、对话框 |
| pill | StadiumBorder | 顶栏胶囊、模型胶囊、发送键、思考胶囊 |

全部用**连续曲率 Squircle**（`squircle.dart`），不是普通 `RoundedRectangleBorder`。间距：2/4/8/12/16/20/24/32；页面水平留白 16；同一轮内 8、换轮 24；阅读列宽 720，浮动控件离列边 12（L62-91）。

### 5.9 动效（`ui/theme/motion.dart`、`page_transitions.dart`）

原则：**安静、短、跟手**（文件头注释）。

| Token | 时长 | 用途 |
|---|---|---|
| `press` | 90ms | 按压缩放、涟漪起点 |
| `quick` | 160ms | 淡入淡出、图标交叉切换、复制成功勾 |
| `standard` | 240ms | 小块展开收起、列表项进出 |
| `collapse` | 280ms | 思考块/工具行折叠展开（`easeInOutCubic`） |
| `emphasized` | 340ms | 胶囊变形（顶栏展开、模型选择器）、抽屉落位 |
| `sheetIn` / `sheetOut` | 380 / 260ms | 底部弹层进/出 |
| `glassIn` | 120ms | 弹层停稳后模糊透出来 |
| `slow` | 480ms | 页面级过场、安装进度切换 |
| `breath` | 2400ms | 环境呼吸（宠物进度光、连接中状态点） |

- 曲线：`std = Easing.standard`、`enter = emphasizedDecelerate`、`exit = emphasizedAccelerate`、`glide = Cubic(0.32, 0.72, 0, 1)`（拖拽/抽屉落位）、`collapseCurve = easeInOutCubic`。
- 弹簧：`pressSpring` 150ms；`layoutSpring` 350；`sheetSpring` 500；`flingSpring` 500 / bounce 0.15；`releaseSpring` 320 / 0.45；`popSpring` 380 / 0.2；`thumbSpring` 320 / 0.15；`riseSpring` 420 / 0.18。
- 系统开"减少动画"时 `AppMotion.of` 取 0；环境动画停静止帧。性能档（自动/完整/轻量）再门控玻璃模糊、渐进边缘模糊、思考文字扫光、文字乱序出场、弹出工具栏动效。
- 页面过渡：`AppPageTransitionsBuilder` 统一；模式切换用 Libraries.dev Distortion waves（`ui/fx/waves/distortion_wave.dart`）；详情页大标题 ↔ 紧凑标题过渡。规范见 `docs/design/polish-guide.md`、`.agents/skills/flutter-motion/SKILL.md`。

### 5.10 桌面图标与启动画面

- 四套图标：雾蓝（默认）、夜幕、霜白、墨（`res/mipmap-*/ic_launcher{,_night,_frost,_ink}*.png` + `ic_launcher_monochrome.xml`）；可另建"图片快捷方式"。
- 启动画面：默认约 4 秒小鲸鱼跃水（`assets/whale/whale_1..4.png` + `whale.json`），可换自定义图片/动图/视频。

---

## 6. 品牌 / 吉祥物

出处：`ASSETS.md`、`app/assets/brand/`、`app/tool/make_brand_mark.py`。

| 素材 | 含义 | 位置 | 授权 |
|---|---|---|---|
| **DSH Go 品牌标识「鱼尾与气泡」** | 一条鲸鱼尾巴 + 一个气泡；蓝色渐变（`#4261CD → #5E93E1` 为主，鳍 `#4E68CE→#6692DB`，腹部 `#839AE6→#7075D2`，气泡 `#779EE6→#7075D2`），在启动器 108 网格里拟合 | `app/assets/brand/glyph-{light,dark,mono}.svg`、`tile.svg`；生成 `ui/shell/brand_glyph.g.dart`、`brand_mark.dart`、各端启动图标 | **不在 AGPL 内**，版权归 ccch1mneyyy（DSH-TUI），衍生作品发布须换成自己的名称与素材 |
| **Deepy 小鲸鱼** | 像素鲸鱼桌宠，DSH-TUI 的吉祥物 | `app/tool/pet_src/deepy-whale/` → `app/assets/pets/deepy-whale/` | 同上（源文件按 Clawd on Desk 主题包格式制作，只沿用格式） |
| **小粉鱼** | 半身桌宠，ccch1mneyyy 用 AI 生成的原创形象 | `app/tool/pet_src/pink-fish/` → `app/assets/pets/pink-fish/` | 同上 |
| **鲸娘** | 像素鲸鱼娘表情，DSH-TUI 吉祥物；求 Star 弹窗贴纸 `star_whale.webp`、满月纪念 `star_month1.webp` | `app/tool/pet_src/whale-girl/` → `app/assets/pets/whale-girl/`、`app/assets/star/` | 同上 |
| **鲸鱼尾巴图形** | `app/assets/whale/` 四张：其中一张是 **DeepSeek 官方图标**（仅用于表明连接的是 DeepSeek 服务），其余是基于它的二创 | `app/assets/whale/` | 商标归 DeepSeek；不在 AGPL 内 |
| 品牌口号 | `dsh-go — DeepSeek Harness 装进口袋：手机本机运行，也能遥控你的电脑。`；官网 `go.chimneys.ai`；社区 `forum.chimneys.ai` | `README.md` | — |
| 吉祥物出现处 | 启动画面（小鲸鱼跃水）、状态宠物（输入框上方）、分享卡 lockup、Star 弹窗贴纸、鲸屿 3D 小鲸鱼机位 | 见各节 | — |

> **对我们的要求**：这些形象与品牌图形**不能照搬**（版权保留）。可借鉴的是"有一个吉祥物 + 一套四色图标 + 一段品牌启动动画 + 会冒泡提醒的状态宠物"这一**结构**。

---

## 7. 对我们的实现要求（验收表）

列：功能 ｜ dsh-go 做法 ｜ 我们需实现的交互 ｜ 依赖的协议调用。ID 对应 §1。"DSH 协议"指 §4 的 method；"桥"指 `/dsh-go/v1/*`（**需主机装 dsh-go-bridge，普通 DSH 没有，我们必须按"能力缺席则降级"处理**）；"原生"指平台通道；"无"指纯客户端。

### 7.1 首启、连接、主机（O、H）

| ID | 功能 | dsh-go 做法 | 我们需实现 | 依赖的协议调用 |
|---|---|---|---|---|
| O-03 | 运行方式选择 | 本机 / 远程 / 仅角色扮演 三选一，卡片写明资源需求 | 首启三选一；资源不足时给推荐标签 | 无（仅检测） |
| O-07 | 连接 DeepSeek 页 | 账号登录 / API Key / 其他渠道 / 稍后 | 同左四动作；Key 即填即存并同步进引擎 | `credentials/set`、`account/startSignIn`、`account/getState` |
| O-04/05/06 | 精简、外观、权限步骤 | 首启顺带问精简模式、明暗配色、功能与系统权限 | 三步可选、可跳过 | 无 |
| H-01 | 切换主机 | 抽屉底部主机名 → 本机或远程列表；记住上次主机 | 主机切换面板 + 状态点 + `连接上次使用的主机` 开关 | `session/list`、`$events` ready |
| H-04 | SSH 主机表单 | 主机/用户/端口 + 密码或私钥 + 托管 DSH / 已有 DSH（端口+登录令牌）/ 仅 Agent + 工作目录 + TOFU + 测试连接 | 完整复刻；密钥与令牌只进安全存储；指纹核对弹层 | dartssh2；托管：远端 `dsh web --host 127.0.0.1 --port 0 --no-open` + 解析日志 token；已有：`GET /?token=`（`hostHeader` 覆盖） |
| H-07 | DSH Remote | 账号 OAuth / 密码 / 扫码；pin 指纹；LAN→P2P→TURN→Relay 回落 | 账号登录页、二维码、指纹确认、网络详情 | `packages/dsh_remote`：`/api/v1/auth/*`、`/api/v1/routing/hosts/*`、Noise IK、`harness.remote.call`、`harnessRemoteAllowlist` |
| H-11 | 桌面配对 | 扫码 / 粘贴 `dshgo://pair?k&s&n&a&r` | 扫码页 + 配对链接解析 + 设备列表 | `dsh-go-gateway/1` Noise IK；`/dsh-go/v1/dsh`、`/gateway` |
| H-05/06 | 连接失败与网络详情 | 按原因给重新连接/重新登录/重新信任；路径/耗时/RTT/回落原因 | 同左；不自动重放写操作 | mux 状态、`client.remoteCarrier.reconnect()` |
| H-08 | 已登录的设备 | 列表 + 远程退出 | 设备列表页；注销不乐观删除 | `deviceHub/list`、`deviceHub/requestLogout`、`deviceHub/presence`（流） |
| H-09 | 对话备份 | 备份到手机 → 切主机 → 恢复；待核对 | 加密备份 + 恢复页 | `session.transfer.export.*` / `import.*`（Remote 隧道） |
| H-12 | Remote 网页版 | 内置 WebView + 一次性票据 | WebView 页 + `重试` | `dsh.web.open`、`/__remote/session` |
| H-14 | 本机引擎页 | 启停/自动启动/安全模式/日志/装/重置/卸载/索引救援/目录共享 | 按 Phase 决定范围；若做需完整状态机 | 原生 `dsh/runtime`（+ `/events`）；token 来自 stdout |
| **GAP** | **直连 HTTP 主机** | **dsh-Go 无此入口** | 若产品要"只填 `http://host:3081`"：新增主机类型 `direct`——用户填地址（可选 token 或完整启动 URL）；若代理不改写 Host 则必须带 `Host: 127.0.0.1:<上游端口>` 覆盖；401 时提示补 token | `DshConnection(hostHeader:)` + `GET /?token=` + `/api/remote.mux`；cookie 按**覆盖后的 authority** 命名 |

### 7.2 会话列表（L）

| ID | 功能 | dsh-go 做法 | 我们需实现 | 依赖的协议调用 |
|---|---|---|---|---|
| L-01 | 抽屉 | `≡` / 左缘右滑 / 宽屏常驻；sheet 玻璃 + 视差 | 同左；拖动跟手、松手弹性落位 | 无 |
| L-02 | 切换模式 | 工作 / 伙伴 / 酒馆 / 网页 | 至少 工作 / 网页（伙伴、酒馆按范围） | 无 |
| L-04 | 筛选 | 全部 / 运行中 / 待确认 / 未读 | 四个筛选 chip | 客户端过滤（`running`、`inbox`、未读本地记） |
| L-05 | 文件夹 | 排序、新建、管理、标记颜色 | 文件夹行与菜单 | 本地存储 + `parentSessionId`/工作区 |
| L-06 | 会话行 | 标题/工作区/时间/状态胶囊 | 同左 | `session/list` 的 `items[]` + `$events` `api-session/added|removed|status|activity|error` |
| L-07 | 长按菜单 | 置顶/重命名/移到文件夹/分享/多选/归档/永久删除 | 全部八项 | `workspace/pinSession|unpinSession`、`session/rename`、`workspace/archiveSession`、`POST /dsh-go/v1/sessions/delete`（先 `GET …/deletion`） |
| L-08 | 多选 | 批量置顶/归档/删除；返回键退出 | 同左；批量失败逐条反馈 | 同上 |
| L-09 | 归档撤销 | 4 秒撤销条 | SnackBar 撤销 | `workspace/unarchiveSession` |
| L-11 | 新对话 | 首条消息才建会话 | 延迟创建；预设与工作区选择 | `session/create`（可选 `cwd`/`workspaceId`/`agentPreset`） |
| L-12 | 搜索 | 标题 / 标题+内容（FTS5） | 两种模式；不支持时降级为仅标题 | `session/search` `{query}` |
| L-13 | 加载与空态 | 下拉刷新、补读、空态 | 三种空态 + 刷新 | `session/list`（可在 Isolate 解码） |
| L-14 | 底部栏 | 主机名 + 状态点 + 设置 + 全部功能 | 同左；长按齿轮 = 搜索设置 | 无 |
| L-15 | 恢复横幅 | 重启后恢复：全部接着做 / 看看 | 横幅 + 勾选 | `sessionAutoResume/watch`、`sessionAutoResume/decide` |
| L-03 | 来过的日子 | 月历 + 年热力图 + Star 数 | 可选（按范围） | `session/list` 的 `updatedAt` |

### 7.3 对话页（C）

| ID | 功能 | dsh-go 做法 | 我们需实现 | 依赖的协议调用 |
|---|---|---|---|---|
| C-01 | 顶栏 | ≡、标题（重命名）、状态行、模型胶囊、子代理胶囊、通话、新对话 | 全部；状态行五种文案 | `session/rename`、`session/control`（running） |
| C-02 | 输入框与全屏编辑 | 长按 `+` 变 `↑` 全屏；滑开取消 | 同手势 | 无 |
| C-03/04 | 发送键与发送方式 | 三态；长按：插话 / 中断并发送 / 排队 / 接着说 | 同左；停止后自动发排队 | `session/prompt` mode `steer`/`queue`；`session/cancel` 后再 `prompt` |
| C-16 | 插话/排队消息条 | 立即发送 / 改为插话 / 撤回 | 三动作；撤回回输入框 | `session/updateQueue` action `remove`/`steer`；`agent/inbox/spliced` 事件 |
| C-05 | `+` 面板 | 相册/拍照/文件 + 通话 + 生成 + 插件工具 + 本对话（权限/计划/确认） | 全部磁贴；`本对话` 区直接切换 | 见各行 |
| C-06 | 附件 | ≤9 个；200 MB | 限制与预览条 | `POST /api/session/uploadFileBinary` → `receiptId`；`fileUploads/upload` 回退；Remote：`workspace.upload.*` |
| C-07 | 语音输入 | 长按说话 / 点按听写 / 接着说；四种识别源 | 同左；离线模型可选 | `speech/transcribe`、`speech/catalog|prepare|configure`；桥 `/dsh-go/v1/speech/asr`；原生音频 |
| C-08 | 斜杠指令 | `/` 面板 + 结果卡片 | 面板 + 结果卡片 + 各指令文案 | `commands/list`、`commands/execute`（`/compact` 30 分钟超时） |
| C-09 | `@` 引用 | 文件/文件夹 + 其他对话；键盘导航 | 同左；chip 显示 | `fileReferences/list`、`sessionReferenceResolver/candidates`；文本语法 `@path`、`@[label](dsh-session:…)` |
| C-12 | 外接键盘 | Ctrl+Enter 发送；双击 Esc 停止 | 同左（设置项 Enter 发送） | `session/cancel` |
| C-14 | 回答待答问题 | 输入框直接回答 | 模式切换提示 | `user-questions/request` → `$events/result` |
| C-15 | 用户消息 | 长按 → 编辑后重发 / 更多 | 同左；未送达可编辑重发 | `session/prompt`（新 requestId） |
| C-17 | Markdown | gpt_markdown 全特性 + 流式修补 | 同左；告示块五种 | 无 |
| C-18 | 代码块 | 复制、换行切换、高亮、diff、ANSI、行范围 | 同左 | 无 |
| C-19 | 表格 | 表头加粗、可选底色、全屏 | 同左 | 无 |
| C-20 | 数学 | val_latex_flutter | 同左或等价引擎 | 无 |
| C-21 | Mermaid | 源码 + WebView 预览 | 同左（离线时提示需联网） | 无（CDN） |
| C-22 | HTML 块 | 页/代码互换、沙箱预览、让 AI 修复 | 同左 | "让 AI 修复" = 新 `session/prompt` |
| C-23 | 链接 | 外链系统开；`dshgo://open/<page>` 内开 | 自定义 scheme 内页路由 | 无 |
| C-24 | 图片 | 8×/2.5× 缩放、组内滑动、保存/分享 | 同左 | `session/attachment`、`GET /api/file?path=` |
| C-25 | 思考块 | 固定 3 行、展开/收回、完成后收起、扫光、翻译 | 同左 + 设置开关 | 流 `reasoning-delta`；`cotTranslation/translate` |
| C-26 | 工具行 | 状态、折叠、详情四页签、输出截断 | 同左 | `tool/call`、`tool/result` 事件 |
| C-27 | 改动卡片 | 文件数 → diff 页 | 同左 | `tool/result` 内 diff |
| C-28 | 交付文件卡片 | 预览/分享/保存/打开/复制路径 | 同左；`下载/DSH-Go` 目录 | `workspaceFiles/readBytes`、`GET /api/file` |
| C-29/30 | 操作行与长按菜单 | 复制/选择文字/引用/分享/朗读/再看一眼 + 重新回答/分叉/编辑后重发 + 插件项 | 全部项；两组布局；选区引用 | 复制/引用：无；分叉：`session/fork {atSeq}` |
| C-31/32/33/34/35 | 重新回答/编辑重发/分叉/版本 | 同对话内多版本切换 | 版本条 + `上一版/下一版` | `session/fork`（`forkAt` 会丢弃继承的排队项）、`session/updateQueue` |
| C-36 | 授权卡 | 允许本次 / 拒绝 / 允许此类 / 本对话都允许 | 卡片四按钮；命令/文件/原因核对 | `$events` `waterfall approval/request` → `POST /api/$events/result` `{clientId,eventId,outcome}` |
| C-37 | 自动允许 | 本对话放行胶囊，重启恢复 | 同左（客户端拦截后续审批自动回 allowed-once） | 同上 |
| C-38 | 提问卡 | 单选/多选/其他回答/提交/不回答/已答回执 | 同左 | `user-questions/request` → `$events/result` `{answers:[{id,selected,custom}]}` |
| C-39 | 提问计时 | 倒计时 + 事后补答 | 可选 | 流 `userQuestions/attachWait`；`userQuestions/answer` |
| C-40/41 | 失败与拦截 | 分类错误文案 + 继续/重试 | 至少 13 类文案；`继续` 与 `重试` | `continueConversation` = 空 `session/prompt`；重试用原 requestId |
| C-42 | 回合脚注 | 模型、tokens/秒、步数、缓存、轨迹 | 同左 | `usage` chunk、`step/start|end`、`assistant/message` |
| C-43 | Dock 状态条 | 待办条 / 目标条 / 时间线条 / 后台任务；叠放切换 | 至少待办条 + 目标条 | `todo/write`；`goals/get` 及 `goal/change`；时间线：`/timeline/edit`（桥） |
| C-44 | 用量/配额 | 上下文环、tokens、余额、订阅额度 | 同左 | `session/control` 投影 `tokenUsage`/`contextPressure`；`account/getBalance`；`appAuth/usage` |
| C-45 | 时间线 | 任务树、暂停/恢复/优先级/留言 | 需 DSH 0.3.0+；不支持则隐藏 | `/timeline/edit`（桥，HTTP carrier）+ 普通 `session/prompt` 通知 |
| C-46 | 滚动与流式 | 回到底部、待确认计数、出字节奏 | 同左 | 无 |
| C-47 | 历史分页 | 向上翻页；重连补洞 | 同左；`seq` 严格连续 | `session/page` `{address, throughSeq, beforeSeq, maxMessages:500, turnWindow}` |
| C-48 | 子代理对话 | 只读条、返回上级、无模型选择 | 同左 | `subagents/prompt`、路由地址 |
| C-50 | 回复评分 | 点赞/点踩 + 备注 | 可选 | `messageFeedback/put|list|delete` |
| C-51 | 朗读 | 每轮朗读键；去代码/表格/链接 | 同左 | 桥 `/dsh-go/v1/speech/tts` 或 DeepSeek API |
| C-52 | 语音通话页 | 实时通话、插话打断、跳过、后台保持 | Phase 4 可选 | ASR/TTS 同上 + VAD 判停（本地 ONNX） |
| C-53 | `/compact` | 进行中/取消/查询/恢复 | 同左 | `commands/execute '/compact'`；Remote：`harness.remote.compaction.submit` |
| C-54 | 计划模式 | 开关 + 状态文案 | 同左 | `commands/execute '/plan'`；`exit_plan_mode` 工具审批 |
| C-55 | 目标 | 目标条 CRUD | 同左 | `goals/get|create|edit|pause|resume|complete|clear` |
| C-56 | 定时任务授权卡 | 单独授权，2 分钟超时 | 若做定时任务则必须 | 提问卡变体（`schedule` 意图） |
| C-58 | 插件注入位 | 7 处 | 按范围；至少面板与输入框按钮 | 桥 `/dsh-go/v1/{contributions,views,invoke}`、WS `stream` |
| C-59 | 可视化回复 | dsh-ui 图表/函数图/卡片/小应用 | 按范围；至少图表与选项卡 | 桥 `fence/render`、`dsh-app` 沙箱 |
| C-60/61 | 媒体生成 | 生成模式胶囊、结果卡 | 可选 | 桥 `media/*`（`runtime/media/dsh-media`） |
| C-62 | 蜂巢消息 | 同伴消息行 | 可选 | `/dsh-go/v1/…`（hive） |

### 7.4 右面板、详情、终端（P）

| ID | 功能 | dsh-go 做法 | 我们需实现 | 依赖的协议调用 |
|---|---|---|---|---|
| P-01/02 | 左滑面板 | 信息 / 插件两栏；直达终端与详情 | 同左（可关手势） | 无 |
| P-03 | 基本信息 | 标题、用时、步骤、改动、tokens/秒、上下文 | 同左 | `session/projections`、follow 事件聚合 |
| P-04 | 快捷切换 | 工作区/执行在/模型/思考深度/权限/计划/预设/主机/版本 | 模型、思考深度、权限、计划可直接改 | `session/selectModel`、`commands/execute '/permission …' '/plan'`、`execHostOption/*` |
| P-05 | PR 追踪 | GitHub PR 行 | 可选 | GitHub API（非 DSH） |
| P-06 | 状态卡 | 进度/后台任务/子代理 | 同左 | `agentTeam` 投影、`job/list`、`subagents/list` |
| P-07 | 插件栏 | 面板集合 + 可排序快捷入口 | 按范围 | 桥 |
| P-08 | 对话详情页 | 轨迹/改动/文件/进度/上下文/子代理/后台任务/插件 | 至少轨迹、改动、文件、子代理 | `session/page`、`workspaceFiles/*`、`job/list|follow` |
| P-09 | 终端 | 常驻页签、控制键、选字、粘贴 | 完整终端页（xterm） | `terminal/create|list|attach|write|resize|rename|close`；Remote：`terminal/follow` + `write/resize` |
| P-10 | 工作区切换 | 列表 + 搜索 | 同左 | `workspace/follow` |
| X-01 | 工作区页 | 重命名/置顶/分组/移入/新建对话/导入/移除/添加 | 同左 | `workspace/rename|delete|insertBefore|create`、`directoryPicker/list|createDirectory`、`deepseekChatImport/*` |
| X-02 | 文件页 | 浏览/搜索/上传/预览七类 | 同左 | `workspaceFiles/list|read|readBytes|stat`、`GET /api/file` |
| X-03 | 后台任务 | 输出 + 停止 | 同左 | `job/list`、`job/follow`、`job/kill` |

### 7.5 设置（S）

| ID | 功能 | dsh-go 做法 | 我们需实现 | 依赖的协议调用 |
|---|---|---|---|---|
| S-01/02/03 | 入口、六分组、搜索设置 | 齿轮；行右侧状态；中英文与别称搜索 | 同左；搜索别名表 | 无 |
| S-04 | 顶部卡片 | 账号+余额、引擎状态、远程主机 | 账号 + 余额 + 主机 | `account/getBalance`、`account/getProfile` |
| S-11 | **主题** | 六套配色 + 自定义 + 跟随壁纸；明暗三态；功能图标三风格；四套桌面图标；启动画面；壁纸（图/视频/模糊/提亮压暗）；主题包 | **六套配色名称与主色照搬**（雾蓝 `#4B67B4`…）；明暗三态；壁纸与字号必做；图标/启动画面/主题包按范围 | 无 |
| S-12 | 对话字号 | 8–32，预览后保存，默认 16 | 同左 | 无 |
| S-13 | 完成后收起过程 | 默认开 | 同左 | 无 |
| S-14 | 通知 | 四类 + 实时活动 + 测试通知 | 四类 + 点击深链 + 通知栏允许/拒绝 | `$events` 驱动；应答走 `$events/result` |
| S-15 | 语音设置 | 声音、识别源、离线模型、通话七项 | 按 C-07/C-51/C-52 范围 | `speech/catalog|configure` |
| S-16 | 性能 | 自动/完整/轻量 + 四项动效细节 + 刷新率 | 性能档 + 减少动效 | 无 |
| S-17 | 后台运行 | 指引 + 音频/定位保护 + 状态 | 前台服务指引 | 原生 |
| S-18 | 系统权限 | 逐项状态 | 同左 | 原生 |
| S-19 | 隐私与分享 | 我的分享链接、分享配置、匿名统计 | 我的分享链接（若做托管链接） | Worker API |
| S-20 | 语言 | 跟随系统 / 中 / 英 | 同左 | 无 |
| S-21 | 精简模式 | 收起五类功能 | 按范围 | 无 |
| S-22 | 权限页 | 当前对话 / 新对话默认三档 + 确认 | 同左 | `permissionPresets/catalog`、`commands/execute '/permission …'`、`settings/update` |
| S-23 | 模型与渠道 | 渠道三组、添加渠道、模型设置、测试/编辑/删除 | 完整渠道管理 | `models/catalog`、`session/selectModel`、`llm/discoverModels`、`llm/listConfigurableProviders`、`settings/describe|mutate`、`credentials/set|unset` |
| S-24 | 账号页 | 登录 / Key / 余额 / 订阅 | 同左 | `account/startSignIn|cancelSignIn|signOut`、`appAuth/*` |
| S-25 | 诊断 | 导出诊断包、让 AI 看诊断、自动分析 | 导出 + AI 看 | 新对话 `session/prompt` |
| S-26 | 更新 | 检查/下载/安装/跳过/路线 | Android 应用内更新 | 自建更新源 |
| S-09 | 引擎参数 | 子代理/Agent 循环/命令执行/插件清单/插件设置 | schema 驱动设置页 | `settings/describe|mutate`、`pluginInventory/list` |

### 7.6 插件、全部功能、其他页（G、F、X）

| ID | 功能 | dsh-go 做法 | 我们需实现 | 依赖的协议调用 |
|---|---|---|---|---|
| G-01/02 | 插件页 | 已安装/市场两页签；两组；开关/设置/更新/卸载/本地导入 | 已安装页完整；市场按范围 | `pluginManager/listBundles|listPlugins|setBundleEnabled|setPluginEnabled|removeBundle`、`$events` `plugin-manager/*` |
| G-03/04 | 市场 | 搜索/排序/分类/标签；详情；安装/更新；风险确认 | 市场列表 + 详情 + 安装 | `pluginManager/inspect|installBundle|cancelInstall|waitForInstall`；Worker `/api/market/v1/*` |
| G-05 | 重启提示 | 本机重启引擎 / 稍后；远程提示 | 重启提示 | 原生重启 |
| G-06 | 连接器与 MCP | 账号、服务器状态、测试/重启、自定义服务器 | MCP 状态 + 自定义服务器表单 | `connectors/*`、`connectorAccounts/*`、`mcpManager/probe|restart|watch` |
| G-07 | 插件原生设置 | schema 表单、保存/生效、网页版编辑 | 同左 | `GET/PUT /dsh-go/v1/plugin-config`（桥） |
| G-09 | Cordis | 清单/停止/undefine | 可选 | `dynamicCordisRunner/*` |
| F-01…07 | 全部功能 | 六组目录 | 目录页；`/features` | 无 |
| X-04 | 定时任务 | 列表/新建/编辑/运行/历史/单独授权 | 完整 | `schedule/catalog|history|update|edit|delete|run` |
| X-05 | 子代理/团队 | 团队三栏；开关团队模式；子代理设置 | 团队页 + 开关 | `agentTeams/setEnabled`、`session/control`、`settings/mutate` |
| X-06 | 技能页 | 技能目录 | 技能列表 | `skills/list`、`$events` `skills/change` |
| X-07 | 分享面板 | 范围/包含/四方式；链接 TTL；图片三模板；文件三格式；脱敏 | **完整复刻四方式** | 无（托管链接走 Worker） |
| X-08 | 我的分享链接 | 列表/删除/撤销 | 若做托管链接 | Worker |
| X-09 | **对话回放** | 播放/暂停/拖动/1×·2×·4×/全文/接着聊 | **完整复刻** | 无；`接着聊` = `session/create` + `session/prompt` |
| X-10 | DS Bot | Bot 列表/群聊/引用/工作目录/复制 | 可选 | `/api/bot/*`（HTTP 流） |
| X-12 | 网页模式 | 原生 ↔ 网页切换带会话；App 菜单三项；手机布局 | 网页模式页 + App 菜单 | WebView 带已登录 cookie |
| X-14 | 思考过程翻译 | 展开后翻译/原文切换 | 可选 | `cotTranslation/limits|translate` |
| X-15 | 安全模式 | 恢复正常模式 | 若做本机引擎 | 原生 |
| F-02 | 导出对话日志 | ZIP | 导出按钮 | `GET /api/session.export?sessionId&includeDescendants=true` |

### 7.7 手机操控、通知、非工作模式（T、N、M）

| ID | 功能 | dsh-go 做法 | 我们需实现 | 依赖的协议调用 |
|---|---|---|---|---|
| T-01…13 | 手机操控 | **AI 操控本机手机**：开关、无障碍准备、确认方式三档、应用名单、始终允许、解除限制（长按 1.5s）、悬浮条三形态、灵动岛、手机技能、Android Shell、不打扰模式 | 明确范围：若"手机操控"在我们产品里指"用手机遥控电脑工具"，则 dsh-Go 的对应物是普通对话 + 审批（C-36/38）+ 终端（P-09），**不是** T 组；T 组按 Phase 4 | 原生 `dsh/phone`（+ events/preview/operator/trace）；桥 `/dsh-go/v1/phone/<action>`；每步仍走 `approval/request` |
| N-01/02 | 系统通知 | 四类 + 实时活动 + 通知栏动作 | 四类 + 允许/拒绝/回答动作 + 深链 | `$events/result` |
| N-03 | App 内提醒 | 震动节奏 + 提示音四态 | 同左 + 设置开关 | 无 |
| N-04 | 后台保活 | 前台服务 + 音频/定位保护 | 远程连接前台服务 | 原生 |
| N-07 | 外部进入 | `dshgo://`、`.dshgo`、配对链接 | 自定义 scheme + 文件类型 | 无 |
| M-01 | 伙伴小屋 | Live2D + 记忆 + 门廊 | 超出统一平台定位则不做；做则按文档 | 桥 `/companion/*` + Worker |
| M-02 | 酒馆 | SillyTavern 兼容 | 同上 | 直连模型 API |
| M-03 | 状态宠物 | 三只宠物、气泡、悬浮、半轮盘 | 可选 | 无 |
| M-04/05 | 鲸屿 / 工坊 | 3D 盒庭、工坊 | 不做 | — |

### 7.8 导航、视觉、品牌（§2、§5、§6）

| 项 | dsh-go 做法 | 我们需实现 |
|---|---|---|
| 导航 | 单 MaterialApp；`HomeShell` 三块可滑面（左抽屉/中聊天/右面板）；次级页 `AppPage`（无 AppBar、悬浮返回钮、大标题过渡）；模式页返回落工作首页；返回键先关右面板→退出多选→关抽屉 | 同结构；断点 600/840；侧栏 320、rail 68、panel 320–420 |
| 背景 | 竖向渐变 + 右上主色光晕（0.92W,0；0.62·L）+ 左下次光晕（0,H；0.55·L）+ 可选纹理 + `BackdropVeil`（实心 + 14 羽化 + σ8 渐进模糊） | 海浪主题按 06 文档实现，但**光晕位置、雾罩机制、共用同一张背景**三条要对齐 |
| 玻璃 | 四层；chrome/sheet 真模糊（σ18/24），card/pill 只半透明；发丝线 0.5；顶边高光；外投影 | 按 02/06 文档的玻璃参数 |
| 主题 | 六套 OKLCH 配色 + 自定义 + 跟随壁纸；中性色随配色换色相 | 六套名称与主色照搬（可向蓝绿偏移），提供自定义色相条 |
| 字体/图标 | 系统 sans + JetBrainsMono；Phosphor 自建子集 | 06 文档已定（HarmonyOS Sans + JetBrainsMono；图标库需定） |
| 圆角/间距 | 6/10/14/20/28 + 胶囊，连续曲率；4 的倍数间距；阅读列 720 | 照搬数值 |
| 动效 | 90/160/240/280/340/380/260/120/480ms；`glide`、`emphasized*` 曲线；弹簧；减少动画→0 | 照搬 token；性能档门控 |
| 品牌 | 鱼尾与气泡 + 三只吉祥物 + 四色图标 + 鲸鱼启动动画 | **不可照搬素材**；自建等价结构 |

---

## 附录 A · 未找到项与搜索记录

| 项 | 结论 | 搜索过的关键词 / 范围 |
|---|---|---|
| `dshgo` 局域网代理/启动器 | **不存在** | `3081`、`局域网地址`、`上游`、`upstream 127`、`dshgo`（整词，全仓 442 个含 `dsh-go` 的路径逐一看过目录名）、`0.0.0.0`、`--host`、`DSH_HOST`、`DSH_WEB_HOST`、`--listen`、`.go`/`go.mod`/`.go.sum`（0 个）、`.exe/.so/.dll/.bin`（0 个）、`proxy`、`listen(`（`runtime/`） |
| 「只填 `http://host:3081`」连接入口 | **不存在** | `DshClient.connect(`、`DshConnection(`、`hostHeader:` 全部调用点（11 处）；`ui/remote/*` 表单字段；l10n `remote*` 542 条 |
| DSH cookie 持久化 | App **不做**（`DshCookie.toJson/fromJson` 无调用方） | `DshCookie`、`cookie:`、`.cookie`（`app/lib`、`packages/dsh_remote/lib`） |
| "用手机遥控电脑工具/屏幕"的独立功能 | **不存在**（远程主机的工具调用走普通对话 + 审批） | `remote control`、`手机操控`、`phone`、`04-phone-control.md` 全文 |
| UI 文案里 `hubNotify*` 前缀 | 无此键；通知设置文案在 `pluginsNotify*` 与 `catalogNotifications` | `app_zh.arb` 键名前缀统计 |
| `app/lib/ui/file_sharing` 目录 | 不存在（相关代码在 `ui/engine/` 与原生） | 路径核对 |
| 分享图片可选模板数 | 界面提供 `纸张`/`玻璃`/`卡片` 三选，另有按主题明暗自动取的浅色/深色默认版；枚举共 5 个 | `ui/share/share_card.dart` `enum ShareTemplate` L26-39、`share_image_page.dart` L47-49 |
| 分享托管链接的服务端实现 | 在 `services/share-worker`（Cloudflare Worker），本次只读了路由名，未读实现 | `services/share-worker/src/` |

## 附录 B · 本次未读到的内容

- 二进制素材（PNG/WebP/GIF/ONNX/TTF）只看了文件名与尺寸，未解码。
- `runtime/patches/*.diff`（引擎补丁，5 MB+）只读了文件名与 `docs/architecture.md` 的描述；补丁内容对"上游 DSH 与 dsh-Go 修补后的差异"有影响（如计划模式、会话删除、输入回执），需要时单独读。
- `packages/dsh_client/lib/src/dsh_go_api.dart`（3317 行）、`companion_*` 系列只读了签名与路由常量，未逐行读实现。
- `app/test/` 下的测试未作为行为依据（只在指南与源码冲突时参考）。
