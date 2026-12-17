# Phase 0 · 交付物 4+5 — AgentAdapter 接口定义与凭据持久化设计

> 交付物 4 = Dart 抽象类 + AuthState + 凭据持久化接口；交付物 5 = ZCode URL 认证最小可行方案
> 落地位置：`packages/shorekeeper_core/`（Phase 1 建）

## 1. 统一事件流模型（UI 层唯一消费面）

```dart
/// 三平台统一事件 —— UI 只认这个密封类，绝不 import 任何平台协议细节。
sealed class AgentEvent {
  final String sessionId;
  AgentEvent(this.sessionId);
}

/// 文本增量（assistant 正文流）
class TextDelta extends AgentEvent { final String delta; TextDelta(super.s, this.delta); }
/// 思考增量（reasoning 流，可独立渲染为“涟漪”区）
class ThinkingDelta extends AgentEvent { final String delta; ThinkingDelta(super.s, this.delta); }
/// 工具调用生命周期
class ToolCallEvent extends AgentEvent {
  final String callId; final String toolName; final ToolPhase phase; // started|delta|done|error
  final String? summary;      // 聚合摘要（执行卡片折叠态）
  final String? rawOutput;    // 可展开原始输出
  final String? childSessionId; // 子智能体入口
  ToolCallEvent(super.s, {required this.callId, required this.toolName, required this.phase,
    this.summary, this.rawOutput, this.childSessionId});
}
/// 审批请求（permission_request / elicitation_request / DSH ApprovalRequestedEvent）
class ApprovalRequestEvent extends AgentEvent {
  final String requestId; final String title; final String body;
  final ApprovalRisk risk;                       // low|medium|high → 卡片色带深浅
  final List<ApprovalOption> options;            // allowOnce/allowAlways/deny/custom…
  ApprovalRequestEvent(super.s, {required this.requestId, required this.title,
    required this.body, required this.risk, required this.options});
}
/// 会话/连接状态变更
class SessionStateEvent extends AgentEvent {
  final SessionStatus status; // running|waitingApproval|completed|error|cancelled
  final String? title; final DateTime? lastActiveAt;
  SessionStateEvent(super.s, {required this.status, this.title, this.lastActiveAt});
}
/// 错误与用量
class AgentErrorEvent extends AgentEvent { final String message; final bool fatal; AgentErrorEvent(super.s, this.message, {this.fatal=false}); }
class UsageEvent extends AgentEvent { final int? contextUsed; final int? contextMax; UsageEvent(super.s, {this.contextUsed, this.contextMax}); }
```

## 2. AgentAdapter 抽象类

```dart
enum AgentPlatform { dsh, zcode, antigravity }
enum AuthState  { unauthenticated, authenticating, authenticated, expired, failed }
enum LinkState  { disconnected, connecting, connected, reconnecting }

class AdapterStatus {
  final AuthState auth; final LinkState link; final String? detail; // 人类可读细节
  final DateTime? lastConnectedAt;
}

abstract class AgentAdapter {
  AgentPlatform get platform;

  /// 状态：UI 连接状态面板直接消费
  ValueListenable<AdapterStatus> get status;

  /// 统一事件流（多会话合并，事件自带 sessionId）
  Stream<AgentEvent> get events;

  // ---- 生命周期 ----
  Future<void> init(CredentialVault vault, AdapterLog log);
  /// 启动时静默恢复：读加密凭据 → 重连。成功=authenticated，失败=failed 但保留元数据
  Future<void> restoreOnBoot();

  // ---- 认证（硬性要求：URL 认证路径，不要求用户配置 API Key/SSH） ----
  /// ZCode：粘贴/扫码的配对 URL；Antigravity：远控 URL；DSH：`http://host:port/?token=…`
  Future<AuthResult> loginFromUrl(Uri url, {String? label});
  /// Antigravity 专用：Custom Tabs 完成登录后回调注入
  Future<AuthResult> completeExternalLogin(Map<String, String> callbackParams);
  Future<void> logout({bool wipeCredentials = true}); // wipe=true 删除保险库内本平台全部密文

  // ---- 会话 ----
  Future<List<AgentSessionSummary>> listSessions();
  Future<void> openSession(String sessionId);          // 触发订阅，事件流入 events
  Future<void> sendMessage(String sessionId, String text, {List<PendingAttachment>? attachments});
  Future<void> queueMessage(String sessionId, String text);        // ZCode 消息排队
  Future<void> interrupt(String sessionId);
  Future<void> respondApproval(String requestId, ApprovalOption decision);
  Future<void> switchModel(String sessionId, {String? provider, String? model, String? thought});
  Future<void> closeSession(String sessionId);

  // ---- 设备（ZCode 多设备） ----
  Future<List<PairedDevice>> listDevices();
  Future<void> switchDevice(String deviceId);          // 切换=自动加载对应加密凭据
  Future<void> forgetDevice(String deviceId);

  Future<void> dispose();
}

