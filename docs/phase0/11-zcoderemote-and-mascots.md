# Phase 0 · 交付物 11 — zcoderemote 设计调研 + 三平台形象参考与矢量重绘规格

> 调研日期：2026-12-20。
> 方法：GitHub Search API（`gh` CLI 不可用）+ `git clone --depth 1` + 通读源码；形象部分：WebSearch + 「蓝色大肥鱼」档案馆（`xn--pssy23gqgbz2d718b.com`）现场抓取 + 本机 `D:\VCP\ZCode` 桌面版 `app.asar` 只读解析 + 用 sharp 对参考图逐区取色。
> 临时产物（脚本 / 克隆 / 下载图）全部在 `D:\VCP\_tmp_zcr\`，**未放进 ShorekeeperApp**。本文所有 URL 均以 `curl -sI` 实测，结果见 §2.4。

---

## §1 zcoderemote 调研

### 1.1 候选仓库（名字含 zcoderemote / ZCodeRemote / zcode_remote）

数据来自 GitHub Search API（2026-12-20）。`q=zcoderemote` 命中 5 个，全部列出：

| 仓库 | 语言 | Star | 创建 / 最后推送 | 许可 | 应用名 | 一句话定位 | 判定 |
|---|---|---|---|---|---|---|---|
| `KeLe-open-code/ZCoderemote` | Kotlin | 1 | 2026-09-19 / 2026-10-27 | MIT | AI Remote v1.1.1 | WebView 壳 + 远程链接管理，ZCode / Kimi Code 双入口 | **仓库名与 zcoderemote 完全一致 → 主选定** |
| `ALI2580/zcode_remote` | Dart | 1 | 2026-09-08 / 2026-09-14 | 无 | ZcodeRemote v0.1.0+12 | 纯 Flutter + 纯 Dart 协议栈，clean-room 复刻官方 Web 远控 | **应用名即 ZcodeRemote、设计最完整 → 并列选定** |
| `Var144/ZCodeRemote` | Kotlin | 0 | 2026-10-19 / 2026-10-19 | 无 | ZCode Remote v1.2 | WebView 壳 + v4 OAuth 登录弹窗适配 | 名字一致，速览（§1.5） |
| `kaipol/ZCodeRemoteAPK` | Java | 0 | 2026-12-15 / 2026-12-15 | 无 | ZCode Remote | WebView 壳 + Keystore 加密记住链接 + 两阶段连接页 | 名字近似，速览（§1.5） |
| `Rodgervvv/harmony-ZcodeRemote` | ArkTS | 1（1 fork） | 2026-10-02 / 2026-11-11 | MIT | ZcodeRemote | 鸿蒙「壳优先」：官方网页承载业务 + 登录门 WebView 捕获 JWT | 名字一致，速览（§1.5） |

生态内 star 最高但**不叫 zcoderemote**的仓库（仅存目，未深读）：`HumanAILoop/zemote`（Dart，103★，zcode_remote 的协议栈来源）、`my-dlq/zcode-mobile-app`（Kotlin，64★，ZMobile）、`Damianjiang/ZCode-Android`（Kotlin，12★，交付物 3 已读）、`vimalinx/zcodepocket`（RN，11★）、`woshihoujinxin/zcode-mobile-android`（Java，10★）。`q=zcode+remote` 共 101 个结果，绝大多数是 WebView 壳。

### 1.2 选定结论

- **主选定：`KeLe-open-code/ZCoderemote`** —— 仓库名与「zcoderemote」逐字一致，且把「远程链接管理」做成了产品主体（双入口、深链、分享接收、撤销删除）。
- **并列选定：`ALI2580/zcode_remote`** —— 应用名就是 ZcodeRemote，且是唯一不做 WebView、自己实现配对 / 认证 / 断线恢复的原生客户端，登录点设计信息量最大。

两者都**没有吉祥物 / 立绘**。唯一出现的「形象」是 ZCode 的官方 Z 徽标。

### 1.3 主选定：`KeLe-open-code/ZCoderemote`

**定位与技术栈**（commit `4cfdbb1`，2026-10-27，「AI Remote v1.1.1: 修复 Kimi 远程授权与真实链接接入」）

- Android WebView 壳，52 个文件，7 个 Kotlin 文件共 817 行（HomeActivity 66 / KimiAuthDialog 78 / LinkListActivity 165 / LinkStore 158 / SavedLinksAdapter 52 / SessionActivity 262 / Ui 36）。
- Kotlin + XML View 体系 + Material 3（`Theme.Material3.Dark.NoActionBar`），**无 Compose、无第三方运行时依赖**（仅 androidx core / appcompat / activity / recyclerview + material 1.12.0）。compileSdk 35，minSdk 24，JDK 17；release 开 R8 + debug 签名直接侧载。

**登录点设计**

| 维度 | 实现 |
|---|---|
| 入口界面 | 没有独立登录页。`HomeActivity`（启动页）→ 入口卡片 → `LinkListActivity`（粘链接）→ `SessionActivity`（WebView）。**登录发生在 WebView 里的官方远控页内** |
| 登录方式 | **配对 URL**。ZCode：`https://zcode.z.ai/remote/v4?sid=…`；粘贴或点输入框尾部图标从剪贴板导入；「保存并连接」。**无扫码、无 OAuth 代码、无 JWT 处理** |
| 合法性校验 | `LinkStore.isZCodeUrl` = host 以 `zcode.z.ai` 结尾；不是则弹「该链接不是 zcode.z.ai 的远程链接，仍要连接吗？」→「仍然连接」。Kimi：`code-rc.kimi.com` 或 `code-rc.kimi.ai` 且路径以 `/devices/` 开头 |
| Kimi 的登录承接 | 官方页用 `window.open` 弹登录窗：`setSupportMultipleWindows(true)` + `onCreateWindow` → `KimiAuthDialog`（全屏 Dialog 内嵌子 WebView，52dp 顶栏「Kimi 账号授权」+ 返回图标）；`CookieManager.setAcceptThirdPartyCookies(true)`；Kimi 类型下所有 http(s) 跳转都留在 App 内；`onCloseWindow` / 返回键 / 点返回图标三种方式关闭。登录态 = 全局 Cookie |
| 凭据存储 | `LinkStore` → `SharedPreferences("zcode_remote").links`，JSON 数组：`{id(uuid), url, name, user, pass, savedAt, type}`。**明文**（URL 内含 sid / hash）。`user` / `pass` 是 HTTP Basic Auth 字段，UI 上整行隐藏（`auth_row` GONE），`onReceivedHttpAuthRequest` 时若已存则自动应答 |
| 判重与命名 | ZCode 按 `host:port`，Kimi 按 `host + 设备路径`；展示名 ZCode 取 URL 的 `name` 参数，Kimi 取设备 ID 前 8 位（`Kimi · xxxxxxxx`），否则 `host:port` |
| 恢复 | 冷启动进首页，卡片右侧显示各类「N 个连接」；点卡片 → 列表 → 点条目直接 `loadUrl`。**深链**（`ACTION_VIEW`：`https://zcode.z.ai/remote*`、`https://code-rc.kimi.com/devices/*`、`https://code-rc.kimi.ai/devices/*`）与**分享**（`ACTION_SEND text/plain`，按空白切分取第一个 `http` 开头的 token）自动预填并直连，`onNewIntent` 同样处理 |
| 其他 | `allowBackup=false`；`usesCleartextTraffic=true`（兼容自建 http 中继） |

**功能清单**

1. 双入口首页：ZCode / Kimi Code 两张卡片，各自显示已保存连接数
2. 粘贴链接；输入框尾部「粘贴」图标从剪贴板提取 URL
3. 保存并连接；新条目置顶；再次保存同 key 覆盖并刷新 `savedAt`
4. 已保存连接列表（名称 / URL 中段省略 / 「已存凭据 · 时间」元信息 / 删除按钮）
5. 删除 + Snackbar「撤销」（`remove` 返回原下标，`insertAt` 原位恢复）
6. 非官方域名二次确认（仍然连接 / 取消）
7. 深链唤起（ZCode、Kimi 两条 `intent-filter`）
8. 分享接收（文本分享到本 App → 按类型自动进入对应入口）
9. Kimi 应用内登录弹窗（多窗口承接 + 第三方 Cookie）
10. 会话页：2dp 线性进度条；主框架加载失败 → 全屏遮罩（电脑图标 /「连接失败」/ 重试）；屏幕常亮（`FLAG_KEEP_SCREEN_ON`）
11. 返回键 = `webView.goBack()`，不能后退才关闭页面
12. 导航拦截：ZCode 同 `host:port` 留在 App 内，其余跳系统浏览器
13. 文件选择器（`GetMultipleContents`，多选）
14. 下载交给系统 `DownloadManager` + Toast「已开始下载」
15. 顶栏菜单：刷新 / 复制地址 / 在浏览器中打开
16. edge-to-edge：API 30+ 用 insets 把系统栏 + 输入法高度转成内边距；API 29 及以下状态栏 / 导航栏着色为背景色

**UI 结构**

