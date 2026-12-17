# Phase 0 · 交付物 2 — dsh-Go 可借鉴模块清单

> 对象：`ccch1mneyyy/dsh-Go`（AGPL-3.0；sdk/ 与 examples/ 为 MIT）｜ Flutter 3.47.7 / Dart ^3.13.4 ｜ 61.4k stars
> ⚠ 许可注意：AGPL-3.0 具传染性——**只借鉴协议知识、参数数值与架构模式，不复制源码**；需复用源码的部分（如 dartssh2）按其上游许可单独引入。

## 1. 仓库分层（本项目照此布局）

```
dsh-Go/
├── app/            # Flutter 应用：lib/ 31子目录 + android/ ios/ ohos/ 三端宿主 + shaders/
├── packages/       # 纯 Dart 协议包：dsh_client(89个src文件) / dsh_remote / dartssh2 / dsh_tavern
├── tooling/        # 28个构建/校验脚本
├── runtime/        # 原生运行时（build-runtime.sh, tawcroot, agent-host）
├── sdk/ examples/  # MIT 许可的插件套件
└── .github/workflows/  # 15个 workflow
```

**采纳到本项目**：`app/` + `packages/shorekeeper_core` + `packages/dsh_client` + `packages/zcode_client` + `tooling/`；不采纳 ohos/桌面端/宠物/论坛等超范围模块。

## 2. 核心借鉴 ①：dsh_client 协议分层（DSH 适配器的直接蓝本）

```
DshCarrier(可插拔传输) → DshHttpCarrier → DshRpc → DshMux → DshClient
engine pin: DSH 0.3.0-rc.2
```

### 2.1 认证（与本地 SOP 双源印证）
- 引擎就绪 stdout：`dsh web: http://127.0.0.1:3080/?token=…` → `DshLaunchUrl.tryParse` 要求非空 token query
- 登录：`GET /?token=<token>` → **303/302 + Set-Cookie**；401 = token 失效
- Cookie 名：**`dsh-auth-<base64url(sha256(authority))>`**；值：**`v1.<payload>.<signature>`**；绑定精确 host:port，有效期 30 天
- 可选 `hostHeader` 覆盖（隧道场景）；从不发送 Origin 头；无 CSRF token（靠 Host/sec-fetch-site fence）
- 超时：连接 10s / 请求 120s / 流式空闲 20s；>1MB JSON 用 Isolate 解码

### 2.2 Unary RPC
- `POST /api/<endpoint>`，信封 `{type:'client-request', rpcId:uuidV4, method:endpoint, payload:{args:{...}}}`
- **业务失败与网关失败都是 HTTP 200** `{ok, value|error}`；响应 `type:'server-response'` + rpcId 校验
- 仅传输层错误用 HTTP 状态码：401 cookie / 403 fence / 404 unclaimed / 415 content-type

### 2.3 WebSocket 多路复用 `/api/remote.mux`
- 首帧必须 `{"type":"ready","clientId":"..","host":{"home":".."}}`，15s 超时 → 4001
- 帧：客户端 `open{streamId,endpoint,payload}` / `item` / `end` / `cancel`；主机回 `item{value}` / `end` / `error{code,message}`
- generation 计数器：换代后所有逻辑流必须重开；重连退避 **500ms→1s→2s→4s→8s→10s + 50-100% 抖动**；ping 15s
- 关闭码语义：4000 重连 / 4001 ready 超时 / 4002 协议错 / 4003 $events 死亡

### 2.4 端点全集（DSH 适配器 Phase 1 功能清单的依据）
| 域 | 端点 |
|---|---|
| 会话 | `session/list` `session/create` `session/prompt`(requestId/sessionId/mode:queue\|steer/content块) `session/cancel` `session/updateQueue` `session/page`(分页历史) `session/follow` `session/fork` `session/rename` `session/search` |
| 内容块 | `{type:'text'}` / `{type:'image',mediaType,data≤20MiB}` / `{type:'file',receiptId}` |
| 模型/凭据 | `models/catalog` `session/selectModel`(provider/model/reasoningEffort) `llm/listProviders` `credentials/set\|unset` |
| 审批 | `$events` 流中 `ApprovalRequestedEvent`/`UserQuestionRequestedEvent` 按 eventId 挂起；`'$events/result'`(outcome: result/next/rejected) 应答；`userQuestions/attachWait\|answer` |
| 其他 | `fileUploads/upload` `/api/session/uploadFileBinary` `permissionPresets/catalog` `commands/execute` |
| 流式 | `WatchOptions.assistantStream` 实时增量；断线后 `SessionSnapshotEvent` 重快照 + `ConnectionStateEvent` |