class AuthResult { final bool ok; final String? error; final PairedDevice? device; }
class ApprovalOption { final String optionId; final String label; final ApprovalKind kind; }
enum ApprovalKind { allowOnce, allowAlways, deny, custom, freeText }
enum ApprovalRisk { low, medium, high }   // 映射规则见交付物 6 审批卡片
```

**适配器注册表**（`AdapterRegistry`）：持三适配器实例、聚合 `status` 列表与跨平台会话合并流、提供按平台筛选。UI 严禁 `import` 各 client 包——只 import `shorekeeper_core`。

## 3. CredentialVault 凭据保险库（硬性：加密存储 + 自动恢复）

```dart
abstract class CredentialVault {
  /// 按 platform+deviceId 隔离的命名空间；value 为平台敏感凭据（ZCode url 整串 / DSH token / AG cookie）
  Future<void> writeSecret(String namespace, String key, String plaintext);
  Future<String?> readSecret(String namespace, String key);
  Future<void> deleteSecret(String namespace, String key);
  Future<void> wipeAll();                              // 「清除所有凭据」入口
  Future<bool> get available;                          // Keystore 可用性
}

/// 元数据（非敏感）走明文 shared_preferences：设备别名、最后活跃时间、会话快照标题
/// 敏感值走 secure storage。两册分离，保元数据在凭据被清后仍可展示“请重新登录”的设备列表。
```

**Android 实现**：`flutter_secure_storage`（底层 Android Keystore AES/GCM，密文格式与 Zemote 同款 `enc:base64url(IV+ciphertext)` 思路一致，v11 自带 StrongBox 探测）。iOS 实现走 Keychain（同名 API 自动映射）。**禁止降级为明文**：`available==false` 时登录入口直接禁用并提示。

**自动恢复流程（restoreOnBoot）**：
```
App 启动 → 读明文元数据（设备列表/最后平台） → 逐平台读密文凭据
  → DSH:   token cookie 试 GET /?token=…（401=expired）
  → ZCode: 取设备 URL → 重放 V1 challenge 或 V2 token 流程（KICKED=失效）
  → AG:    cookie 试载 antigravity.google.com（401/重定向到登录=expired）
→ 全成功：直接进统一会话列表；部分失败：进主页+失败平台标“待重连”，保留设备元数据
```

## 4. ZCode URL 认证最小可行方案（交付物 5）

### 4.1 凭据是什么、存哪里
| URL 形态 | 提取的凭据 | 存储位置（namespace: `zcode/<deviceId>`） |
|---|---|---|
| V1 `https://host:port/?sid=X&hash=Y&t=Z` | `host:port`、`sid`、`hash`、`t` | secure: `url`(整串密文)；明文元数据：host、label、addedAt |
| V2 `/remote/v4?app_version=&sid=&mid=&name=` | `sid`、`mid`、`name`、站点域名 | secure: `sid`+`mid` 密文；token 每次连接现取现用（60s 一次性，**不落盘**） |

### 4.2 最小流程（Phase 2 实现）
```
扫码/粘贴 → parse（双格式兼容，拒绝无 sid）→ [首次] 弹label命名 → 写保险库
  → 立即尝试连接：V1=wss://host/ws + HMAC proof；V2=POST token→wss://zcode.z.ai/api/v1/remote/ws2 + auth_init
  → pair_status=matched → 拉取 workspace-list → 订阅 sessions-index → 会话列表出现
重启恢复 → 读密文 url/sid → 直接走“立即尝试连接”（无需用户交互）
URL 失效（KICKED/401/auth-required）→ 状态面板标“凭据失效”，提示在桌面端重新生成二维码；旧设备条目保留可删除
```
多设备：每台设备独立 namespace，切换设备 = 断开当前 + 读另一 namespace 密文重连（凭据互不触碰明文）。

### 4.3 安全边界
- sid+hash 泄露=完全授权（Zemote README 同款警告）→ 密文存储 + 导出功能不提供
- V2 一次性 token 60s 有效，天然短命，不缓存
- 所有 WSS 强制 TLS；V1 对 Tailscale 内网 host 允许 ws（明文开关仅限私网段）
