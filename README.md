# ShorekeeperApp · 守岸人

多 Agent 移动端统一平台 —— 数据流 × 海浪主题（Flutter）。

## 定位（v0.4 重构后）

把三类 Agent 平台装进一部手机，UI 只消费统一事件流：

| 平台 | 接入方式 | 状态 |
|---|---|---|
| **DSH**（DeepSeek Harness） | 启动 URL（`http://host:3080/?token=…`）→ cookie 认证 + `/api/remote.mux` 流 | ✅ Phase 1 已通（活体验证） |
| **ZCode** | 配对 URL（V1 `?sid=&hash=&t=` / V2 `/remote/v4?sid=&mid=`）→ 云 relay WSS | 🔜 Phase 2 |
| **Antigravity** | `antigravity.google.com/r/<id>` → Custom Tabs 登录 | 🔜 Phase 3 |

## 仓库布局（dsh-Go 分层）

```
app/                    # Flutter 应用（lib/ 海浪主题 UI + android/ 宿主）
packages/
  shorekeeper_core/     # 统一适配器层：AgentAdapter 接口 / 事件模型 / 凭据保险库抽象
  dsh_client/           # DSH 协议包：token 登录 / Unary RPC / WebSocket 流复用
legacy-android-shell/   # v0.3.x 纯 Java WebView 壳（历史保留，通知基建移植参考）
docs/phase0/            # Phase 0 全部调研交付物（协议基准 / 设计文档）
tooling/                # 构建脚本（Phase 4）
.github/workflows/
  android-release.yml   # APK 构建：workflow_dispatch + v* 标签 → arm64 release APK
```

## 构建与验证

```bash
# 本地（需 Flutter 3.50.3）
cd app && flutter pub get && flutter analyze && flutter test
# 协议冒烟（需活体 DSH）
cd packages/dsh_client && dart run tool/dsh_smoke.dart "http://127.0.0.1:3080/?token=…"
# CI：Actions 页手动触发，或推 v* 标签 → Artifacts 下载 shorekeeper-apk-*-arm64
```

## 硬性设计约束（落实位置）

1. **凭据持久化**：Keystore AES/GCM 加密（`app/lib/vault/secure_vault.dart`），启动静默恢复（`DshAdapter.restoreOnBoot`）
2. **适配器隔离**：UI 只 import `shorekeeper_core`（`AdapterRegistry` / `AgentEvent`），平台 API 零泄漏
3. **URL 认证登录**：不要求 API Key / SSH；DSH=启动 URL、ZCode=配对 URL、AG=Custom Tabs
4. **海浪主题**：`app/lib/theme/`（OceanTokens 色彩体系 + WaveBackdrop 波浪/数据流背景 + 玻璃卡片，chrome/sheet 真模糊、card/pill 半透明的性能铁律）

## 协议知识库

- `docs/phase0/07-dsh-protocol-ground-truth.md` —— DSH 协议源码级+活体验证（含踩坑：dart:io 自动跟随 303 导致的假 401、mux 载荷 `{args:{}}` 信封、throughSeq 游标）
- `docs/phase0/03-zcode-protocol.md` —— ZCode V1/V2 双代协议
- `docs/phase0/05-antigravity-feasibility.md` —— WebView 登录不可行结论与 Custom Tabs 方案
