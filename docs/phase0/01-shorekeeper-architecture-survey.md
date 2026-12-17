# Phase 0 · 交付物 1 — ShorekeeperApp 现有架构摘要与改造入口清单

> 调研日期：2026-12-18 ｜ 调研范围：`D:\VCP\ShorekeeperApp` 全部源码、配置、CI、周边系统（ShorekeeperWeb / DSH / ZCode 桌面版）

## 1. 现状一句话

**ShorekeeperApp v0.3.4 不是空项目，也不是 Flutter 项目**——它是一个"零 androidx 依赖"的纯 Java Android WebView 壳，复用 PC 端 ShorekeeperWeb 桥（`http://100.102.28.66:7777`，Tailscale 内网）的 Web UI，外加一个前台服务做 SSE 守听通知。已有 9 个本地提交，已接 GitHub 远端（`194268/ShorekeeperApp`）和可工作的 CI。

## 2. 文件级清单（全部 15 个源文件）

| 文件 | 内容 | 对本次改造的价值 |
|---|---|---|
| `MainActivity.java` (221行) | 状态机壳：HTTP HEAD 探测桥(3s超时)→可达则 WebView 全屏 / 不可达则引导页(拉起 Tailscale)；`singleTask`；返回键=网页后退 | 探测→降级页的**状态机模式**值得保留；WebView 路线将被 Flutter 替换 |
| `KeepAliveService.java` (288行) | 前台服务 + **SSE 守听循环**（`/api/events`，60s 读超时，指数退避 3s→30s）；双管道通知去重（chat-end 5s 窗 / history 补课 / topic-activity 跨话题游标）；4s 通知节流；前台抑制 | **直接移植对象**：后台通知基建（双通道 IMPORTANCE_LOW/HIGH、`stopWithTask=false`、`onTaskRemoved` 自重启、START_STICKY）→ Flutter 原生宿主 Kotlin 版 |
| `AndroidManifest.xml` | `queries` 声明双 Tailscale 包名（官方/Play=com.tailscale.ipn，F-Droid=io.tailscale.ipn，Android 11+ 包可见性）；`usesCleartextTraffic`；`foregroundServiceType="dataSync"` | manifest 片段全部照搬到 Flutter 的 android/ 宿主 |
| `app/build.gradle` | compileSdk 34 / minSdk 24 / targetSdk 34 / versionCode 8；**dependencies 为空**（只用 android.app + org.json） | 证明该仓库 CI 曾零依赖编译成功；新版将引入 Flutter 依赖体系 |
| 根 `build.gradle` / `settings.gradle` | AGP 8.5.2，单模块 `:app` | 随 Flutter 化废弃，迁移到 `legacy-android-shell/` |
| `.github/workflows/build.yml` | push→main + dispatch；JDK17(Temurin) + Gradle 8.7 + `gradle assembleDebug` + artifact 上传 | **已验证的 CI 骨架**，将被 `android-release.yml`（Flutter 版）替代；JDK17/缓存思路保留 |
| `README.md` / `BLUEPRINT.md` | 里程碑 M0-M3 已全部落地（壳/保活/韧性/通知）；"数据主权在 PC，App 是视图"原则 | 设计原则沿用：**移动端是统一控制视图** |
| `dist/app-debug.apk` 等 | CI 产物存档 | 历史产物 |
| `t __VCP_COMMAND_*__` ×2 | VCP 命令管道误写盘的垃圾文件（一个为 v0.3.3→v0.3.4 diff——已入库，一个为 less 手册输出），**未跟踪、无独有内容** | 应删除 |

## 3. 周边系统（本仓库的数据源与协议现场）