- 3 个 Activity + 1 个 Dialog，线性导航，无导航库、无底部导航、无 Fragment。
- `HomeActivity`：Toolbar（标题 = 应用名）→ 21sp 粗标题「远程控制你的电脑」+ 13sp 副标题 → 两张 `MaterialCardView`（16dp 圆角、0 阴影、0 描边、`#33FFFFFF` 涟漪）：46dp 深底方形图标（内边距 6dp）+ 名称 17sp 粗 + 说明 12sp + 右侧「N 个连接」。
- `LinkListActivity`：返回箭头 + 标题（ZCode / Kimi Code）→ 21sp 标题 + 13sp 副标题 → `TextInputLayout.OutlinedBox`（12dp 圆角，尾部粘贴图标）→ 54dp 高 / 14dp 圆角白色主按钮「保存并连接」→「已保存的连接」小节标题 → `RecyclerView`（14dp 圆角卡片：20dp 链接图标 + 名称 15sp 粗 + URL 11sp + 元信息 11sp + 38dp 删除图标）→ 空态（44dp 电脑图标 + 标题 + 两行说明，左右 32dp 内边距）。
- `SessionActivity`：52dp Toolbar（返回图标 contentDescription =「断开连接」）→ 2dp `ProgressBar` → `FrameLayout`（WebView + 失败遮罩叠放）。
- **吉祥物 / 立绘：无。** 仅两枚字形图 `zcode_glyph.png`（黑底白 Z，即 ZCode 桌面图标）、`kimi_glyph.png`，以及 8 个线性小图标（back / computer / copy / delete / link / open / paste / refresh）。

**配色与视觉风格**（仅暗色，无浅色主题，无彩色 accent）

| token | hex | 来源注释（源码内注释原文） |
|---|---|---|
| `zr_bg` | `#161616` | 与 zcode.z.ai/remote 页面 theme-color 一致 |
| `zr_bg_deep` | `#0A0B0C` | 取自电脑端 ZCode 图标底色 |
| `zr_surface` | `#1F2225` | 卡片 |
| `zr_outline` | `#3A3F44` | 描边 / 空态图标色 |
| `zr_text` | `#ECEDED` | 正文 |
| `zr_text_dim` | `#9BA0A5` | 次级文字 |
| `zr_text_faint` | `#75797E` | 三级文字 / hint |
| `zr_primary` | `#FFFFFF` | 主按钮底色 |
| `zr_on_primary` | `#161616` | 主按钮文字 |

涟漪 `#33FFFFFF`；状态栏 / 导航栏透明。视觉关键词：**黑白单色、零阴影、零描边、靠 16dp / 14dp / 12dp 圆角和层级灰度分区**。

**值得借鉴的交互**

- 入口卡片 + 实时「N 个连接」计数，一眼知道每个平台配了几台。
- 删除撤销记录**原下标**原位恢复，而不是追加到末尾。
- 深链 / 分享进来时预填并**直接连接**，省一次点击；`onCreate` 与 `onNewIntent` 共用一条路径。
- host 白名单 + 「仍然连接」兜底：既防误粘贴，又不封死私有部署。
- 加载失败遮罩的文案明确指向用户动作（「请检查网络或服务器状态后重试」）。

### 1.4 并列选定：`ALI2580/zcode_remote`

**定位与技术栈**（commit `456dda6`，2026-09-15，版本 0.1.0+12）

- 应用名 ZcodeRemote：「纯 Flutter 界面 + 纯 Dart 协议栈 + Android 系统能力，对齐官方 Web 客户端体验的 clean-room 复刻实现」。583 个文件；README 自述「不是 Zemote 的 fork」，但照搬了 Zemote 的 `lib/protocol/` 与 `references/`，UI 与多设备管理从零重写。
- Flutter 3.x / Dart ^3.5.0；依赖：`flutter_markdown_plus`、`super_sliver_list`、`intl`、`web_socket_channel`、`crypto`、`http`、`archive`、`shared_preferences`、`xterm`（终端）、`record` + `sherpa_onnx`（离线 ASR）、`mobile_scanner`（扫码）。Android 为主，另带 `windows/`、`web/` 目录。CI + Build APK 两条 workflow；120+ 协议测试 + acceptance-review 回归 + `integration_test/` 真机集成。
- **许可证：README 写「尚未附加开源许可证」**（GitHub 亦显示无许可证）→ 只能借鉴设计，不能抄代码。

**登录点设计**

| 维度 | 实现 |
|---|---|
| 入口界面 | `main.dart` → `ZcodeRemoteApp` → `HomePage` → `DeviceDirectory`（「你的设备 / 回到正在进行的工作。」+ 右上 `+`）。点 `+` 或空态按钮「添加第一台设备」→ `_DeviceLinkDialog`（宽 400 的 AlertDialog）。**没有独立登录页** |
| 输入 | 「设备名称」+「远程控制链接」两栏。链接框 `autofocus`、`obscureText: true`（按密码对待）、`keyboardType: TextInputType.url`、hint `https://zcode.z.ai/remote/v4?...`；回车即保存 |
| 扫码 | 链接框尾部 `Icons.qr_code_scanner`（仅 Android / iOS）→ `QrScanPage`（黑底相机页 + 顶部胶囊「对准桌面端展示的二维码」）→ `sanitizeRemoteControlPayload` 清洗（去首尾空白 / BOM / 零宽字符 / 成对引号 / 尖括号 / 尾斜杠）→ `ZemoteConnectionParams.parse` 校验：scheme 必须是 `https` 或 `wss`，`sid`、`hash`、`t` 三个 query 必填，`mid` / `name` / `app_version` / `theme` 可选。失败提示「二维码不是有效的远程控制链接」 |
| 账号登录 | **不做**。逆向结论（`references/official-feature-parity.md` batch「账户菜单」）：官方远控菜单本身没有登录入口，「断开连接」就是官方的 logout 文案。设置中心左下角头像位显示「未登录」或账户名，后者来自 `RemoteProfile.load` → `Channels.oauth.restoreCachedSessionState`（读桌面端缓存的 `displayName` / `avatarUrl`） |
| 认证 | 配对证明：`proof = base64url_nopad(HMAC-SHA256(key = passHash, msg = "$nonce\|$role\|$deviceSid"))`，`role = terminal`。Relay：`wss://<host>/ws[?mid=]` → 发 `auth_init{role, device_sid, meta:{platform, version, name}, client_ts}` → 收 `auth_challenge{nonce}` → 回 `auth_response{device_sid, proof, client_ts}` → `auth_ack` / `pair_status_ack{pair_status}`（`waiting` / `matched`）→ `data` 帧。之后 `bootstrap-request` → 工作区列表 → `workspace-bridge-open` → `workspace-bridge-ready` → rpc-frame / Channel RPC |
| 时序 | 心跳 10s；ack 超时 30s；`waiting` 超时 30s；配对超时 60s；重连退避由 relay 状态机管理；未配对期间的出站消息入队（上限 100），`matched` 后一次性放行 |
| 凭据存储 | `DeviceStore` → `SharedPreferences` 键 `zcode_remote_devices_v1`，JSON 数组：`{id(uuid), label, url, addedAt, lastUsedAt, machineId, origin}`。`url` 落盘前经 `CredentialCipher.encrypt` → `enc:<base64>`（Android Keystore AES/GCM，MethodChannel `zcode_remote/crypto`）；Android 上**加密失败则拒绝保存**（抛「无法加密设备凭据，请重试」）；非 Android 回退明文。本地 id 与配对凭据分离，同一台机器换链接时 id 不变 |
| 恢复 | 启动 `store.load()` → 取 `lastUsed`（按 `lastUsedAt` 倒序）**自动打开上次工作的设备**；通知点击 → 定位到设备 + 任务。状态机 `RelayState{connecting, authenticating, waiting, paired, reconnecting, error, kicked, closed}`；失败文案映射：`session-not-found` / `session-expired` / `invalid-mobile-connection` →「配对或凭据已失效，请重新配对」；`session-conflict` →「设备正在其他位置连接，请重新连接」；`desktop-disconnected` →「远端桌面已断开，正在尝试恢复」；`kicked` →「远端连接已被关闭，请重新连接」。bridge 降级（`rpc-transport-fault` 等）自动重开并每 3s 重试，恢复期内命令门控而不是挂死 |
| 设备菜单 | 行尾 `…` 弹出：重命名 / 更新连接链接 / 断开连接 / 移除（二次确认）。更新链接时校验 `mid` 与 origin 必须与原设备一致（「链接属于另一台设备」/「连接来源不一致」） |

**功能清单**（README「功能总览」+ 源码模块）

- 连接：远程控制链接配对（扫码 / 粘贴）、多设备目录、最近使用排序、连接状态横幅、自动重连
- 任务：项目 / 任务侧栏（搜索、置顶、归档、时间线）、会话历史、阅读状态恢复
- 对话：官方风格工作区外壳（五种屏幕形态）、Markdown 渲染、回合分组折叠、工具调用内联 Diff
- 审查 / 撤销：回合文件变更摘要 → 文件列表 → 红绿 Diff、预检式撤销（rewind）
- Composer：附件（分块上传）、`@` 引用、交互模式（中文本地化）、上下文用量、草稿保留、多任务队列
- 设置中心：模型供应商 / 套餐、技能、MCP、插件、命令、钩子、子智能体、外观、统计来源、引导迁移向导
- 语音：离线 ASR 模型管理（下载 / 解压 / 校验状态机，sherpa-onnx）、语音输入按钮
- 终端：`xterm` 终端面板与渲染器
- 用量：使用统计页、52 周热力图、图表
- Android：预测性返回、ColorOS 16 / Android 16 Live Updates「上岛」、通知点击定位任务、Keystore 凭据加密
- 更新：GitHub Releases 版本检测 + 应用内下载安装

