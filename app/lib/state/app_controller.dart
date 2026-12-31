import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import '../adapters/antigravity_adapter.dart';
import '../adapters/dsh_adapter.dart';
import '../adapters/zcode_adapter.dart';
import '../guard/approval_notify.dart';
import '../guard/guard_controller.dart';
import '../notify/completion_notify.dart';
import '../ui/voice_input.dart';
import '../vault/secure_vault.dart';
import '../vcp/vcp_bridge_client.dart';

/// 应用根控制器 —— 装配保险库、设备元数据册、适配器注册表、守听服务。
class AppController extends ChangeNotifier {
  AppController();

  final SecureCredentialVault vault = SecureCredentialVault();
  late final DeviceMetaStore deviceMeta;
  final AdapterRegistry registry = AdapterRegistry();
  final DshAdapter dsh = DshAdapter();
  final ZcodeAdapter zcode = ZcodeAdapter();
  final AntigravityAdapter antigravity = AntigravityAdapter();
  final GuardController guard = GuardController();

  /// 审批通知栏快捷操作（ApprovalRequestEvent → 系统通知按钮 → 回投适配器）。
  late final ApprovalNotify approvalNotify = ApprovalNotify(registry);

  /// 回复完成提醒（复测 #12）：前台横幅+震动+提示音；后台系统通知。
  /// VCP 后台由原生守听负责，这里只补前台横幅（noteVcpChatEnd）。
  late final CompletionNotify completionNotify = CompletionNotify(
    registry: registry,
    systemNotify: _showReplySystemNotify,
  );

  List<PairedDevice> _devices = [];
  List<AgentSessionSummary> _sessions = [];
  bool _loadingSessions = false;

  /// 全局轻提示（复测 #14 项 1：带平台标注，AppRoot 顶部胶囊展示）。
  ({String text, String platform})? _snackbar;
  String? _bridgeUrlOverride;
  String? _bridgeToken;

  /// VCP 黑海岸桥客户端（legacy WebView 壳的 Flutter 数据面）。
  /// URL/token 在 init 时装配；token 走加密保险库。
  late final VcpBridgeClient vcp = VcpBridgeClient(
    baseUrlProvider: () => bridgeBaseUrl,
    tokenProvider: () => _bridgeToken,
  );

  List<PairedDevice> get devices => _devices;
  List<AgentSessionSummary> get sessions => _sessions;
  bool get loadingSessions => _loadingSessions;

  /// 待展示的全局提示（text + 平台标注）。
  ({String text, String platform})? get snackbar => _snackbar;
  bool get vaultAvailable => true;
  String? get bridgeUrlOverride => _bridgeUrlOverride;

  /// 桥 base URL：设置覆盖优先，否则从 DSH 主机派生（legacy :7777 同主机规则）。
  String? get bridgeBaseUrl {
    final o = _bridgeUrlOverride;
    if (o != null && o.isNotEmpty) {
      // 覆盖值可能是完整 SSE URL（…/api/events），截到 origin
      final u = Uri.tryParse(o);
      if (u != null && u.host.isNotEmpty && u.path.endsWith('/api/events')) {
        return u.origin;
      }
      return o;
    }
    return GuardController.deriveBridgeUrl(_dshBaseUrl)?.replaceFirst(
        RegExp(r'/api/events$'), '');
  }

  /// 桥鉴权 token（skweb.config.json token 非空时需要；加密存储）。
  String? get bridgeToken => _bridgeToken;

