import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import '../adapters/antigravity_adapter.dart';
import '../adapters/dsh_adapter.dart';
import '../adapters/zcode_adapter.dart';
import '../guard/guard_controller.dart';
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

  List<PairedDevice> _devices = [];
  List<AgentSessionSummary> _sessions = [];
  bool _loadingSessions = false;
  String? _snackbar;
  String? _bridgeUrlOverride;
  String? _bridgeToken;
  String? _dshLongTermUrl;

  /// VCP 黑海岸桥客户端（legacy WebView 壳的 Flutter 数据面）。
  /// URL/token 在 init 时装配；token 走加密保险库。
  late final VcpBridgeClient vcp = VcpBridgeClient(
    baseUrlProvider: () => bridgeBaseUrl,
    tokenProvider: () => _bridgeToken,
  );

  List<PairedDevice> get devices => _devices;
  List<AgentSessionSummary> get sessions => _sessions;
  bool get loadingSessions => _loadingSessions;
  String? get snackbar => _snackbar;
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

  /// DSH 长期 URL（http://host:port/?token=… 整串加密；重启自动恢复链路的锚点）。
  String? get dshLongTermUrl => _dshLongTermUrl;

  StreamSubscription<AgentEvent>? _eventSub;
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
    _dshLongTermUrl = await vault.readSecret('dsh-longterm', 'url');
    await dsh.init(vault, ConsoleAdapterLog());
    registry.register(dsh);
    await zcode.init(vault, ConsoleAdapterLog());
    registry.register(zcode);
    await antigravity.init(vault, ConsoleAdapterLog());
    registry.register(antigravity);
    // AG 主路径：Custom Tabs 外部浏览器（原生 launchCustomTab 通道）
    antigravity.customTabsLauncher = _launchCustomTabs;
    _eventSub = registry.events.listen((e) {
      if (e is ApprovalRequestEvent) {
        _snackbar = '审批请求：${e.title}';
        notifyListeners();
      } else if (e is SessionStateEvent) {
        refreshSessions();
      }
    });
    // legacy KeepAliveService 迁移：chat-end 事件 → 刷新会话列表
    _guardSub = guard.events.listen((e) {
      if (e.type == 'chat-end') refreshSessions();
    });
    // 硬性要求：启动即静默恢复
    await dsh.restoreOnBoot();
    await zcode.restoreOnBoot();
    await antigravity.restoreOnBoot();
    await _maybeStartGuard();
    refreshSessions();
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
      _sessions = await registry.allSessions();
    } finally {
      _loadingSessions = false;
      notifyListeners();
    }
  }

  Future<AuthResult> loginDsh(Uri url, {String? label}) async {
    final r = await dsh.loginFromUrl(url, label: label);
    if (r.ok) {
      await refreshSessions();
      _devices = await deviceMeta.load();
      await _maybeStartGuard();
    }
    notifyListeners();
    return r;
  }

  /// 设置页：保存/清除 DSH 长期 URL（Tailscale 直连形态，加密持久化）。
  Future<void> setDshLongTermUrl(String? url) async {
    await dsh.setLongTermUrl(url);
    _dshLongTermUrl =
        (url?.trim().isEmpty ?? true) ? null : url!.trim();
    notifyListeners();
  }

  /// 立即用长期 URL 连接 DSH（成功 = 会话列表 + 守听自动拉起）。
  Future<AuthResult> connectDshLongTerm() async {
    final r = await dsh.connectViaLongTermUrl();
    if (r.ok) {
      await refreshSessions();
      _devices = await deviceMeta.load();
      await _maybeStartGuard();
    }
    notifyListeners();
    return r;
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

  Future<AuthResult> loginAntigravity(Uri url, {String? label}) async {
    final r = await antigravity.loginFromUrl(url, label: label);
    if (r.ok) {
      _devices = await deviceMeta.load();
    }
    notifyListeners();
    return r;
  }

  Future<void> logoutDsh() async {
    await dsh.logout(wipeCredentials: true);
    await dsh.setLongTermUrl(null);
    _dshLongTermUrl = null;
    await guard.stop();
    _sessions = [];
    notifyListeners();
  }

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
    _eventSub?.cancel();
    _guardSub?.cancel();
    guard.dispose();
    registry.dispose();
    super.dispose();
  }
}