**UI 结构**

- 设备目录（根页）→ `WorkspaceShell`（工作区外壳）→ 右侧工作面板 / 设置中心。
- 工作区外壳：左栏（新建任务 / 搜索 / 项目与任务列表 / 底部「当前设备 ▾」+ 用户信息 + 设置）；顶部任务栏（导航按钮、任务标题 · 项目 · 分支 · 更多、终端 / 右面板入口）；对话区 + composer；右侧工作面板三页签「审查 / 终端 / 辅助会话」。草稿宽度：左栏 208–248，右栏 288–360，对话不足 360–400 时右栏转覆盖式。
- 五种屏幕形态：窄屏 390 单列；折叠态 344；折叠展开 720 双栏；平板竖屏 834；平板横屏 ≥1024 三栏。≥640 逻辑宽度时切换设备走**内联换目标**（不压新路由），草稿与滚动位置保留。
- 设置中心（`SettingsCenterPage` 4311 行）：左侧分组导航「基础设置（常规 / 外观 / 模型设置 / 浏览器控制）· Agent 能力（记忆 / 子智能体 / 插件 / MCP 服务器 / 技能 / 命令 / 钩子）· 数据与统计（索引库 / 使用统计）· 引导 · 客户端（设备 / 语音模型 / 通知与上岛 / 更新与关于）」，内容区 `max-w-5xl` 居中，左下角账户行。设置项卡 = 标题 + 描述行 + 右侧控件（下拉 / 开关 / 「保存」按钮）。
- 引导向导 `OnboardingWizard`：欢迎页左栏「首次启动设置」胶囊 + 56×56 Z 徽章 + 36px「欢迎使用 ZCode」+ 两个 40px 高按钮「开始使用 ZCode」/「数据迁移向导」+ 底部说明；右栏 hero 面板。向导页 = 180 宽左栏步骤导航（6dp 圆点 + 13px 文字，当前步黑点粗体）+ 内容 + 底栏（左提示 / 右「返回」「继续」）。
- 设备行：38×38 圆角 10 的 `monitor` 图标框 + 设备名 + 状态字（已连接 = 绿，其余 = subtlest）+ 行尾 `…`。
- 图标：Lucide 线性图标 + 官方图标表 `official_icons.dart`。
- **吉祥物 / 立绘：无。** 唯一形象是官方 Z 徽章，见 §3.4。

**配色与视觉风格**（「ZInk」墨色体系，镜像官方 Web 客户端 CSS 变量，明暗双主题）

| 语义 | 深色 | 浅色 |
|---|---|---|
| background | `#161616` | `#F8F8F8` |
| header / panel | `#202020` | `#FFFFFF` |
| card / popover / input | `#2B2B2B` | `#FFFFFF` |
| border | 白 10% `#1AFFFFFF` | 黑 10% `#1A0D0D0D` |
| hover | 白 5% `#0DFFFFFF` | 黑 5% `#0D0D0D0D` |
| text | `#DEDEDE` | `#3A3A3A` |
| text subtlest | `#99D4D4D4` | `#99262626` |
| brand（= primary） | `#FFFFFF` | `#000000` |
| success / diff 增 | `#46BF72` | `#1E8A3E` |
| destructive / diff 删 | `#FF5C5C` | `#E03131` |
| warning | `#F59E0B` | `#F59E0B` |
| 选中底色 accent | `#052F4A80` | `#EBF4FF` |
| 推理块 | `#A78BFA` | `#A78BFA` |
| 运行中 | `#38BDF8` | `#38BDF8` |
| Full Access 橙 | `#FF8A30` | `#E07B00` |
| 用量图表 | `#4099FF` | `#0B7FFF` |

圆角：xs 2 / sm 4 / md 6 / lg 8 / xl 12 / 2xl 16；基准字号 14px；间距 4px 栅格。主按钮 = 纯白（深色）/ 纯黑（浅色）。欢迎页 hero 面板：浅色 `#EFF6FF → #DBEAFE → #BFDBFE`，深色 `#060816 → #0B1333 → #12245A → #173474`，叠 `#67E8F9` / `#60A5FA` / `#BAE6FD` 大圆模糊光晕（screen / multiply 混合）。视觉关键词：**黑白为骨、天蓝为点缀，零彩色品牌色**。

**值得借鉴的交互**

- 扫码结果先清洗再校验，容错 BOM / 引号 / 尾斜杠这类真实世界噪声。
- 链接按密码对待（`obscureText`），落盘强制加密，加密失败宁可拒绝保存。
- 按 `lastUsedAt` 自动恢复 + 宽屏内联切换设备，用户几乎不用回首页。
- 连接状态细分到「重连中 / 凭据失效 / 被踢 / 用户断开」，恢复期命令门控而不是超时。
- 官方欢迎页的渐变光晕面板用 `CustomPainter` 复刻（`_HeroPanelPainter`：径向渐变 + 模糊圆 + screen / multiply），**与本项目的零外部素材原则一致，可直接参考其参数**。
- 设置项「单键 update」+ 失败回读，不伪造成功。

### 1.5 其余同名仓库速览

**`Var144/ZCodeRemote` v1.2**（Kotlin WebView 壳 + zxing，36 文件）

- 登录点：`ConfigActivity`（纯代码布局：标题 / 多行 URL 输入 /「扫一扫」/「保存」/ 提示文案「在桌面端 ZCode 左下角点手机图标 → 扫码或复制链接」）。无链接时启动即进配置页。
- **v4 登录适配是它的核心**：远控页检测到未登录时 `window.open(_blank)` 弹出 Z.ai / BigModel OAuth 窗口（`chat.z.ai`、`bigmodel.cn` 域族）。做法：`setSupportMultipleWindows(true)` + `onCreateWindow` → 全屏覆盖层（`#161616`，elevation 16 盖过 FAB）内嵌子 WebView + 右上角 48dp「✕」；第三方 Cookie 开启；登录态由全局 Cookie 共享，主页轮询到会话后自动继续。`shouldLoadInApp`：同站或登录域族（`z.ai`、`bigmodel.cn`）留 App 内，其余交系统浏览器。
- 凭据：`SharedPreferences("zcode_remote_prefs").zcode_remote_url`，明文单条。
- 功能：扫码 / 手填 / WebView 全屏；暗色跟随（API 33+ `isAlgorithmicDarkeningAllowed`，29–32 `forceDark`）；悬浮 FAB（单击菜单 / 双击隐藏 30 秒 / 拖动吸附边缘 / 可彻底关闭到进程结束）；加载失败弹「扫码 / 手动填写 / 重试」。
- 配色：`brand_primary #0066FF`、`brand_dark #003A99`（仅应用壳，页面随官方）。

**`kaipol/ZCodeRemoteAPK`**（Java WebView 壳，23 文件）

- 登录点：两阶段连接页——步骤条「1 扫码确认 → 2 进入工作区」；标题「先连接，再开始工作」；扫码（JourneyApps ZXing，竖屏）或粘贴链接「识别链接」→「已识别会话」卡 →「继续连接」→ 无工具栏全屏工作区。开关「安全记住此链接」。
- 凭据：`SecureLinkStore` = Android Keystore 内 AES-256/GCM/NoPadding，随机 IV，存储格式 `ivLen(1B) + iv + ciphertext` 的 Base64；解密后明文字节数组用完即清零。
- 接受 `zcode.z.ai`、`zcode.chatglm.site` 下的 `/remote/v3`、`/remote/v4` HTTPS 深链。
- 功能：下拉刷新（顶部 96dp 内下拉 72dp，圆形指示器）；下载桥（保存到 `Download/ZCode Remote`，按文件签名补扩展名）；相机 / 麦克风 / 定位一律拒绝。
- 配色：壳背景与系统栏 `RGB(12,18,34)` = `#0C1222`；步骤徽标激活 `#4F46E5` / 未激活 `#273248`；文字 `#E0E7FF` / `#A6B3CA` / `#94A3B8`；连接线 `#37415A`。启动图标 = ZCode 网页 favicon 的矢量 Z。

**`Rodgervvv/harmony-ZcodeRemote`**（HarmonyOS NEXT，ArkTS，MIT，130 文件）

- 架构：**壳优先**——官方网页承载任务 / 会话 / 审批，原生层只做扫码、多设备绑定、登录态持久化、通知、防截屏、返回手势。旧的原生协议栈（`RelayClient` / `ZcodeService` / `SessionPage`）留作研究资料。
- 登录点一（绑定）：`Index` 启动分流 → 无绑定进 `BindPage`（扫码 / 粘贴 / 截图识别）→ 有绑定进 `WebStage`。`QrParser`：V1（桌面 ≤3.14）链接含 `hash` + `t`；**V2（桌面 3.16+）只有 `sid` + `mid` + `name` + `app_version`，配对改为 sid + 桌面端确认**。只接受 `https://zcode.z.ai/remote/v4`，其余一律拒绝。
- 登录点二（账号）：`LoginWebViewPage` 加载官方登录门 `https://zcode.z.ai/web-remote`（选 Z.ai / BigModel → OAuth → 回调后网页把 JWT 写进 `localStorage['zcodejwttoken']`）；`javaScriptOnDocumentStart` 注入脚本每 1.2s 轮询，捕获后经 `window.zrAuth.report(jwt, provider)` 桥回传原生 → `AuthMirror`（`filesDir/auth_mirror.json` 存 `{t, p}`，下次 documentStart 写回网页）+ `BindingStore`（AssetStoreKit 加密）。`onLoadIntercept` 只放行 `zcode.z.ai` / `chat.z.ai` / `z.ai` / `bigmodel.cn` / `dev.bigmodel.cn` / `zcode.chatglm.site`。
- 终端 token：`POST /api/v1/remote/token {role:"terminal"}`，Bearer = JWT，`expires_in` 60s 不缓存、每次连接现取；401 / 403 → `ERR_AUTH` 引导重新登录。——**与交付物 9 的 OAuth ground truth 完全吻合，可作交叉印证。**
- 配色（`color.json`）：浅色 accent `#3B6FE0`、页面 `#F5F6FA`、卡片 `#FFFFFF`、正文 `#1A1C24`；深色 accent `#5B8DEF`、页面 `#14151C`、卡片 `#1E2130`、正文 `#E8EAF2`。状态色 ok `#2E9E63` / warn `#C98A2E` / bad `#D14A5E`。