1. **ShorekeeperWeb 桥**（`D:\VCP\ShorekeeperWeb\server.js`，v0.3.7）：Node HTTP 服务，端点 `/api/state / /api/topics / /api/events(SSE) / /api/send / /api/interrupt / /api/edit / /api/regenerate / /api/usage`。它是"手机=PC 的视图"架构的现有实证，其 SSE 事件设计（chat-end / history / topic-activity）已在新版适配器事件模型中吸收。
2. **DSH 本体**（`D:\VCP\DSH`）：`@deepseek-ai/dsh` npm 包（bin: `D:\VCP\DSH\node_modules\@deepseek-ai\dsh\lib\bin.js`），WebUI 端口 3080，环境四件套（DSH_HOME / DEEPSEEK_API_KEY / DEEPSEEK_BASE_URL / DSH_PERMISSION_MODE）。
3. **`D:\VCP\DSH\SOP_dispatch.md`（第一手协议资料）**：完整记载 DSH WebUI 协议——
   - 认证：`GET http://127.0.0.1:3080/?token=X` → 200 + cookie（崩溃重启后旧 token 立即 401）
   - `POST /api/session/list`：信封**内层键 `_request`（带下划线）**
   - `POST /api/session/prompt`：信封内层键 `request`（**无下划线，与 list 相反**）；信封 `{type:"client-request", rpcId:uuid, method:"session/prompt", payload:{args:{request:{requestId, sessionId, mode:"queue", content:[{type:"text",text}]}}}}`
   - 会话 ID 格式 `session-<uuid>`；projcache 投影最长 16min 延迟
   - ⚠ 该 SOP 与 dsh-Go `dsh_client` 的协议逆向（见交付物 2）相互印证，但 SOP 的 `_request`/`request` 差异是重要实现细节
4. **ZCode 桌面版**（`D:\VCP\ZCode`，Electron 安装目录，app.asar 389MB）：已解剖出 V2 云 relay 远控协议第一手证据（见交付物 3）。注意：**本地安装的是成品二进制，协议改造以 Zemote（ZCode-Android）逆向 + 官方 docs 双源核对为准**。
5. **守岸人的能力地图**（`D:\VCP\守岸人的能力地图.md`）：VCP 插件生态全景，与本项目无直接耦合，但确认了"守岸人"品牌语义（App 即守岸人的移动器官）。

## 4. 已有依赖盘点

- **运行时依赖：零**（`dependencies {}` 为空块——这是刻意设计，CI 最小攻击面）
- **隐式平台依赖**：org.json（Android 内置）、java.net.HttpURLConnection
- **构建期**：AGP 8.5.2 / Gradle 8.7 / JDK 17（CI）
- **网络形态**：仅 Tailscale 内网明文 HTTP（`usesCleartextTraffic="true"`）——新架构中 DSH/ZCode/Antigravity 走公网 HTTPS/WSS，明文开关仅对 Tailscale 网段保留

## 5. 可复用模块清单（移植而非重写）

| 现有资产 | 去处 | 方式 |
|---|---|---|
| KeepAliveService 的 SSE 循环 + 退避 + 通知去重 | Flutter 宿主 `android/.../ShorekeeperForegroundService.kt` | 逻辑照搬，SSE 事件改为统一事件流的通知管道 |
| 双通知通道（状态 LOW + 告警 HIGH 带声/振/锁屏公开） | 同上 | Kotlin 原样移植 |
| MainActivity 的探测→引导页状态机 | Flutter 层 `ConnectionStatusPanel` | 逻辑上移 Dart；Tailscale 包检测留原生 channel |
| manifest 权限/queries/服务声明 | Flutter android/ 宿主 | 复制粘贴 |
| CI 骨架（checkout→JDK→build→artifact） | `.github/workflows/android-release.yml` | 扩展为 Flutter 工具链版本 |
| 版本号规范（versionCode 递增 / versionName 0.x.y） | 新 pubspec | 沿用 0.4.x 起跳 |

## 6. 需要改造的入口点（改造手术单）

1. **仓库布局**：改为 dsh-Go 分层——`app/`(Flutter) + `packages/`(Dart 协议包) + `tooling/`(构建脚本) + `legacy-android-shell/`(现有壳原样迁入，保留 git mv 历史)。
2. **入口**：`MainActivity.java` → Flutter `FlutterActivity` + `MainActivity.kt`（保留 Tailscale 探测 channel）。
3. **构建**：根 `build.gradle`/`settings.gradle` → Flutter 标准 + `.github/workflows/android-release.yml`。
4. **通知**：KeepAliveService 的 SSE 源从"桥的 /api/events"改为"三适配器事件流的审批/完成通知聚合"。
5. **凭据**：从"无凭据"升级为 Keystore AES-GCM 加密保险库（见交付物 4）。
6. **versionCode**：8 → Flutter 化后从 9 续跳（避免降级安装冲突）。

## 7. 结论

ShorekeeperApp 是**已验证的"壳+通知+CI"三件套**，但与目标形态（三平台适配器、统一事件流、Flutter 海浪 UI）之间隔着一次**完整 Flutter 化迁移**。现有代码 100% 可留作原生宿主的参考实现，0% 可直接作为 UI/网络层复用——复用点全部在"移植逻辑"而非"复用代码"层面。
