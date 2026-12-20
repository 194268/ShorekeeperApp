# ShorekeeperApp · 守岸人

多 Agent 移动端统一平台 —— 暗色科技蓝 × 海浪/数据流动效（Flutter）。

首页是「时空交汇处」：三颗可滑动的立体星球（DSH / ZCode / Antigravity）+ 守岸人 VCP 入口 + Tailscale 跳转。每个平台有独立视觉与交互骨架（侧边栏只放对话，返航按钮回交汇处）。

## 三平台（v0.5）

| 平台 | 吉祥物 | 配色 | 接入方式 | 状态 |
|---|---|---|---|---|
| **DSH**（DeepSeek Harness） | 蓝色大肥鱼（DeepSeek 娘） | 宝蓝 | 只填 dshgo 接入地址（如 `http://100.102.28.66:3081`），网关自动鉴权，无需 token | ✅ 会话/流式/工具卡/过程折叠/插话打断/审批/问答/队列/模型切换/上传/语音/插件/分享卡 |
| **ZCode** | 黑猫狐狸娘（GLM 娘） | 墨黑白 | 配对 URL（V1/V2）或 z.ai JWT；OAuth 端点已活体验证 | ✅ 协议栈全通（relay→rpc-frame→IPC→Conversation V4），V4 行模型直渲 |
| **Antigravity** | 哈基米（Gemini 娘） | 星空紫蓝 | instance URL 配对 + Custom Tabs 授权 | ✅ 探针状态机/Custom Tabs；信令协议受网络阻塞，接口已留 |

守岸人本体（VCP 交流 + GLM 油表 + SSE 守听）按最初始 VCP 视觉（深海蓝 `#03101f` / 青 `#4fd8ff`）还原。

## 仓库布局（dsh-Go 分层）

```
app/                    # Flutter 应用（lib/ 科技蓝主题 + platform/ 三平台 Shell + android/ 宿主）
packages/
  shorekeeper_core/     # 统一适配器层：AgentAdapter 接口 / 事件模型 / 凭据保险库抽象
  dsh_client/           # DSH 协议包：网关自动鉴权 / Unary RPC / mux 流复用 / parity 对齐层
  zcode_client/         # ZCode 协议栈：OAuth / relay V2 / rpc-frame / IPC / Conversation V4
legacy-android-shell/   # v0.3.x 纯 Java WebView 壳（历史保留，通知基建移植参考）
docs/phase0/            # 调研交付物（协议基准 / dsh-go 对齐 / zcoderemote 与吉祥物规格）
.github/workflows/
  android-release.yml   # APK 构建：workflow_dispatch + v* 标签 → arm64 release APK
```

## 构建与验证

```bash
# 本地（需 Flutter 3.50.3）
cd app && flutter pub get && flutter analyze && flutter test
# 协议冒烟（需活体 DSH；网关地址免 token）
cd packages/dsh_client && dart run tool/dsh_smoke.dart http://100.102.28.66:3081
# CI：Actions 页手动触发，或推 v* 标签 → Artifacts 下载 shorekeeper-apk-*-arm64
```

## 硬性设计约束（落实位置）

1. **凭据持久化**：Keystore AES/GCM 加密（`app/lib/vault/secure_vault.dart`），启动静默恢复（各适配器 `restoreOnBoot`）
2. **适配器隔离**：UI 只 import `shorekeeper_core`（`AdapterRegistry` / `AgentEvent`），平台 API 零泄漏
3. **URL 认证登录**：不要求 API Key / SSH；DSH=纯接入地址（token 由网关消化）、ZCode=配对 URL/JWT、AG=Custom Tabs
4. **主题**：`app/lib/design/`（Tech 暗色科技蓝 + PlatformSkin 三平台皮肤 + TechBackground 动态背景 + TapRippleScope 涟漪/火花 + 各平台转场）；吉祥物为 CustomPainter 矢量 Q 版娘（`app/lib/ui/mascots.dart`）
5. **首页**：`SelectorPage` 时空交汇处 —— 绝不做 URL 输入框（smoke_test 断言）

## 协议知识库

- `docs/phase0/07-dsh-protocol-ground-truth.md` —— DSH 协议源码级+活体验证（含踩坑：dart:io 自动跟随 303 导致的假 401、mux 载荷 `{args:{}}` 信封、throughSeq 游标）
- `docs/phase0/10-dsh-go-parity.md` —— dsh-go 功能逐项对齐（144 端点目录 + 参数形状源码级修正）
- `docs/phase0/08/09` —— ZCode Conversation V4 服务端 schema / z.ai OAuth 全链路
- `docs/phase0/11-zcoderemote-and-mascots.md` —— zcoderemote 登录点/功能调研 + 三平台吉祥物重绘规格
- `docs/phase0/05-antigravity-feasibility.md` —— WebView 登录不可行结论与 Custom Tabs 方案