### 1.6 登录点设计模式归纳与对本项目的启示

| 模式 | 代表 | 登录点在哪 | 优点 | 代价 |
|---|---|---|---|---|
| A 纯链接 WebView | ZCoderemote、ZCodeRemoteAPK | 粘贴 / 扫码 → WebView；登录由官方页自己完成 | 实现成本最低，功能随官方走 | 明文存链接居多；登录态只在 Cookie 里，原生层拿不到 |
| B 链接 / 扫码 → 原生配对 | zcode_remote、zemote 系 | 「添加设备」弹窗；HMAC 配对证明 | 不依赖网页，断线恢复可控 | 协议随桌面端版本变（V1 含 hash/t，V2 无） |
| C OAuth 弹窗承接 | Var144/ZCodeRemote | 官方页 `window.open` → 子 WebView | 最小改动让 v4 登录可用 | 需要域族白名单 + 第三方 Cookie |
| D 登录门捕获 JWT | harmony-ZcodeRemote | 独立 `LoginWebViewPage` 加载 `/web-remote` | 原生层拿到 JWT，可调 `/api/v1/remote/token` | 依赖注入脚本与 `localStorage` 键名，脆弱 |

对本项目（交付物 9 已定「App 内 WebView 走 authorize URL + 兜底粘贴 JWT」）：

1. zcode_remote 的「扫码 → 清洗 → 校验 → 加密落盘 → 按 lastUsedAt 自动恢复」整条链可直接作为 ZCode 适配器的交互基线。
2. harmony-ZcodeRemote 的 V2 链接形态（无 `hash` / `t`）说明**不能把 `hash` + `t` 当必填**，否则 3.16+ 桌面端生成的二维码会被判无效。
3. 所有仓库都把「登录」和「配对」拆成两件事：配对凭据 = 链接里的 sid，账号登录 = OAuth。UI 上应分成两个入口、两套失效文案。
4. 四个仓库里三个的凭据落盘是明文；只有 zcode_remote 与 ZCodeRemoteAPK 用了 Keystore，且前者「加密失败则拒绝保存」——建议采纳。

---

## §2 三平台形象参考

### 2.0 总结论

用户给的三个称呼**全部出自同一个社区形象体系**——「蓝色大肥鱼 · AI 娘二创开放档案」（画师以 ZipZipPipe 为主，B 站「胖次狐」）。三个平台**官方都没有吉祥物**。

| 平台 | 用户称呼 | 对应的网络形象 | 官方标志 |
|---|---|---|---|
| DSH（DeepSeek Harness） | 蓝色大肥鱼 | **DeepSeek 娘**（别名里就有「蓝色大肥鱼、大肥鱼、鲸鱼娘、哦鲸鲸」），另有专门的「DeepSeek Harness」换装版 | DeepSeek 蓝鲸，`#4D6BFE` |
| ZCode（智谱） | 黑猫狐狸娘 | **没有完全同名的形象。** 产品对应 = Zcode 娘「蒙眼狐娘」（白狐）；「黑 + 狐狸」对应 = GLM 娘（智谱娘，黑发阔耳狐）。两者同画师、同设计语言 | 黑底白「Z」 |
| Google Antigravity | 哈基米 | **Gemini 娘**（别名里就有「哈基米、极其猫、极其猫猫」）。Antigravity 是 Google 的 Gemini 智能体 IDE，社区另有猫宠插件 | Google 四色拱形「A」 |

### 2.1 DSH =「蓝色大肥鱼」

**结论**：「蓝色大肥鱼」不是泛指 DeepSeek 的鲸鱼 logo，而是 **DeepSeek 娘的正式别名**。DSH 社区直接沿用了这个称呼（`Loping151/dsh-nekowhale-stickers`「大肥鱼表情包知识库」就写着「面向 DeepSeek Harness」），并且画师专门画过「DeepSeek Harness」换装版。

**依据链接**

- 角色页：`https://xn--pssy23gqgbz2d718b.com/characters/deepseek`（原文：「DeepSeek娘（又称蓝色大肥鱼、大肥鱼、鲸鱼娘、哦鲸鲸）是深度求索（DeepSeek）大模型的社区拟人化二创形象。社区主流设定多为蓝色渐变长发、鲸类头鳍与呆毛、大鲸尾搭配深蓝白女仆装」；站内 1,567 件作品）
- 基础立绘《DeepSeek 娘鲸鱼女仆装：蓝裙与鲸尾》：`https://xn--pssy23gqgbz2d718b.com/works/deepseek202610170005.html`
- Harness 暂定版：`https://www.bilibili.com/opus/1235342292138590229`
- Harness 定稿版：`https://www.bilibili.com/opus/1236362986801594377`
- DSH 社区：`https://github.com/Loping151/dsh-nekowhale-stickers`、`https://github.com/loonai321/dsh-humanized-deepseek-maid`（鲸鱼娘女仆人格插件）、`https://github.com/JAdpp/dsh-whale-galgame`
- 官方标志：`https://upload.wikimedia.org/wikipedia/commons/9/95/DeepSeek-icon.svg`（鲸，`fill="#4D6BFE"`）、`https://upload.wikimedia.org/wikipedia/commons/e/ec/DeepSeek_logo.svg`（字标）

**外观特征**

基础版（蓝色大肥鱼本体，ZipZipPipe，1152×2048）：

- 发：蓝色长卷发，发量极大，垂到腰下；上深下浅的蓝色渐变；头顶一根呆毛
- 头饰：白色荷叶边女仆头饰 + 蓝色小蝴蝶结
- 耳：两侧是**鲸鱼鳍形状的深蓝耳饰**（fluke 形，不是人耳也不是猫耳）
- 瞳：大而圆的亮蓝色，张嘴笑露一颗小虎牙
- 服装：深蓝 + 白拼接女仆裙——白色褶皱胸板、双排金扣、藏青领结镶蓝宝石；白色大围裙，**围裙正中绣一只喷水的小鲸鱼**（即 DeepSeek 鲸标）；裙中片宝蓝 + 金线滚边；下摆多层白色荷叶边；白裤袜 + 藏青玛丽珍鞋（金蝴蝶结）
- 尾：身后右侧一条**深蓝色大鲸尾**（水平状 fluke，比人高的一半还长）

Harness 换装版（DSH 专属，定稿 941×1672）：

- 同一角色换成**黑白灰哥特女仆长裙**：黑色高领荷叶边衬衫 + 白色褶皱胸板；左臂黑泡泡袖、右臂白长袖；黑色皮质束带 + 银色方扣（胸带、腰带、斜挎带）；白色前裙片带蕾丝边，下端收成尖，挂一枚**白菱形徽章，内印黑色 DeepSeek 鲸**
- 发：黑色长发，**发梢渐变成银白**
- 瞳：**异色瞳，角色左红右蓝**
- 尾：炭灰色鲸尾，尾腹渐变到白
- 鞋：黑色玛丽珍 + 白色荷叶边短袜
- 暂定版更硬朗：左眼缠白色绷带、右眼蓝；外裙黑底带白色云纹镂空

**色板**（对参考 JPG 逐区像素统计，含阴影混合，非设计稿数值）

| 部位 | 基础版 | Harness 版 |
|---|---|---|
| 发 | 中段 `#7898C2`，暗部 `#303B6B`–`#495C8F`，亮部 `#90B4D5`，发梢 `#B4CCE3` | 根 `#15161D`，梢 `#D4D2DD`→`#F0EFF4` |
| 主裙 | 藏青 `#29294B`（暗 `#101022`，亮 `#35355D`） | 黑 `#181A24`，白 `#F7F6F7`，灰 `#B8B6C6` |
| 白布 / 围裙 | `#F8F5F8` | `#F7F6F7` |
| 鲸尾 | `#2C2C50` 同系 | `#5B5D69`，尾腹 `#D5D3DE` |
| 瞳 | `#88AED3`（暗 `#567AB3`，亮 `#B0D2E4`） | 蓝 `#64A5DA`（暗 `#1E58A2`）；红未测到，目测约 `#C4303C` |
| 肤 | `#F8E4DD` | `#FAE9DE` |
| 品牌蓝 | `#4D6BFE`（官方 SVG） | 同左 |

**版权**：鲸鱼娘形象基于「上善无形」的原创角色二创，**CC BY-NC-SA 4.0**（须署名两位作者、非商业、衍生同协议）。原图不可打包进 App，只能作为重绘参考。