  final List<StreamSubscription<AgentEvent>> _eventSubs = [];
  StreamSubscription<GuardEvent>? _guardSub;
  SharedPreferences? _prefs;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _prefs = prefs;
    deviceMeta = DeviceMetaStore(prefs);
    _devices = await deviceMeta.load();
    _bridgeUrlOverride = prefs.getString('guard.bridgeUrlOverride');
    // 桥 token 是凭据 → 加密册（legacy 时代桥 token 为空免鉴权，收紧后手机侧需带）
    _bridgeToken = await vault.readSecret('bridge', 'token');
    await dsh.init(vault, ConsoleAdapterLog());
    registry.register(dsh);
    // 语音二级引擎链（复测 #17 项 1）：设备无 RecognitionService 时，
    // SkVoice 自动落到 DSH 引擎识别（PC 侧 SenseVoice 本地，ROM 解耦）。
    SkVoice.remoteStt = dsh.speechDictate;
    SkVoice.remoteSttAvailable = () => dsh.speechDictateAvailable;
    await zcode.init(vault, ConsoleAdapterLog());
    registry.register(zcode);
    await antigravity.init(vault, ConsoleAdapterLog());
    registry.register(antigravity);
    // 复测 #14 项 1：合并流丢平台语境 → 改按适配器逐一订阅，
    // 审批提示才能带上「DSH：」「ZCode：」平台标注。
    for (final adapter in registry.adapters) {
      final label = switch (adapter.platform) {
        AgentPlatform.dsh => 'DSH',
        AgentPlatform.zcode => 'ZCode',
        AgentPlatform.antigravity => 'AG',
        AgentPlatform.vcp => 'VCP',
      };
      _eventSubs.add(adapter.events.listen((e) {
        if (e is ApprovalRequestEvent) {
          _snackbar = (text: '审批请求：${e.title}', platform: label);
          notifyListeners();
        } else if (e is SessionStateEvent) {
          refreshSessions();
        }
      }));
    }
    // legacy KeepAliveService 迁移：chat-end 事件 → 刷新会话列表 + 回复完成提醒
    _guardSub = guard.events.listen((e) {
      if (e.type == 'chat-end') {
        refreshSessions();
        if (prefs.getBool(_prefReplyNotify) ?? true) {
          completionNotify.noteVcpChatEnd(
              cancelled: e.cancelled);
        }
      }
    });
    // 硬性要求：启动即静默恢复
    await dsh.restoreOnBoot();
    await zcode.restoreOnBoot();
    await antigravity.restoreOnBoot();
    await _maybeStartGuard();
    approvalNotify.start();
    completionNotify
      ..enabled = prefs.getBool(_prefReplyNotify) ?? true
      ..start();
    refreshSessions();
  }

  static const _prefReplyNotify = 'notify.replyCompleted.enabled';

  /// 回复完成提醒总开关（设置页切换；关闭后前台横幅/震动/提示音/后台通知全静默）。
  bool get replyNotifyEnabled => completionNotify.enabled;

  /// 复测 #12 —— 回前台：链路自愈（ZCode relay 半死链路/终态失败重连；
  /// DSH mux 自带退避重连，这里只补一次快速探活入口）。
  void resumeLinks() {
    zcode.resumeLink();
  }

  Future<void> setReplyNotifyEnabled(bool v) async {
    completionNotify.enabled = v;
    await _prefs?.setBool(_prefReplyNotify, v);
    notifyListeners();
  }

  /// 后台系统通知出口（原生 ReplyNotify 通道；host 测试环境无实现时静默）。
  Future<void> _showReplySystemNotify(
      String platform, String title, String body) async {
    try {
      await const MethodChannel('shorekeeper/reply_notify')
          .invokeMethod<void>('show', {
        'platform': platform,
        'title': title,
        'body': body,
      });
    } on MissingPluginException {
      // host 环境（测试）无原生端
    } catch (_) {
      // 通知失败不影响主流程
    }
  }

  /// legacy 守听迁移：DSH 已连接时自动启动 SSE 守听前台服务。
  Future<void> _maybeStartGuard() async {
    if (dsh.status.value.auth != AuthState.authenticated) return;
    final url = GuardController.deriveBridgeUrl(_dshBaseUrl, override: _bridgeUrlOverride);
    if (url != null) await guard.start(url);
  }

  /// DSH 适配器当前 base URL（恢复/登录后写入）。
  String? get _dshBaseUrl => dsh.debugBaseUrl;

  Future<void> refreshSessions() async {
    if (_loadingSessions) return;
    _loadingSessions = true;
    notifyListeners();
    try {
      // 复测 #17 项 5：VCP 不是适配器（黑海岸桥数据面直连）——topics 在这里
      // 并入统一列表。与适配器列表并行取；桥不可达时静默（VCP 行缺失不拖垮
      // 其他平台）。30s TTL：SessionStateEvent 触发的刷新风暴不重复打桥。
      final (adapterSessions, vcpTopics) = await (
        registry.allSessions(),
        _vcpTopicsCached(),
      ).wait;
      _sessions = [...adapterSessions, ...vcpTopics];
    } finally {
      _loadingSessions = false;
      notifyListeners();
    }
  }

  DateTime? _vcpTopicsFetchedAt;
  List<AgentSessionSummary> _vcpTopicRows = const [];

  /// VCP topics → 统一会话行（桥 /api/topics）。topic 无时间戳——
  /// lastActiveAt 用 epoch 沉底（按标题搜索命中为准，不霸占近期排序）。
  Future<List<AgentSessionSummary>> _vcpTopicsCached() async {
    final now = DateTime.now();
    final cached = _vcpTopicsFetchedAt;
    if (cached != null && now.difference(cached) < const Duration(seconds: 30)) {
      return _vcpTopicRows;
    }
    final url = bridgeBaseUrl;
    if (url == null || url.isEmpty) return _vcpTopicRows;
    try {
      final topics = await vcp.fetchTopics();
      _vcpTopicRows = [
        for (final tp in topics.topics)
          if (tp.id.isNotEmpty)
            AgentSessionSummary(
              platform: AgentPlatform.vcp,
              sessionId: tp.id,
              title: tp.name.isEmpty ? '(未命名对话)' : tp.name,
              status: SessionStatus.unknown,
              lastActiveAt: DateTime.fromMillisecondsSinceEpoch(0),
            ),
      ];
      _vcpTopicsFetchedAt = now;
    } catch (_) {
      // 桥不可达/超时：保留上次结果（若有），下次刷新再试。
    }
    return _vcpTopicRows;
  }

  /// DSH 全文检索（统一搜索 sheet 用；引擎 `session/search` ≤20 条，
  /// 命中以会话标题缓存补标题，snippet 进 subtitle）。未连接返回空。
  Future<List<AgentSessionSummary>> searchDshFullText(String query) =>
      dsh.searchFullText(query);

  /// 连接 DSH —— 用户只填接入地址（如 http://100.102.28.66:3081），无需 token。
  Future<AuthResult> connectDsh(String address, {String? label}) async {
    final r = await dsh.connect(address, label: label);
    if (r.ok) {
      await refreshSessions();
      _devices = await deviceMeta.load();
      await _maybeStartGuard();
    }
    notifyListeners();
    return r;
  }

  /// 用已保存的接入地址连接（未保存时用默认网关地址）。
  Future<AuthResult> connectDshStored() async {
    final stored = await dsh.endpoint;
    return connectDsh(stored ?? DshAdapter.defaultEndpoint);
  }

  /// 忘记 DSH 接入地址与凭据。
  Future<void> forgetDsh() async {
    await dsh.forgetEndpoint();
    await guard.stop();
    _sessions = [];
    notifyListeners();
  }

  static const _guardChannel = MethodChannel('shorekeeper/guard');

  /// AG Custom Tabs 启动器（原生 launchCustomTab；平台不可用时明确报错不挂死）。
  Future<AuthResult> _launchCustomTabs(Uri url) async {
    try {
      await _guardChannel.invokeMethod('launchCustomTab', {'url': url.toString()});
      return const AuthResult(true);
    } on MissingPluginException {
      return const AuthResult(false, error: '平台通道不可用（测试/host 环境）');
    } on PlatformException catch (e) {
      return AuthResult(false, error: 'Custom Tabs 打开失败：${e.message ?? e.code}');
    }
  }

  Future<AuthResult> loginZcode(Uri url, {String? label}) async {
    final r = await zcode.loginFromUrl(url, label: label);
    if (r.ok) {
      await refreshSessions();
      _devices = await deviceMeta.load();
    }
    notifyListeners();
    return r;
  }

  /// 注入 z.ai JWT 并重连（OAuth 人工步骤完成后调用）。
  Future<AuthResult> zcodeLoginJwt(String jwt) async {
    final r = await zcode.connectWithJwt(jwt);
    if (r.ok) await refreshSessions();
    notifyListeners();
    return r;
  }

  /// 打开 z.ai 登录页（Custom Tabs；登录后 JWT 在浏览器 localStorage 键
  /// zcodejwttoken —— 用户复制粘贴回 App，docs/phase0/09）。
  Future<void> openZaiLogin() async {
    await _launchCustomTabs(
        Uri.parse('https://chat.z.ai/auth?response_type=code'
            '&client_id=client_P8X5CMWmlaRO9gyO-KSqtg'
            '&redirect_uri=${Uri.encodeComponent('https://zcode.z.ai/web-remote/callback')}'
            '&state=shorekeeper'));
  }

  Future<void> logoutDsh() => forgetDsh();

  Future<void> wipeAllCredentials() async {
    await vault.wipeAll();
    await dsh.logout(wipeCredentials: false);
    await zcode.logout(wipeCredentials: false);
    await antigravity.logout(wipeCredentials: false);
    await guard.stop();
    _devices = [];
    _sessions = [];
    notifyListeners();
  }

  /// 设置页：覆盖守听桥 URL（空 = 回到「同 DSH 主机 :7777」自动派生）。
  Future<void> setBridgeUrlOverride(String? value) async {
    _bridgeUrlOverride = (value?.trim().isEmpty ?? true) ? null : value!.trim();
    await _prefs?.setString('guard.bridgeUrlOverride', _bridgeUrlOverride ?? '');
    await guard.stop();
    await _maybeStartGuard();
    notifyListeners();
  }

  /// 设置页：桥鉴权 token（空 = 清除；密文落保险库 bridge 命名空间）。
  Future<void> setBridgeToken(String? value) async {
    final t = (value?.trim().isEmpty ?? true) ? null : value!.trim();
    _bridgeToken = t;
    if (t == null) {
      await vault.deleteSecret('bridge', 'token');
    } else {
      await vault.writeSecret('bridge', 'token', t);
    }
    notifyListeners();
  }

  void clearSnackbar() {
    _snackbar = null;
    notifyListeners();
  }

  AgentAdapter? adapterFor(AgentPlatform p) => registry.adapterFor(p);

  @override
  void dispose() {
    approvalNotify.stop();
    for (final s in _eventSubs) {
      s.cancel();
    }
    _eventSubs.clear();
    _guardSub?.cancel();
    guard.dispose();
    registry.dispose();
    super.dispose();
  }
}
