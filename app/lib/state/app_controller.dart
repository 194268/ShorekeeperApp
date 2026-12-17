import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import '../adapters/dsh_adapter.dart';
import '../vault/secure_vault.dart';

/// 应用根控制器 —— 装配保险库、设备元数据册、适配器注册表。
class AppController extends ChangeNotifier {
  AppController();

  final SecureCredentialVault vault = SecureCredentialVault();
  late final DeviceMetaStore deviceMeta;
  final AdapterRegistry registry = AdapterRegistry();
  final DshAdapter dsh = DshAdapter();

  List<PairedDevice> _devices = [];
  List<AgentSessionSummary> _sessions = [];
  bool _loadingSessions = false;
  String? _snackbar;

  List<PairedDevice> get devices => _devices;
  List<AgentSessionSummary> get sessions => _sessions;
  bool get loadingSessions => _loadingSessions;
  String? get snackbar => _snackbar;
  bool get vaultAvailable => true;

  StreamSubscription<AgentEvent>? _eventSub;

  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    deviceMeta = DeviceMetaStore(prefs);
    _devices = await deviceMeta.load();
    await dsh.init(vault, ConsoleAdapterLog());
    registry.register(dsh);
    _eventSub = registry.events.listen((e) {
      if (e is ApprovalRequestEvent) {
        _snackbar = '审批请求：${e.title}';
        notifyListeners();
      } else if (e is SessionStateEvent) {
        refreshSessions();
      }
    });
    // 硬性要求：启动即静默恢复
    await dsh.restoreOnBoot();
    refreshSessions();
  }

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
    }
    notifyListeners();
    return r;
  }

  Future<void> logoutDsh() async {
    await dsh.logout(wipeCredentials: true);
    _sessions = [];
    notifyListeners();
  }

  Future<void> wipeAllCredentials() async {
    await vault.wipeAll();
    await dsh.logout(wipeCredentials: false);
    _devices = [];
    _sessions = [];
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
    registry.dispose();
    super.dispose();
  }
}