### 2.2 ZCode =「黑猫狐狸娘」

**结论**：

1. **ZCode 官方没有吉祥物。** 本机桌面版（`D:\VCP\ZCode`，v2025-12 构建）`app.asar` 清单共 31,963 个文件，`out/renderer/assets` 下只有 29 张图片（28 PNG + 1 SVG：应用图标、第三方登录与模型供应商小图标、文件类型图标、一张柱状图插画、一张分享卡 SVG），其余一千多张全是 Material 图标；**没有任何角色 / 立绘 / 看板娘素材**，全部「形象」只有官方 Z 徽标。官网 `zcode.z.ai` 的 favicon 同样是纯黑底 + 纯白 Z（实测 `#000000` / `#FEFEFE`）。智谱的 Z.ai 标志是一个蓝色渐变的圆角色块，也不是角色。
2. **「黑猫狐狸娘」没有完全同名的形象**，但它是两个社区形象的混合记忆：
   - **Zcode 娘**（别名「蒙眼狐娘」）—— 产品名对得上，但是**白狐**。站方原文：「Zcode 娘是白狐娘，留着及腰的白色长发，头顶一对大狐耳，身后拖着蓬松的白尾；蓝白色的眼罩盖住双眼，绣着闭眼与 Z 字样，两侧系着铃铛丝带。她穿白衬衫配黑色蝴蝶结，罩着浅蓝围裙，口袋里插着铅笔与尺子，腰间挂着扳手、圆规等工具，怀里抱着一卷巨大的蓝图，裙摆是像素十字绣纹样的白色长裙」。
   - **GLM 娘**（别名「智谱娘、智谱清言娘」）—— 「黑 + 狐狸」对得上：黑色长发、**一对宽大的阔耳狐耳**、白尖狐尾，黑白洋装，领口蓝缎带，双手抱一本印 Z 标的黑色书册，垂一条写「Z.AI」的黑色织带。黑色狐耳在小图里很像黑猫耳。
3. 两者是同一画师、同一套设计语言（狐耳 + 绣 Z 的眼罩 + 铃铛丝带 + 蓝色点缀），可以当成**同一个狐娘的黑白两套皮肤**。

**依据链接**

- Zcode 娘角色页：`https://xn--pssy23gqgbz2d718b.com/characters/zcode`；立绘：`https://xn--pssy23gqgbz2d718b.com/works/zcode202610170001.html`
- GLM 娘角色页：`https://xn--pssy23gqgbz2d718b.com/characters/glm`；立绘：`https://xn--pssy23gqgbz2d718b.com/works/glm202610170001.html`
- 画师主页：`https://space.bilibili.com/4168597`
- 官方标志：`https://zcode.z.ai/favicon-192x192.png`、`https://zcode.z.ai/apple-icon.png`；Z.ai 的 Z 矢量：`https://unpkg.com/@lobehub/icons-static-svg@1.107.0/icons/zai.svg`
- 归档索引：`https://github.com/saya-ch/model-muses`

**外观特征**

Zcode 娘（白狐，1152×2048）：

- 发：银白长直发垂到脚踝，末端泛淡蓝；两侧低双马尾用蓝丝带 + 银铃铛系住
- 耳：一对高而尖的大白狐耳，内耳淡蓝
- 眼：被 lace 眼罩盖住，看不到。眼罩 = 淡蓝底 + 白色荷叶边 + 正中蓝色「Z」+ 左右两个绣的闭眼
- 尾：一条大白狐尾，尖端淡蓝
- 服装：白衬衫（泡泡袖、荷叶边袖口）+ 黑色蝴蝶结（镶蓝宝石 + 银链吊坠）；浅蓝围裙带口袋（铅笔 + 尺子）；腰间挂扳手、圆规、怀表；白色百褶长裙，裙摆下缘是淡蓝「像素十字绣」纹样；多层白色荷叶边衬裙
- 道具：怀里抱一卷比人还高的 A0 蓝图卷（淡蓝底 + 白色网格与刻度）
- 鞋：白玛丽珍（蓝宝石扣）+ 白荷叶边袜；左侧刘海一枚银色结形发夹

GLM 娘（黑狐，1152×2048）：

- 发：黑色长直发垂到膝，内层夹蓝色发缕
- 耳：一对**横向张开的宽大狐耳**（阔耳狐），内耳白色毛簇
- 眼：灰蓝色，柔和微笑。同款眼罩推在额头上当发饰（黑底白荷叶边 + 闭眼绣 + 右侧小 Z 徽 + 铃铛流苏）
- 尾：一条巨大的黑狐尾，白色尾尖
- 服装：白色泡泡袖衬衫 + 黑缎带 + Z 徽领结；黑白哥特洋装——白色前裙片绣黑色像素十字与菱纹、黑色侧片、黑腰带配 Z 扣、垂一条印「Z.AI」的黑色织带 + 蓝晶流苏；灰色荷叶边衬裙；白色系带靴黑鞋头
- 道具：双手抱一本黑色书册，封面印白「Z」和「GLM Model」

**色板**（像素统计）

| 部位 | Zcode 娘（白狐） | GLM 娘（黑狐） |
|---|---|---|
| 发 | `#F7F3F6`（暗 `#E4DEE7`） | `#131219`（暗 `#030206`，亮 `#201E26`），蓝发缕 `#10469B` |
| 耳内 | 淡蓝（同点缀色系） | 白 `#F4F2F6` |
| 蓝色点缀（围裙 / 眼罩 / 丝带） | `#B5BEDA`（暗 `#7385AE`，亮 `#DEE0F2`） | `#294E89`（亮 `#6B9BDF`） |
| 蓝图卷 | `#BDC5E0`（暗 `#8293BA`，亮 `#E0E2F4`） | — |
| 黑（蝴蝶结 / 书） | `#221F27`（暗 `#08060B`） | `#131219` |
| 白布 | `#F7F3F6` | `#FBF8FA` |
| 灰（衬裙） | — | `#7E7C91`（亮 `#AAA6B9`） |
| 铃铛 / 银 | `#9C9AAE`（亮 `#BAB6C4`） | 同左 |
| 瞳 | 被眼罩遮住 | `#516081` |
| 肤 | `#F9EDE9` | `#FCF0EC` |

**版权**：站方标注「授权 暂未标注 · 非商业同人展示 · 原作者未公开授权条款」。model-muses 记录作者口头声明「我的图都是开源的……想拿去再创作什么的我也无所谓了」，按「可二创，非商业，署名保留」处理。原图不可打包。

### 2.3 Google Antigravity =「哈基米」

**结论**：

1. **Antigravity 官方没有吉祥物。** 官方标志是一个**圆顶拱形「A」**（像一座门拱 / 纪念碑，两条腿向下外扩，中间挖一个拱门），彩色版用 Google 四色高斯模糊光斑填充；据搜索摘要常配星空背景（官网不可达，未一手核实）。
2. 「哈基米」是网络语里对猫的昵称，在这个形象体系里是 **Gemini 娘的正式别名**。站方原文：「Gemini娘是 Google DeepMind 多模态模型 Gemini 的同人拟人角色，又被称为双子星娘、双子娘、哈基米、极其猫、极其猫猫和基米氖。在二创里，她常留着蓝紫色长发，有猫耳、异色瞳和星形发饰」。Antigravity 由 Gemini 驱动，社区顺理成章用她代表。
3. Antigravity 自己的社区另有一套「猫宠」：B 站「给反重力塞只哈基米」猫娘桌宠插件、r/google_antigravity 的 AgyPet、`Arnav8452/atom` 像素宠（坐在提示栏上、实时响应智能体状态）。这些都是**桌宠插件**，不是产品形象。

**依据链接**

- Gemini 娘角色页：`https://xn--pssy23gqgbz2d718b.com/characters/gemini`；立绘《Gemini 娘立绘：紫蓝渐变发与四角星猫耳》：`https://xn--pssy23gqgbz2d718b.com/works/gemini202610170002.html`
- 官方标志矢量（lobe-icons 描摹，含单色与彩色版）：`https://unpkg.com/@lobehub/icons-static-svg@1.107.0/icons/antigravity.svg`、`https://unpkg.com/@lobehub/icons-static-svg@1.107.0/icons/antigravity-color.svg`；源码：`https://github.com/lobehub/lobe-icons/blob/master/packages/static-svg/icons/antigravity-color.svg`
- 社区猫宠：`https://github.com/Arnav8452/atom`（MIT，像素宠）、`https://www.bilibili.com/video/BV1HDWt6LEM7`（猫娘桌宠插件）

**外观特征**（Gemini 娘，ZipZipPipe，3072×5504）

- 发：紫蓝渐变的长卷发，发量极大垂到臀下；上半偏蓝、下半偏紫，发梢近洋红。站方原话：「紫色和蓝色各占一半的头发」
- 耳：猫耳，外毛紫蓝、**内耳粉色**，耳根白色毛簇
- 瞳：**异色瞳——角色左眼金色、右眼红色**（观察者视角：画面左红右金）。站方原话：「左眼金色、右眼红色，那是双子和星芒的两种颜色」
- 发饰：右侧太阳穴一枚大型**四角星**（虹彩渐变），四周漂浮彩色星芒
- 服装：深靛蓝露肩短上衣 + 星形挂饰；**白色分离袖**（一臂）与靛蓝宽袖（另一臂，白领衬 + 金滚边）；胸前一颗蓝紫四角星晶体；露出腰腹；深色短裙 + 白色荷叶边衬裙；腰间金色星星挂链；右腿腿环挂星
- 尾：一条细长的猫尾，蓝紫渐变，与发色一致
- 鞋：紫色渐变厚底鞋 + 白色堆堆袜，袜口挂星形饰物