## 3. 核心借鉴 ②：tooling 构建脚本思路（→ 本项目 tooling/ + CI）

- `setup-toolchain.sh`：JDK Temurin 17 + Flutter（版本钉死+SHA256）+ cmdline-tools build 13114758；从 Flutter Gradle 源码 grep 出 NDK/compileSdk 版本；`sdkmanager --licenses` 后装 platform-tools/platforms/build-tools/NDK/cmake 3.22.1；写 `env.sh`。**本项目 CI 等价物 = subosito/flutter-action + setup-java + android-sdk 安装步**。
- `build-apk.sh`：`flutter build apk --<mode> --target-platform android-arm64 --build-name --build-number --dart-define=APP_VERSION=…`；versionName 从 pubspec 截取、versionCode 用构建分钟数；产物 aapt2 后验；**拒绝 --split-per-abi**；结束 `gradlew --stop`。
- `release-apk.yml` 签名法：base64 secrets（KEYSTORE_BASE64/PASSWORD/ALIAS/KEY_PASSWORD）→ 解到 `$RUNNER_TEMP/release.jks` → 写 `android/key.properties`（umask 077）→ `if: always()` 清理；无 secrets 则 debug 签名。**本项目 workflow 照此模式**。

## 4. 核心借鉴 ③：UI 主题参数（→ 海浪主题的玻璃参数基线）

### backdrop.dart（背景栈）
- `Stack → IgnorePointer > RepaintBoundary > CustomPaint` + 透明 Material（涟漪画在背景上）
- 垂直渐变 top→bottom，浅色模式色度 ≤ 0.019（近灰但有色相）
- 辉光透明度 0.25–0.42；BlurVeil sigma 8；图案 pitch：lines 28 / diagonal 16 / waves 32（amp=pitch×0.16, steps=24）
- 噪点：xorshift32(0x2545F491)，128px grain；壁纸预烘焙软化，上限 2048px

### surfaces.dart（玻璃分层，本项目色值向蓝绿偏移后采用）
| Tier | 浅色 | 深色 | 备注 |
|---|---|---|---|
| chrome | white 0.70, blur 18, saturation 1.3, hairline ink 0.08, rim white 0.85 | smoke 0.72, blur 18, hairline white 0.09 | 真正用 BackdropFilter |
| sheet | 0.82, blur 24, saturation 1.4 | 0.86, blur 24 | 真正用 BackdropFilter |
| card | white 0.62 | white 0.05 | **仅半透明填充，不用 BackdropFilter**（列表性能关键） |
| pill | white 0.55 | white 0.06 | 同上 |

> 性能铁律：**只有 chrome/sheet 两层真模糊**，card/pill 用半透明填充；dsh-Go 用此法撑住长列表。

### agy-go 补充（同代参考）
- `Prism Aurora`：FragmentProgram fragment shader（fBm 极光），**Ticker 节流 ~30fps（34ms）而非 AnimationController**，加载失败回退 Canvas 径向渐变
- `liquid_glass.dart`：shader 走 `ui.ImageFilter.shader` + pushLayer，不用 BackdropFilter widget；7 色散折射参数

## 5. 依赖清单（本项目 pubspec 的选型依据）

- 状态：flutter_riverpod ^3.x ｜ 存储：shared_preferences + flutter_secure_storage + sqlite3 ｜ WebView：webview_flutter ^4.14 ｜ 扫码：mobile_scanner ｜ Markdown：gpt_markdown ｜ 代码高亮：re_highlight ｜ 连接：connectivity_plus ｜ 附件：file_picker/image_picker/share_plus ｜ 加密：cryptography + pointycastle ｜ dsh-Go 的 sherpa_onnx 语音/xterm/Webrtc 模块 Phase 1 不引入（体积/复杂度）

## 6. 功能清单（DSH 适配器覆盖目标）

打断/插话（steer/queue + updateQueue）、过程折叠、交互卡片、分享卡、端到端加密回放、语音输入（Phase 4 可选）、插件/MCP 管理、手机操控（Phase 4 可选）、多 Agent 模型通道、SSH 连接无 DSH 机器（dsh_remote + dartssh2，Phase 1 只做 HTTP carrier，SSH 延后）。

## 7. 不借鉴清单（明确边界）

- 内置 DSH 引擎/PRoot 本机运行时（`runtime/tawcroot`、agent-host）——需求明确"本机模式非 Phase 1 阻塞项"，且体积巨大
- Whale Island 3D / Live2D 宠物 / Tavern / 论坛 / 连接器（飞书钉钉等）——超出统一平台定位
- ohos / Windows / iOS 多端宿主——本项目 Phase 1-4 仅 Android +（可选）iOS 目录预留