**色板**（像素统计）

| 部位 | hex |
|---|---|
| 发·蓝段 | `#6C6BB6`（暗 `#362F68`，亮 `#A0A1EB`） |
| 发·紫段 | `#9671CE`（亮 `#C2A1F0`） |
| 发·洋红段 | `#D59BE8`（暗 `#A971C6`，亮 `#EBBBF5`） |
| 金瞳 | `#F7CF82`（暗 `#E6AB54`） |
| 红瞳 | 未测到，目测约 `#E23B57` |
| 耳内粉 | `#E9A0B8`（亮 `#F9B9CE`） |
| 深靛衣 | `#251E47` |
| 四角星 | `#AF9CD6`（暗 `#624996`，亮 `#FCF4FB`） |
| 肤 | `#FCDFD6` |
| 官方标志色 | 单色 = 白 `#FFFFFF`；彩色 = 黄 `#FFE432` / `#FBBC04` / `#FFEE48`、红 `#FC413D`、绿 `#00B95C`、蓝 `#3186FF` / `#749BFF` |

**版权**：同 Zcode 娘 / GLM 娘（站方「暂未标注」，model-muses 记「可二创，非商业」）。原图不可打包。

### 2.4 URL 可达性验证（`curl -sI -L`，2026-12-20）

| URL | 状态 | content-type |
|---|---|---|
| `https://upload.wikimedia.org/wikipedia/commons/9/95/DeepSeek-icon.svg` | 200 | image/svg+xml |
| `https://upload.wikimedia.org/wikipedia/commons/e/ec/DeepSeek_logo.svg` | 200 | image/svg+xml |
| `https://cdn.simpleicons.org/deepseek` | 200 | image/svg+xml |
| `https://www.deepseek.com/favicon.ico` | 200 | image/vnd.microsoft.icon |
| `https://zcode.z.ai/favicon-192x192.png` | 200 | image/png |
| `https://zcode.z.ai/apple-icon.png` | 200 | image/png |
| `https://zcode.z.ai/images/summary_large_image.png` | 200 | image/png |
| `https://unpkg.com/@lobehub/icons-static-svg@1.107.0/icons/antigravity-color.svg` | 200 | image/svg+xml |
| `https://unpkg.com/@lobehub/icons-static-svg@1.107.0/icons/antigravity.svg` | 200 | image/svg+xml |
| `https://unpkg.com/@lobehub/icons-static-svg@1.107.0/icons/zai.svg` | 200 | image/svg+xml |
| `https://unpkg.com/@lobehub/icons-static-svg@1.107.0/icons/deepseek-color.svg` | 200 | image/svg+xml |
| `https://xn--pssy23gqgbz2d718b.com/characters/deepseek`（及 `/glm` `/zcode` `/gemini`） | 200 | text/html |
| `https://xn--pssy23gqgbz2d718b.com/works/deepseek202610170005.html`（及 `/works/glm202610170001.html` `/works/zcode202610170001.html` `/works/gemini202610170002.html`） | 200 | text/html |
| DeepSeek 娘原图 PNG：`https://img.xn--pssy23gqgbz2d718b.com/originals/94/94d58f15c93896d726be1c140de70cc06f3e33cd779bfdf3fe49355b30cce565.png` | 200 | image/png |
| GLM 娘原图 PNG：`https://img.xn--pssy23gqgbz2d718b.com/originals/38/38a53dbfa1d851dd3c33212a2da09573f1f26508b5a09064476d775add9f1a8b.png` | 200 | image/png |
| Zcode 娘原图 PNG：`https://img.xn--pssy23gqgbz2d718b.com/originals/40/405cd1a582834013d3657bd977733678e5b2a4803b5725354db4c9af56bc5550.png` | 200 | image/png |
| Gemini 娘原图 JPG：`https://img.xn--pssy23gqgbz2d718b.com/originals/1d/1dc86d13132d97ecf3c368b250676a014eb7496703704138b3ecbfe30d0acf25.jpg` | 200 | image/jpeg |
| 同四张的 720×1280 展示图（把 `originals` 换成 `display`、扩展名换成 `.webp`） | 200 | image/webp |
| 角色头像：`https://img.xn--pssy23gqgbz2d718b.com/assets/portraits/{deepseek,glm,zcode,gemini}.webp` | 200 | image/webp |
| `https://www.bilibili.com/opus/1235342292138590229`、`/opus/1236362986801594377`（Harness 两版） | 200 | text/html |
| `https://github.com/Arnav8452/atom`、`https://www.bilibili.com/video/BV1HDWt6LEM7` | 200 | text/html |
| `https://antigravity.google.com/` | **000（本网络不可达）** | — |
| `https://raw.githubusercontent.com/...`、`https://cdn.jsdelivr.net/npm/...` | **000（本网络不可达）** | — |
| `https://www.reddit.com/r/google_antigravity/...` | **000（本网络不可达）** | — |

---

## §3 矢量重绘规格

### 3.0 通用约定

- 画布 100×100，原点左上，坐标写作 `(x, y)`，「心」= 椭圆 / 圆心。半身头像用 y 0–100，全身立绘把画布按 9:16 纵向拉长、头部占上 38%。
- 层序 = 下文 L1 → L12 的顺序。**只保住三四个识别锚点**（站方设计规律：「变的是衣服，不变的是锚点」），服装与道具可随状态换。
- 线稿是**彩色线稿**，不用纯黑描白发；白毛角色用冷灰蓝线。
- 动效建议：呼吸 = 整体 `scale 1.00 → 1.015`（3s 正弦）；「思考中」= 眼罩上的 Z / 发饰星 / 呆毛 做一次 600ms 的脉冲；「等待审批」= 腮红加深 + 身体前倾 2°。

### 3.1 DSH「蓝色大肥鱼」—— 鲸鱼娘（半身头像）

**锚点**：鲸鳍耳 + 呆毛 + 女仆头饰 / 围裙上的鲸徽 / 大鲸尾。

| 层 | 内容 | 几何 | 颜色 |
|---|---|---|---|
| L1 | 鲸尾（右后） | 起 `(74,52)` → 曲线到左叶尖 `(80,24)` → 内凹缺口 `(88,34)` → 右叶尖 `(99,20)` → 外弧回 `(93,58)` → 收到 `(82,72)` 闭合 | 上 `#2A3166` → 下 `#4A5AA8` |
| L2 | 后发 | 头顶弧心 `(50,14)` 半径 23 的上半圆；左缘 `(27,22)`→`(14,56)`→`(20,70)`→`(10,92)`，右缘镜像；底缘 5 个圆弧发梢 | 竖向渐变 根 `#3F5FB0` → 中 `#7898C2` → 梢 `#B4CCE3` |
| L3 | 裙与围裙 | 裙梯形 `(30,62)-(70,62)-(82,100)-(18,100)`；胸板 `(42,62)-(58,62)-(60,78)-(40,78)`；围裙 `(34,76)-(66,76)-(72,100)-(28,100)` 顶边微弧 | 裙 `#29294B`；胸板 `#F8F5F8`；围裙 `#FBFAFC` |
| L4 | 领与领结 | 领口 4 个白半圆 r=3 沿 `y=62`；领结心 `(50,66)`，左叶 `(42,61)-(49,66)-(42,72)`，右叶镜像；结心圆 r=2 + 宝石 r=1.2 | 结 `#29294B`；结心 `#3B3F7A`；宝石 `#6FB2F0` |
| L5 | 脸 | 上缘椭圆弧心 `(50,38)` rx15 ry15.5，下颌经 `(38,47)`、`(50,54)`、`(62,47)` | `#FBE6DE` |
| L6 | 鲸鳍耳（左右） | 左鳍 `(33,30)`→`(16,38)`→缺口`(22,39)`→`(22,42)`→`(28,47)`→`(34,40)` 闭合，下缘 3 个白半圆 r=1.8；右鳍镜像 | `#2A3166` |
| L7 | 刘海 + 呆毛 | 额上弧 `(34,27)`→`(66,27)`，下缘 5 尖 `(37,36)` `(43,33)` `(50,37)` `(57,33)` `(63,36)`；呆毛 = 1.6 宽的问号形曲线：从 `(52,14)` 起向上弯到顶点 `(58,2)`，再向左回勾到 `(50,6)` | 刘海 `#3F5FB0`；呆毛描边 `#2E4A9E` |
| L8 | 女仆头饰 | 外弧 `(31,19)` 经 `(50,8)` 到 `(69,19)`，内弧 `(35,22)`→`(65,22)`；下缘 7 个半圆 r≈2.6；右侧蓝蝴蝶结 `(68,24)` | `#FFFFFF`，内弧阴影 `#DCE3F2`；结 `#5FA8F0` |
| L9 | 眼 | 心 `(43.5,40)` 与 `(56.5,40)`；眼白 rx4.2 ry4.9；虹膜 rx3.7 ry4.6；瞳孔 rx1.5 ry2.6 | 眼白 `#FFFFFF`；虹膜径向 上 `#CFE9FB` → 下 `#3F8DE0`；上缘暗环 `#2A62B8`；瞳 `#1E4FA8`；上睫线 `#1C2C5E` 宽 1.5 |
| L10 | 眉 / 鼻 / 嘴 / 腮红 | 眉细弧 `y=33`；鼻点 `(50,45)`；开口笑 `(46,47.5)` 弧到 `(54,47.5)` 下缘到 `(50,51.5)`，虎牙 `(52.5,47.6)`；腮红椭圆 rx3 ry1.6 于 `(38,45.5)` `(62,45.5)` | 眉 `#33549E`；鼻 `#E0A79A`；口 `#D9556A`；舌 `#F08A98`；腮红 `#F7B8B8` 55% |
| L11 | 鲸徽 | 围裙正中 `(50,88)`，10×10 的鲸剪影（几何见 §3.4-c） | `#2E3A78`（或品牌蓝 `#4D6BFE`） |
| L12 | 高光 | ①天使环：`y≈18` 一条白 32% 月牙带，`(33,20)`→`(67,20)`，中间宽 3 两端尖；②后发左右各一条竖高光 `(24,34)-(20,60)`、`(76,34)-(80,60)`，白 22% 宽 2；③眼内：左上白圆 r1.4 + 右下小弧 r1.0 `#E8F6FF` | — |

线稿：主描边 `#1F2A55` 宽 1.2；皮肤处 `#C98F86` 宽 1.0；白布处 `#A9B4D6`。

**Harness 皮肤差异**（DSH 平台专用，几何不变只换色 + 加束带）：后发渐变改 `#15161D → #D4D2DD`，刘海底色 `#15161D`；裙 `#181A24`，白 `#F7F6F7`，灰 `#B8B6C6`；鲸尾 `#343744 → #D5D3DE`；异色瞳——**角色左 `#C4303C`、右 `#1E58A2→#64A5DA`**；加三条黑束带（宽 2.2 `#14151C`）：胸下水平 `(34,70)-(66,70)`、交叉 `(38,62)-(62,84)` 与 `(62,62)-(38,84)`，各带 2×2 银扣 `#C9CED6`；鲸徽改为挂在白菱形徽章上（对角 10×14，黑边 `#181A24`）。

### 3.2 ZCode「狐娘」—— 两套皮肤共用几何（半身头像）

**锚点**：狐耳 + 绣 Z 的眼罩 + 铃铛 + 狐尾 + 蓝图卷。皮肤 A = 白狐（Zcode 娘，正典）；皮肤 B = 黑狐（GLM 娘，贴合「黑」与 ZCode 官方黑白主题）。

| 层 | 内容 | 几何 | 皮肤 A（白狐） | 皮肤 B（黑狐） |
|---|---|---|---|---|
| L1 | 狐尾（右后） | 起 `(70,78)` → 上扬 `(92,50)` → 尖端卷到 `(99,66)` → 外缘回落 `(84,96)` → `(72,92)`；外缘 6–7 个锯齿毛簇（齿高 3） | 主体 `#F7F8FC`，上 1/3 渐入 `#A9C6F2` | 主体 `#14131A`，尖端 1/4 `#F4F2F6` |
| L2 | 后发（长直发） | 头顶 `(50,14)`；左缘 `(28,20)`→`(22,60)`→`(26,96)`，右缘镜像；底缘齐平略圆 | 上 `#FFFFFF` → 下 `#E6ECF8`，末端 10% `#A9C6F2` | 上 `#0E0E14` → 下 `#23232E`；右后两缕蓝色内层发 `#2F5BD8` |
| L3 | 狐耳 | 左耳 `(27,24)-(44,15)`-尖 `(21,2)`，内缘略凹；右耳 `(56,15)-(73,24)`-尖 `(79,2)` | 外 `#F7F8FC`；内 `#C9D8F6` | 外 `#14131A`；内 `#F4F2F6` + 3 个白毛簇弧 |
| L4 | 衬衫 / 领结 / 围裙 | 衬衫 `(32,60)-(68,60)-(72,100)-(28,100)`；黑领结心 `(50,58)` 左右两圆角三角；围裙 `(36,72)-(64,72)-(70,100)-(30,100)`，口袋 `(40,80)-(54,92)` | 衬衫 `#FBFAFD`；领结 `#14131A` + 蓝宝石 `#4F86E8`；围裙 `#C9D8F6`；口袋 `#B7CBF3`；铅笔 `#F2C14E` | 领结改黑缎带 + Z 徽；围裙改黑色前裙片 `#14131A`，上绣白色像素十字 |
| L5 | 脸 | 心 `(50,37)` rx14.5 ry15 | `#FBEEE9` | `#FCF0EC` |
| L6 | 刘海 + 鬓发 + 发夹 | 中分，下缘 4 尖 `(38,30)` `(45,27)` `(55,27)` `(62,30)`；两侧鬓发垂到 `y=56`；左侧银色结形发夹 `(38,22)` | `#FFFFFF` | `#0E0E14` |
| L7 | 眼罩 | 圆角矩形 `(35,32)-(65,43)` r=5；上下缘各 8 个荷叶半圆 r=1.2；正中「Z」高 6；两侧闭眼绣弧 + 3 根短睫；两端蝴蝶结 `(33,38)` `(67,38)` 各垂一枚铃铛到 `(31,45)` `(69,45)` r=2.2 | 罩体 `#D6E2F8`；Z `#4F86E8`；绣线 `#5F86D6`；结 `#7FA8EE`；铃 `#C9CED6` / 暗 `#8E94A0` / 缝 `#4A4E58` | **眼罩推到额头** `(35,17)-(65,27)`：罩体 `#14131A` + 白荷叶边 + 右侧银方 Z 徽 `(63,21)`；**双眼可见**：虹膜 `#516081` + 白高光，温柔微笑 |
| L8 | 嘴 / 腮红 | 小弧笑 `(47,47)`→`(53,47)`；腮红 `(39,45)` `(61,45)` | 口线 `#C9807A`；腮红 `#F9C9C9` 45% | 同左 |
| L9 | 蓝图卷（最前层，左侧） | 圆柱 `x 14–27`、`y 14–90`；顶面椭圆心 `(20.5,14)` rx6.5 ry2.6，内环 rx4 ry1.6；柱面竖线每 3、横线每 6 | 柱面 `#C4D2EE`；顶面 `#E4EBF8`；内环 `#A9BBDD`；网格白 70% 宽 0.5；左缘亮线 `#F2F6FD` 宽 1.2 | 换成黑书册（`x 16–34`、`y 30–62`，`#131219`，封面白 Z 高 8，书口白线） |
| L10 | 高光 | ①发顶天使环 `y≈17` 白 40%；②耳内上缘白；③尾背上缘白 50% 宽 2；④蓝图顶面高光 | — | 天使环改白 18%；**右缘轮廓光**白 40% 宽 1.2（黑角色靠轮廓光分形） |

线稿：A `#8A94AD` 宽 1.0；B `#000000` 宽 1.1。平台徽章用官方 Z 徽章（§3.4-a）。

### 3.3 Antigravity「哈基米」—— 猫娘（半身头像）

**锚点**：猫耳（粉内耳）+ 四角星发饰 + 一红一金异色瞳 + 蓝紫渐变发 + 猫尾。

| 层 | 内容 | 几何 | 颜色 |
|---|---|---|---|
| L1 | 猫尾（左后） | 起 `(34,84)` → `(14,94)` → 上卷尖 `(6,78)`；锥形宽 5→2.5 | 根 `#6C6BB6` → 尖 `#9671CE` |
| L2 | 后发（大波浪） | 头顶 `(50,12)`；最宽处 `y≈52`，`x 6..94`；下缘到 `y=94`，每侧 3 个外卷螺旋（卷心 r≈4） | 竖向渐变 顶 `#6C6BB6` → 中 `#9671CE` → 梢 `#D59BE8`；**左侧偏蓝、右侧偏紫** |
| L3 | 猫耳 | 左 `(24,23)-(42,14)`-尖 `(26,2)`；右 `(58,14)-(76,23)`-尖 `(74,2)` | 外毛 `#6C6BB6→#9671CE`；内耳 `#E9A0B8`；耳根白毛簇 `#FFFFFF`；内耳上缘柔光 `#F9B9CE` |
| L4 | 呆毛 | 1.4 宽曲线 `(50,11)`→`(57,4)`→`(54,10)` | `#6C6BB6` |
| L5 | 上衣 / 袖 / 腰链 | 上衣 `(34,60)-(66,60)-(64,84)-(36,84)`；胸前三尖星高 7 心 `(50,67)`；观察者左白色分离袖自 `(26,70)` 宽 9 带 2 层荷叶边；观察者右靛蓝宽袖自 `(74,70)`；腰链 `y=88` 弧线挂 3 颗小星 | 衣 `#251E47`；星晶体 `#8FD3F5→#C9A0F5`；白袖 `#F8F6FB`；宽袖 `#2D2658` + 白领衬 + 金边 `#E5B85C` 宽 1.0；链 `#E5B85C` |
| L6 | 脸 | 心 `(50,37)` rx14.5 ry15 | `#FCDFD6` |
| L7 | 刘海 | 中分，下缘 5 尖 `(36,31)` `(42,27)` `(50,32)` `(58,27)` `(64,31)` | `#6C6BB6→#8B84CC` |
| L8 | 四角星发饰 + 漂浮星 | 主星心 `(67,15)`，四尖 `(67,5.5)` `(76.5,15)` `(67,24.5)` `(57.5,15)`，四边内凹（控制点 = 中心 + 0.18 × 尖向量）；漂浮小星 `(19,20)` 尺寸 4、`(86,12)` 尺寸 5、`(82,44)` 尺寸 3 | 线性渐变 左上 `#8FD3F5` → 右下 `#C9A0F5` → `#F5A0C8`；内嵌 55% 尺寸白 60% 小星；漂浮星同渐变、透明度 0.75 |
| L9 | 异色瞳 | 心 `(43.5,39)` 与 `(56.5,39)`；虹膜 rx3.8 ry4.8；瞳孔 rx1.4 ry2.6 | **观察者左 = 红瞳** `#E23B57`（上缘 `#B01F3A`）；**观察者右 = 金瞳** `#F7CF82`（上缘 `#E6AB54`）；瞳 `#3A2438`；上睫线 `#2A1F4A` 宽 1.5 |
| L10 | 眉 / 嘴 / 腮红 | 眉 `y=31.5`；浅笑 `(46.5,47.5)`→`(53.5,47)` 右端上扬；虎牙 `(52,47.6)`；腮红 `(38.5,44.5)` `(61.5,44.5)` | 眉 `#5B4A9A`；口线 `#B5606A`；腮红 `#F7B4B4` 50% |
| L11 | 星芒粒子 | 外围 6 颗四角星，尺寸 2–5：`(10,34)` `(90,30)` `(24,8)` `(78,60)` `(12,64)` `(92,78)` | 白 60% 或同虹彩渐变 |
| L12 | 高光 | ①发顶天使环 `y≈14` 白 35%；②`y≈36` 一条虹彩光泽带 `#C9A0F5` 30%；③主星中央白点；④每只眼左上白圆 r1.3 + 右下迷你四角星高光白 90% | — |

线稿：`#2A1F4A` 宽 1.1；皮肤处 `#C98F86`。平台徽章用官方拱形 A（§3.4-b）+ 深靛星空底。

### 3.4 官方标志几何（商标，仅作平台徽标的名义性使用）

**a) Z 徽章（ZCode）**

官方 Web bundle 里的 Z 字是三段路径（viewBox `0 0 256 218`）：

```
上横杠  M134.4,0.13 L116.48,25.602 C113.665,29.57 109.054,32.002 104.064,32.002 L6.4,32.002 L6.4,0 Z
斜杠    M256,0.13   L102.401,217.732 L0,217.732 L153.599,0.13 Z
下横杠  M121.601,217.732 L139.65,192.134 C142.465,188.166 147.076,185.734 152.067,185.734 L249.604,185.734 L249.604,217.736 Z
```

24×24 的等价版（lobe-icons ZAI）：`M12.105 2L9.927 4.953H.653L2.83 2h9.276zM23.254 19.048L21.078 22h-9.242l2.174-2.952h9.244zM24 2L9.264 22H0L14.736 2H24z`

几何要点：上横杠左端被斜杠角度切平，下横杠右端同理，斜杠从右上贯到左下。徽章容器（官方欢迎页规格）：56×56、圆角 12、180° 线性渐变 `#000000 → #151718`、白 10% 内描边、两层投影 `0 10 15 -3` 与 `0 4 6 -4`（颜色黑 20%，即 `#33000000`），Z 字占 32×27.25 居中。

**b) 拱形 A（Antigravity）**

单色路径（viewBox `0 0 24 24`）：

```
M21.751 22.607c1.34 1.005 3.35.335 1.508-1.508C17.73 15.74 18.904 1 12.037 1 5.17 1 6.342 15.74.815 21.1c-2.01 2.009.167 2.511 1.507 1.506 5.192-3.517 4.857-9.714 9.715-9.714 4.857 0 4.522 6.197 9.714 9.715z
```

几何：关于 `x≈12.04` 轴对称的实心拱。外轮廓顶点 `(12.04,1)` 圆润，向下外扩到两脚 `(0.82,21.1)` 与 `(23.26,21.1)`，脚端各带一个小外翻；内挖拱门顶点 `(12.04,12.9)`，向下张开到 `(2.32,22.6)` 与 `(21.75,22.6)`。单色 = 白。彩色版 = 在此蒙版内叠 Google 四色模糊椭圆，共 11 枚（高斯模糊标准差 1.1–5.4；从上到下大致分布）：左上黄 `#FFE432`、顶部谷歌黄 `#FBBC04`、右上红 `#FC413D`（两枚）、左侧绿 `#00B95C`（三枚，其中两枚重叠）与浅黄 `#FFEE48`、右侧浅蓝 `#749BFF`、中下蓝 `#3186FF`（两枚）。CustomPainter 做法：先 `clipPath` 蒙版路径，再画这 11 个带 `MaskFilter.blur` 的椭圆，最后叠一层顶部向下的白 4%→0 渐变。

**c) 蓝鲸（DeepSeek）**

官方 SVG（viewBox `0 0 30 30`，单色 `#4D6BFE`）：`https://upload.wikimedia.org/wikipedia/commons/9/95/DeepSeek-icon.svg`。把该路径栅格化后的形状（`#` = 有色）：

```
.............................######........##...................
................##################........######.........##.....
.............######################.......########.########.....
...........###########################.....###############......
..........##############################....#############.......
.........#################################....########..........
.........###.......#########################..#####.............
.........###............###########....############.............
.........###..............#########.##...#########..............
.........####...............##########....########..............
.........#####................###################...............
..........#####................#################................
...........#####.................##############.................
............#####........###......############..................
.............#######......#####.....########....................
...............###################....###########...............
..................#####################....####.................
.....................###############............................
```

几何要点（单一实心色，靠负形分割）：

1. **背部 / 头顶**：上方一个大圆弧块，约占宽度的左 2/3，上缘有一个小隆起（背鳍）
2. **尾鳍**：右上角一对向上的叶，中间一个 V 形缺口；与身体之间留一道细白缝，在下部相连
3. **下颚「C」**：左侧一条向下渐粗的竖笔，底部向右弯成下缘
4. **胸鳍**：C 形内部一条粗「逗号」，从上颌下方向右下弯
5. **负形**：C 形开口处一块月牙形留白（读作嘴 / 眼），加上颚与胸鳍之间的一线留白

---

## §4 未找到项、环境阻塞与存疑项

**未找到**

1. 没有名为「黑猫狐狸娘」的 ZCode 形象。最接近的两个是 Zcode 娘（白狐）与 GLM 娘（黑狐），见 §2.2。
2. ZCode 官方吉祥物 / 看板娘：不存在。本机桌面版 asar 全量清单 + 官网 favicon 均只有 Z 徽标。
3. Google Antigravity 官方吉祥物：不存在；「蓝色大肥鱼」站内搜索 `antigravity` / `反重力` 无结果，即该形象体系里没有「Antigravity 娘」角色页。
4. DeepSeek 官方品牌指南页：不存在公开版本。`#4D6BFE` 取自 Wikimedia Commons 上的官方 logo SVG 与 lobe-icons；simple-icons 用的是 `#5786FE`，两者差异未能定论，本文以官方 SVG 为准。
5. Antigravity 官方品牌色：官网不可达，未取得一手来源。§3.4-b 的彩色值来自 lobe-icons 对官方图标的矢量描摹。

**环境阻塞（本网络）**

6. `antigravity.google.com` 连接失败（`curl` 000）——与交付物 9 的记录一致。
7. `raw.githubusercontent.com` 与 `cdn.jsdelivr.net` 连接失败（000）。变通：GitHub 文件走 `api.github.com/repos/.../contents/...` + `Accept: application/vnd.github.raw`；npm 包走 `unpkg.com`。
8. `www.reddit.com` 连接失败（000），AgyPet 线程内容只来自搜索摘要。
9. Wikimedia 缩略图接口返回 400 / 429，未取得 PNG 渲染；改用自写脚本把 SVG path 栅格化成字符画（§3.4-c）。
10. `gh` CLI 不可用；GitHub 匿名 API 限额 60 次 / 小时。

**存疑 / 需用户确认**

11. 「黑猫狐狸娘」到底指白狐 Zcode 娘还是黑狐 GLM 娘，本文按「几何取 Zcode 娘、配色优先黑狐」给了两套皮肤（§3.2），需要用户拍板默认皮肤。
12. DSH 用基础版（蓝发）还是 Harness 版（黑白灰 + 异色瞳）：用户说的是「蓝色」，本文默认基础版、Harness 版作为皮肤；两者锚点一致。
13. 取色为参考 JPG 的像素统计，混有阴影与描边；红瞳（DSH Harness 版、Gemini 娘）与金饰面积太小未测到，表中已标「目测」。
14. 版权：ZipZipPipe 的立绘站方标「授权暂未标注」，model-muses 记作者口头「可二创，非商业」；DeepSeek 相关为 CC BY-NC-SA 4.0。**原图与高度拟真的重绘都不应进安装包或商业分发**；§3 的规格刻意做了扁平化简化，但角色设计本身的归属仍在原作者，正式上线前建议再评估或联系作者。
15. §3 建议的三平台配色（DSH 蓝 `#4D6BFE`、ZCode 黑白 + 长春花蓝、AG 蓝紫渐变 + 四色星）与交付物 6「三平台同色系、不引入第四色相」的约定不同。既然用户要求三平台各做独立 UI，本文默认以 §2 色板为准，交付物 6 的平台角标色映射（蓝鲸尾 / 青绿六边形 / 星环）需要同步修订。
