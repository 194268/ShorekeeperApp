import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';
import 'package:zcode_client/zcode_client.dart';

import '../../adapters/zcode_adapter.dart';
import '../../adapters/zcode_v4_state.dart';
import '../../design/effects.dart';
import '../../design/flow_border.dart';
import '../../design/tech_background.dart';
import '../../design/tech_theme.dart';
import '../../state/app_controller.dart';
import '../mascot_media.dart';
import '../mascots.dart';
import '../portal_button.dart';
import '../toast.dart';
import '../voice_input.dart';

/// 复测 #15 项 2：底部快捷能力入口（对照桌面端 composer 下方的快捷卡）。
/// 点按 = 模板填入输入框（用户补充后发送）；闲时任务直接开任务面板。
const List<(String, String, IconData)> _quickCapabilities = [
  ('周报总结', '总结本周的工作：翻看本周会话与改动，写一份周报（分「本周完成 / 数据要点 / 下周计划」三节，中文，300 字内）', Icons.assessment_outlined),
  ('报错修复', '排查并修复当前工作区里的报错：先复现、定位根因、给出最小修复，并说明验证方式', Icons.bug_report_outlined),
  ('PPT 制作', '根据我的要求制作一份 PPT 大纲（页数、每页标题与要点、建议配图），输出 markdown', Icons.slideshow_outlined),
];

/// workspace-config 未同步时的兜底命令表（面板内会明示来源）。
const List<({String name, String desc})> _fallbackCommands = [
  (name: 'compact', desc: '压缩上下文'),
  (name: 'model', desc: '切换模型'),
  (name: 'review', desc: '审查当前改动'),
];

/// ZCode 平台 Shell —— 「黑猫狐狸娘」GLM 娘的墨黑领域。
///
/// 视觉：墨黑白三色（ZInk 体系），白为光、天蓝作唯一点缀、零彩色污染。
/// 交互骨架对齐 DSH（复测 #4）：会话放左侧抽屉（侧边栏只放对话，≡ 开启），
/// 返航走 [PortalButton]。
/// 功能参考 zcoderemote（docs/phase0/11）：配对 / JWT 登录 / 设备管理 /
/// 会话列表 / V4 流式行 / 工具卡 / 审批与提问 / 队列 / 模型与思考等级 /
/// 子智能体 / 后台任务。
class ZcodeShell extends StatefulWidget {
  const ZcodeShell({super.key, required this.controller, this.initialSession});

  final AppController controller;

  /// 统一搜索深链：登录态可用时直接打开的会话 id。
  final String? initialSession;

  @override
  State<ZcodeShell> createState() => _ZcodeShellState();
}

class _ZcodeShellState extends State<ZcodeShell> {
  ZcodeAdapter get zc => widget.controller.zcode;
  StreamSubscription<AgentEvent>? _sub;
  final _scaffold = GlobalKey<ScaffoldState>();

  String? _active; // 当前打开的 V4 会话

  /// 复测 #15 项 1a：最近一次看到的工作区 key——变了 = 用户切换了工作区，
  /// 旧会话 id 属于旧工作区 → 回空对话视图（防「切了工作区还停在旧会话」）。
  String? _lastWsKey;

  @override
  void initState() {
    super.initState();
    _active = widget.initialSession;
    if (_active != null) zc.openSession(_active!);
    _sub = zc.events.listen((e) {
      if (!mounted) return;
      // 复测 #12：会话打开/订阅失败不再静默（「点会话没反应」的直接来源）。
      // 复测 #14 项 1：只对**当前打开的会话**弹（旧条件 `_active == null`
      // 也放行——空对话视图里任何后台会话的报错都会误弹「错误提示」）。
      // 提示带平台标注且可点按：点按直达出错的会话。
      if (e is AgentErrorEvent && e.sessionId == _active) {
        _toast(e.message,
            error: true,
            onTap: e.sessionId.isNotEmpty && e.sessionId != _active
                ? () {
                    setState(() => _active = e.sessionId);
                    zc.openSession(e.sessionId);
                  }
                : null);
        return;
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  /// 复测 #14 项 1：统一轻提示（顶部小胶囊、带「ZCode：」平台标注、
  /// 点按可跳转；替换旧的浮动 SnackBar——长文案曾折成多行占掉半屏）。
  void _toast(String msg, {bool error = false, VoidCallback? onTap}) {
    if (!mounted) return;
    SkToast.show(context, platform: 'ZCode', message: msg, error: error, onTap: onTap);
  }

  @override
  Widget build(BuildContext context) {
    return TechBackground(
      skin: PlatformSkin.zcode,
      // 复测 #3：墨轨/字符流细节层加强后同步提强度（0.42→0.58）。
      intensity: 0.58,
      child: Scaffold(
        key: _scaffold,
        backgroundColor: Colors.transparent,
        // 复测 #4：会话切换从「顶部墨轨」改为 DSH 同款左侧抽屉（侧边栏只放
        // 对话）。边缘开拖手势与左缘滑动返回冲突，同 DSH 一律禁用、用 ≡ 开。
        drawerEnableOpenDragGesture: false,
        drawer: _ZcodeSidebar(
          controller: widget.controller,
          active: _active,
          onOpen: (id) {
            setState(() => _active = id);
            zc.openSession(id);
          },
          onNew: () => setState(() => _active = null),
          onToast: _toast,
        ),
        appBar: _chrome(),
        body: TechFlowClock(
        child: AnimatedBuilder(
          animation: zc,
          builder: (context, _) {
            // 工作区切换检测（含桥重建后的 key 变化）：旧会话回空对话
            final wsKey = zc.activeWorkspaceKey;
            if (_lastWsKey != null &&
                wsKey != null &&
                wsKey != _lastWsKey &&
                _active != null) {
              _active = null;
            }
            if (wsKey != null) _lastWsKey = wsKey;
            return ValueListenableBuilder(
              valueListenable: zc.status,
              builder: (context, status, _) {
                final logged =
                    status.auth == AuthState.authenticated || zc.hasJwt;
                if (!logged) {
                  return _LoginView(controller: widget.controller, onToast: _toast);
                }
                return _WorkspaceView(
                  controller: widget.controller,
                  onToast: _toast,
                  active: _active,
                  setActive: (s) => setState(() => _active = s),
                );
              },
            );
          },
        ),
        ),
      ),
    );
  }

  PreferredSizeWidget _chrome() {
    return PreferredSize(
      preferredSize: const Size.fromHeight(56),
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xD908090A), Color(0x9908090A)],
          ),
          border: Border(bottom: BorderSide(color: Color(0x22FFFFFF), width: 0.6)),
        ),
        child: SafeArea(
          bottom: false,
          child: SizedBox(
            height: 52,
            child: Row(
              children: [
                const SizedBox(width: 6),
                // 复测 #4：会话侧边栏入口（DSH 同款 ≡，墨轨已移除）
                BouncyPress(
                  scale: 0.9,
                  onTap: () => _scaffold.currentState?.openDrawer(),
                  child: const Padding(
                    padding: EdgeInsets.all(10),
                    child: Icon(Icons.menu_rounded, color: Colors.white70, size: 22),
                  ),
                ),
                const SizedBox(width: 4),
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.06),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.35), width: 1),
                  ),
                  child: MascotMedia(mascot: Mascot.catfox, size: 34, headOnly: true),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('ZCode', style: TextStyle(
                          color: Color(0xFFF2F2F3), fontSize: 17, fontWeight: FontWeight.w800,
                          letterSpacing: 0.5)),
                      ValueListenableBuilder(
                        valueListenable: zc.status,
                        builder: (context, s, _) => Text(
                          s.link == LinkState.connected ? '墨狐在线 · ${s.detail ?? '远控已接' }' : '墨狐守夜中 · ${s.detail ?? '未连接'}',
                          maxLines: 1,
                          style: const TextStyle(color: Tech.inkDim, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                ),
                const PortalButton(color: Colors.white70),
                const SizedBox(width: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 登录视图：配对 URL / z.ai JWT / OAuth 引导
// ═══════════════════════════════════════════════════════════════════════════

class _LoginView extends StatefulWidget {
  const _LoginView({required this.controller, required this.onToast});

  final AppController controller;
  final void Function(String) onToast;

  @override
  State<_LoginView> createState() => _LoginViewState();
}

class _LoginViewState extends State<_LoginView> {
  final _url = TextEditingController();
  final _jwt = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _url.dispose();
    _jwt.dispose();
    super.dispose();
  }

  Future<void> _loginUrl() async {
    final t = _url.text.trim();
    if (t.isEmpty) return;
    final uri = Uri.tryParse(t);
    if (uri == null) return widget.onToast('URL 无法解析');
    setState(() => _busy = true);
    final r = await widget.controller.loginZcode(uri);
    setState(() => _busy = false);
    widget.onToast(r.ok ? '配对成功' : '配对失败：${r.error ?? '?'}');
  }

  Future<void> _loginJwt() async {
    final t = _jwt.text.trim();
    if (t.isEmpty) return;
    setState(() => _busy = true);
    final r = await widget.controller.zcodeLoginJwt(t);
    setState(() => _busy = false);
    widget.onToast(r.ok ? 'JWT 已注入并重连' : 'JWT 连接失败：${r.error ?? '?'}');
  }

  @override
  Widget build(BuildContext context) {
    const skin = PlatformSkin.zcode;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(26),
        child: Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            color: Colors.white.withValues(alpha: 0.035),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: 118,
                height: 118,
                // 复测 #2：登录档与 DSH 同规格——圆角矩形原画幅（contain+zoom
                // 统一管线在 MascotMedia 内），不再圆形裁切。
                child: MascotMedia(mascot: Mascot.catfox, size: 118, circle: false),
              ),
              const SizedBox(height: 8),
              const Center(
                child: Text('ZCode · 黑猫狐狸娘',
                    style: TextStyle(color: Color(0xFFF2F2F3), fontSize: 19, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(height: 4),
              const Center(
                child: Text('墨黑为底，白狐守夜 —— 远程操控桌面端 ZCode',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Tech.inkDim, fontSize: 12)),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _url,
                keyboardType: TextInputType.url,
                style: const TextStyle(color: Tech.ink, fontSize: 13),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.qr_code_rounded, size: 19),
                  hintText: '粘贴远控配对 URL（/remote/v4?sid=…）',
                ),
              ),
              const SizedBox(height: 8),
              GlowButton(
                label: _busy ? '配对中…' : '配对',
                icon: Icons.link_rounded,
                color: Colors.white,
                expand: true,
                busy: _busy,
                onPressed: _loginUrl,
              ),
              const Divider(height: 26, color: Color(0x22FFFFFF)),
              const Text('或用 z.ai JWT（浏览器登录 z.ai 后取 localStorage 键 zcodejwttoken）',
                  style: TextStyle(color: Tech.inkFaint, fontSize: 11, height: 1.4)),
              const SizedBox(height: 8),
              TextField(
                controller: _jwt,
                obscureText: true,
                style: const TextStyle(color: Tech.ink, fontSize: 12.5),
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.key_rounded, size: 19),
                  hintText: 'eyJhbGciOi…',
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: GlowButton(
                      label: '注入 JWT',
                      icon: Icons.login_rounded,
                      color: skin.accent,
                      outlined: true,
                      onPressed: _loginJwt,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: GlowButton(
                      label: '打开 z.ai 登录',
                      icon: Icons.open_in_new_rounded,
                      color: Colors.white,
                      outlined: true,
                      onPressed: () => widget.controller.openZaiLogin(),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 工作区视图：对话流（会话切换在左侧抽屉 _ZcodeSidebar，复测 #4）
// ═══════════════════════════════════════════════════════════════════════════

class _WorkspaceView extends StatelessWidget {
  const _WorkspaceView({
    required this.controller,
    required this.onToast,
    required this.active,
    required this.setActive,
  });

  final AppController controller;
  final void Function(String) onToast;
  final String? active;
  final ValueChanged<String?> setActive;

  ZcodeAdapter get zc => controller.zcode;

  @override
  Widget build(BuildContext context) {
    return active == null
        ? _EmptyChat(zc: zc, onToast: onToast, setActive: setActive)
        : _V4ChatView(
            controller: controller,
            sessionId: active!,
            onToast: onToast,
          );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 会话侧边栏（复测 #4）：DSH 同款左侧抽屉——侧边栏只放对话（搜索 / 新建 /
// 重命名 / 删除），原墨轨右端的工具入口（诊断/任务/额度/子智能体/设备）
// 收进底部工具行。
// ═══════════════════════════════════════════════════════════════════════════

class _ZcodeSidebar extends StatefulWidget {
  const _ZcodeSidebar({
    required this.controller,
    required this.active,
    required this.onOpen,
    required this.onNew,
    required this.onToast,
  });

  final AppController controller;
  final String? active;
  final ValueChanged<String> onOpen;
  final VoidCallback onNew;
  final void Function(String) onToast;

  @override
  State<_ZcodeSidebar> createState() => _ZcodeSidebarState();
}

class _ZcodeSidebarState extends State<_ZcodeSidebar> {
  String _query = '';

  /// 复测 #15 项 1a：归档会话开关（默认关——对齐桌面默认视图，但归档
  /// 会话手机上找得回来了，不再「永远消失」）。
  bool _showArchived = false;

  ZcodeAdapter get zc => widget.controller.zcode;

  @override
  Widget build(BuildContext context) {
    return Drawer(
      backgroundColor: const Color(0xF60A0B0D),
      shape: const Border(
        right: BorderSide(color: Color(0x22FFFFFF), width: 0.8),
      ),
      child: SafeArea(
        child: Column(
          children: [
            // 头部：吉祥物 + 标题 + 新建
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
              child: Row(
                children: [
                  const SizedBox.square(
                    dimension: 40,
                    child: MascotMedia(mascot: Mascot.catfox, size: 40, headOnly: true),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text('会话',
                        style: TextStyle(
                            color: Color(0xFFF2F2F3),
                            fontSize: 17,
                            fontWeight: FontWeight.w800)),
                  ),
                  BouncyPress(
                    scale: 0.9,
                    onTap: () {
                      Navigator.pop(context);
                      widget.onNew();
                    },
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(11),
                        gradient: const LinearGradient(
                            colors: [Color(0xFFF2F2F3), Color(0xFFB9BCC4)]),
                      ),
                      child: const Icon(Icons.add_rounded, size: 20, color: Color(0xFF0A0A0B)),
                    ),
                  ),
                ],
              ),
            ),
            // 复测 #15 项 1a/2：工作区选择行（对照桌面左上角工作区选择器）
            // + 归档开关。点工作区行 → 工作区/分支 sheet。
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => _showWorkspaceBranchSheet(
                          context, zc, widget.onToast),
                      child: Container(
                        height: 32,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(10),
                          color: Colors.white.withValues(alpha: 0.04),
                          border: Border.all(
                              color: Colors.white.withValues(alpha: 0.1), width: 0.7),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.folder_outlined,
                                size: 15, color: Tech.inkDim),
                            const SizedBox(width: 7),
                            Expanded(
                              child: AnimatedBuilder(
                                animation: zc,
                                builder: (context, _) {
                                  final ws = zc.activeWorkspace;
                                  final draft = ws != null &&
                                      ZcodeAdapter.isDraftWorkspace(ws);
                                  return Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          ws?['label']?.toString() ??
                                              '选择工作区',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              color: Tech.inkDim, fontSize: 12),
                                        ),
                                      ),
                                      // #18 项 4：草稿工作区明示——旧行为是
                                      // 跟着桌面 active 静默进入 draft 工作区
                                      if (draft) ...[
                                        const SizedBox(width: 5),
                                        Container(
                                          padding: const EdgeInsets
                                              .symmetric(
                                              horizontal: 5, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: Tech.warn
                                                .withValues(alpha: 0.18),
                                            borderRadius:
                                                BorderRadius.circular(5),
                                          ),
                                          child: const Text('草稿',
                                              style: TextStyle(
                                                  color: Tech.warn,
                                                  fontSize: 9.5)),
                                        ),
                                      ],
                                    ],
                                  );
                                },
                              ),
                            ),
                            const Icon(Icons.expand_more_rounded,
                                size: 15, color: Tech.inkFaint),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // 归档开关
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      setState(() => _showArchived = !_showArchived);
                      if (_showArchived) {
                        // 归档行来自 listArchivedTasks——打开开关时补一次刷新
                        widget.controller.refreshSessions();
                      }
                    },
                    child: Container(
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 9),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        color: _showArchived
                            ? const Color(0xFF38BDF8).withValues(alpha: 0.12)
                            : Colors.white.withValues(alpha: 0.04),
                        border: Border.all(
                            color: _showArchived
                                ? const Color(0x6638BDF8)
                                : Colors.white.withValues(alpha: 0.1),
                            width: 0.7),
                      ),
                      child: Row(children: [
                        Icon(
                            _showArchived
                                ? Icons.inventory_2_rounded
                                : Icons.inventory_2_outlined,
                            size: 14,
                            color: _showArchived
                                ? const Color(0xFF38BDF8)
                                : Tech.inkDim),
                        const SizedBox(width: 5),
                        Text('归档',
                            style: TextStyle(
                                color: _showArchived
                                    ? const Color(0xFF38BDF8)
                                    : Tech.inkDim,
                                fontSize: 11.5)),
                      ]),
                    ),
                  ),
                ],
              ),
            ),
            // 搜索（本地标题过滤）
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: TextField(
                style: const TextStyle(color: Tech.ink, fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: '搜索会话…',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.05),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
            ),
            // 列表
            Expanded(
              child: AnimatedBuilder(
                animation: widget.controller,
                builder: (context, _) {
                  final list = widget.controller.sessions
                      .where((s) => s.platform == AgentPlatform.zcode)
                      // 复测 #15 项 1a：归档会话按开关过滤（数据源里已带上标记）
                      .where((s) => _showArchived || !s.archived)
                      .where((s) =>
                          _query.trim().isEmpty ||
                          s.title.toLowerCase().contains(_query.trim().toLowerCase()))
                      .toList()
                    ..sort((a, b) => b.lastActiveAt.compareTo(a.lastActiveAt));
                  if (list.isEmpty) return _emptyPhase(context);
                  return ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    itemCount: list.length,
                    itemBuilder: (context, i) {
                      final s = list[i];
                      return _ZcodeSessionTile(
                        title: s.title.isEmpty ? '未命名' : s.title,
                        active: s.sessionId == widget.active,
                        running: s.running,
                        waiting: s.waitingApproval,
                        lastActiveAt: s.lastActiveAt,
                        onOpen: () {
                          Navigator.pop(context);
                          widget.onOpen(s.sessionId);
                        },
                        onRename: () => _rename(context, s.sessionId, s.title),
                        onDelete: () async {
                          Navigator.pop(context);
                          try {
                            await zc.deleteSession(s.sessionId);
                            widget.onToast('已删除会话');
                          } catch (e) {
                            widget.onToast('删除失败：$e');
                          }
                        },
                      );
                    },
                  );
                },
              ),
            ),
            // 底部：工具行 + 刷新（原墨轨右端入口收拢于此）
            Container(
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: Color(0x1AFFFFFF), width: 0.6)),
              ),
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _RailIcon(icon: Icons.troubleshoot_rounded, tip: '链路诊断',
                      onTap: () => _showLinkDiagnostics(context, zc)),
                  _RailIcon(icon: Icons.schedule_rounded, tip: '定时/闲时任务',
                      onTap: () => _showAutomationSheet(context, zc, widget.onToast)),
                  _RailIcon(icon: Icons.bolt_rounded, tip: '额度/统计',
                      onTap: () => _showUsageSheet(context, zc)),
                  _RailIcon(icon: Icons.account_tree_outlined, tip: '子智能体',
                      onTap: () => _showSubagents(context, widget.active, zc)),
                  _RailIcon(icon: Icons.devices_other_rounded, tip: '设备',
                      onTap: () => _showDevices(context, widget.controller)),
                  _RailIcon(icon: Icons.refresh_rounded, tip: '刷新列表', onTap: _refresh),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _refresh() async {
    await widget.controller.refreshSessions();
    widget.onToast('已刷新');
  }

  /// 空列表：显示引导链实时阶段（而不是误导性的「尚无会话」）。
  Widget _emptyPhase(BuildContext context) {
    return AnimatedBuilder(
      animation: zc,
      builder: (context, _) {
        final label = _linkPhaseLabel(zc);
        final pending = zc.linkPhase != 'ready' &&
            zc.linkPhase != 'failed' &&
            zc.linkPhase != 'idle';
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (pending) ...[
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 1.8, color: Color(0xFF38BDF8)),
                  ),
                  const SizedBox(height: 12),
                ],
                Text(label,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: zc.linkPhase == 'failed' ? Tech.warn : Tech.inkFaint,
                        fontSize: 12.5,
                        height: 1.5)),
                if (_query.trim().isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 6),
                    child: Text('（无匹配标题的会话）',
                        style: TextStyle(color: Tech.inkFaint, fontSize: 11)),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _rename(BuildContext context, String id, String current) async {
    final ctrl = TextEditingController(text: current);
    final t = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名会话'),
        content: TextField(controller: ctrl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('保存')),
        ],
      ),
    );
    if (t == null || t.isEmpty) return;
    try {
      await zc.renameSession(id, t);
      widget.onToast('已重命名');
    } catch (e) {
      widget.onToast('重命名失败：$e');
    }
  }
}

class _ZcodeSessionTile extends StatelessWidget {
  const _ZcodeSessionTile({
    required this.title,
    required this.active,
    required this.running,
    required this.waiting,
    required this.lastActiveAt,
    required this.onOpen,
    required this.onRename,
    required this.onDelete,
  });

  final String title;
  final bool active;
  final bool running;
  final bool waiting;
  final DateTime lastActiveAt;
  final VoidCallback onOpen;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  String get _ago {
    final d = DateTime.now().difference(lastActiveAt);
    if (d.inMinutes < 1) return '刚刚';
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟前';
    if (d.inHours < 24) return '${d.inHours} 小时前';
    return '${d.inDays} 天前';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: active ? Colors.white.withValues(alpha: 0.12) : Colors.transparent,
        border: Border.all(
            color: active ? Colors.white.withValues(alpha: 0.45) : Colors.transparent,
            width: 0.8),
      ),
      child: ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        leading: waiting
            ? const Icon(Icons.notification_important_rounded, size: 17, color: Tech.warn)
            : running
                ? const Icon(Icons.bolt_rounded, size: 17, color: Color(0xFF38BDF8))
                : Icon(
                    Icons.chat_bubble_outline_rounded,
                    size: 16,
                    color: active ? Colors.white70 : Tech.inkFaint,
                  ),
        title: Text(title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                color: active ? const Color(0xFFF2F2F3) : Tech.inkDim,
                fontSize: 13.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500)),
        subtitle: Text(_ago,
            style: const TextStyle(color: Tech.inkFaint, fontSize: 10)),
        onTap: onOpen,
        onLongPress: () => _menu(context),
        trailing: PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert_rounded, size: 15, color: Tech.inkFaint),
          itemBuilder: (ctx) => const [
            PopupMenuItem(value: 'rename', child: Text('重命名')),
            PopupMenuItem(value: 'delete', child: Text('删除会话')),
          ],
          onSelected: (v) => switch (v) {
            'rename' => onRename(),
            'delete' => onDelete(),
            _ => null,
          },
        ),
      ),
    );
  }

  void _menu(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: const Color(0xF60D0E10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.2), width: 0.8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.edit_outlined, size: 18, color: Colors.white70),
                title: const Text('重命名', style: TextStyle(fontSize: 13.5)),
                onTap: () {
                  Navigator.pop(ctx);
                  onRename();
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded, size: 18, color: Tech.bad),
                title: const Text('删除会话', style: TextStyle(fontSize: 13.5)),
                onTap: () {
                  Navigator.pop(ctx);
                  onDelete();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 引导链阶段的用户可读文案（idle / relay / bootstrap / bridge / handshake /
/// ready / failed，见 [ZcodeAdapter.linkPhase]）。
String _linkPhaseLabel(ZcodeAdapter zc) => switch (zc.linkPhase) {
      'bootstrap' => 'relay 已配对 · 正在引导工作区…',
      'bridge' => zc.linkPhaseDetail ?? '正在建立工作区桥…',
      'handshake' => '正在握手会话协议…',
      'relay' => zc.linkPhaseDetail ?? '链路重连中…',
      'failed' => zc.linkPhaseDetail ?? '连接失败',
      'ready' => '已连接 · 桌面端暂无会话，直接发送开始',
      _ => '未连接',
    };

class _RailIcon extends StatelessWidget {
  const _RailIcon({required this.icon, required this.tip, required this.onTap});

  final IconData icon;
  final String tip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 42,
          child: Icon(icon, size: 17, color: Tech.inkDim),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 空对话
// ═══════════════════════════════════════════════════════════════════════════

/// 复测 #0：新建对话必须有输入框——旧实现 `_WorkspaceView.onNew` 把 active
/// 置 null 后渲染本视图，但输入栏只存在于 `_V4ChatView`，结果「新建对话」
/// 等于输入框消失。现在空对话自带输入栏：发送 = createSession（§9.4 ack
/// result 带回新 sessionId）→ 立即订阅并切进去。
class _EmptyChat extends StatefulWidget {
  const _EmptyChat({
    required this.zc,
    required this.onToast,
    required this.setActive,
  });

  final ZcodeAdapter zc;
  final void Function(String) onToast;
  final ValueChanged<String?> setActive;

  @override
  State<_EmptyChat> createState() => _EmptyChatState();
}

class _EmptyChatState extends State<_EmptyChat> {
  final _input = TextEditingController();
  bool _sending = false;

  /// 复测 #15 项 1b：新对话也支持附件（createSession.firstInput.attachments）。
  final List<PendingAttachment> _pendingFiles = [];

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final t = _input.text.trim();
    if ((t.isEmpty && _pendingFiles.isEmpty) || _sending) return;
    setState(() => _sending = true);
    _input.clear();
    final files = List<PendingAttachment>.from(_pendingFiles);
    setState(() => _pendingFiles.clear());
    try {
      // 复测 #15 项 1b：附件随 createSession.firstInput 一步走（桌面同款，
      // 不存在「先建会话再传附件」的两段竞态）。
      final sid = await widget.zc.createSessionWithText(
        t.isEmpty ? '（附件）' : t,
        attachments: files,
      );
      if (!mounted) return;
      if (sid != null) {
        widget.setActive(sid);
      } else {
        // 服务端没回 sessionId：列表刷新后会看到新会话，提示用户
        widget.onToast('已发送——会话创建中，稍后从上方会话条打开');
      }
    } catch (e) {
      if (mounted) {
        widget.onToast('发送失败：$e');
        _input.text = t;
        setState(() => _pendingFiles.addAll(files));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _pickAttachment() async {
    final file = await openFile();
    if (file == null) return;
    if (_pendingFiles.length >= 9) {
      widget.onToast('单条消息最多 9 个附件');
      return;
    }
    try {
      final bytes = await file.readAsBytes();
      setState(() => _pendingFiles.add(PendingAttachment(
          path: file.path, name: file.name, bytes: bytes)));
    } catch (e) {
      widget.onToast('读取文件失败：$e');
    }
  }

  Future<void> _pickCommand() async {
    final live = widget.zc.slashCommands;
    final items = live.isNotEmpty
        ? [for (final c in live) (name: c['name']!, desc: c['description'] ?? '')]
        : _fallbackCommands;
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Container(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.62),
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: const Color(0xF60D0E10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.2), width: 0.8),
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                child: Text(
                    live.isEmpty ? '命令（桌面目录未同步——常用表）' : '命令与能力（桌面目录）',
                    style: const TextStyle(
                        color: Tech.ink, fontSize: 13.5, fontWeight: FontWeight.w600)),
              ),
              for (final c in items)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.terminal_rounded, size: 16, color: Tech.inkDim),
                  title: Text('/${c.name}',
                      style: const TextStyle(color: Tech.ink, fontSize: 12.5)),
                  subtitle: c.desc.isEmpty
                      ? null
                      : Text(c.desc,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5)),
                  onTap: () => Navigator.pop(ctx, c.name),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) {
      _input
        ..text = '/$picked '
        ..selection = TextSelection.collapsed(offset: picked.length + 2);
    }
  }

  /// 复测 #16：失败分类提示收敛进 SkVoice（权限类点按直达系统设置）。
  Future<void> _voice() async {
    await SkVoice.toggle(context, target: _input, platform: 'ZCode');
    if (mounted) setState(() {});
  }

  /// 新对话的快捷能力（与 V4ChatView 同表；闲时任务开面板）。
  Widget _quickChipsRow() {
    Widget entry(String label, IconData icon, VoidCallback onTap) => BouncyPress(
          scale: 0.94,
          onTap: onTap,
          child: Container(
            height: 27,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: Colors.white.withValues(alpha: 0.04),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 0.7),
            ),
            child: Row(children: [
              Icon(icon, size: 13, color: const Color(0xFF38BDF8)),
              const SizedBox(width: 5),
              Text(label, style: const TextStyle(color: Tech.inkDim, fontSize: 11)),
            ]),
          ),
        );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          for (final (label, prompt, icon) in _quickCapabilities)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: entry(label, icon, () {
                _input
                  ..text = prompt
                  ..selection = TextSelection.collapsed(offset: prompt.length);
              }),
            ),
          entry('闲时任务', Icons.nightlight_round,
              () => _showAutomationSheet(context, widget.zc, widget.onToast)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final zc = widget.zc;
    return AnimatedBuilder(
      animation: zc,
      builder: (context, _) {
        final phase = zc.linkPhase;
        final failed = phase == 'failed';
        final pending = phase != 'ready' && phase != 'failed' && phase != 'idle';
        return Column(
          children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // 复测 #2：默认就是大的（136 中央档，与 DSH 同规格）——
                      // 尺寸由 MascotMedia 统一管线保证，点击只切动作帧。
                      SizedBox.square(
                        dimension: 136,
                        child: MascotMedia(mascot: Mascot.catfox, size: 136, circle: false),
                      ),
                      const SizedBox(height: 12),
                      const Text('墨狐已就位', style: TextStyle(color: Color(0xFFF2F2F3), fontSize: 18, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 6),
                      const Text('发送第一条消息即开始新对话',
                          style: TextStyle(color: Tech.inkDim, fontSize: 12.5)),
                      // 引导链未就绪：实时阶段（让「已连接但没会话」一眼看出卡在哪一步）
                      if (pending || failed) ...[
                        const SizedBox(height: 14),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 300),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.04),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                  color: failed
                                      ? Tech.warn.withValues(alpha: 0.45)
                                      : Colors.white.withValues(alpha: 0.1),
                                  width: 0.8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (pending) ...[
                                  const SizedBox(
                                    width: 12,
                                    height: 12,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 1.6, color: Color(0xFF38BDF8)),
                                  ),
                                  const SizedBox(width: 10),
                                ] else ...[
                                  const Icon(Icons.error_outline_rounded,
                                      size: 16, color: Tech.warn),
                                  const SizedBox(width: 8),
                                ],
                                Flexible(
                                  child: Text(
                                    _linkPhaseLabel(zc),
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                        color: failed ? Tech.warn : Tech.inkDim,
                                        fontSize: 12,
                                        height: 1.35),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        const Text('点右上角「链路诊断」查看协议步骤',
                            style: TextStyle(color: Tech.inkFaint, fontSize: 11)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            _InputBarZ(
              controller: _input,
              onSend: _send,
              onQueue: null, // 空对话无排队语义（复测 #12：不再摆死按钮）
              onInterrupt: () {},
              running: false,
              busy: _sending,
              // 复测 #15 项 1b/2：附件 / 命令 / 语音 / 快捷能力
              // （@ 引用需要已打开的会话——空对话不挂，发首条后即可用）
              attachments: _pendingFiles,
              onRemoveAttachment: (i) => setState(() => _pendingFiles.removeAt(i)),
              onPickAttachment: _pickAttachment,
              onPickCommand: _pickCommand,
              onVoice: _voice,
              listening: SkVoice.isListening,
              quickChips: _quickChipsRow(),
            ),
          ],
        );
      },
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// V4 会话视图：行模型直渲（user/assistant/reasoning/toolCall/subagent）
// ═══════════════════════════════════════════════════════════════════════════

class _V4ChatView extends StatefulWidget {
  const _V4ChatView({required this.controller, required this.sessionId, required this.onToast});

  final AppController controller;
  final String sessionId;
  final void Function(String) onToast;

  @override
  State<_V4ChatView> createState() => _V4ChatViewState();
}

class _V4ChatViewState extends State<_V4ChatView> {
  final _scroll = ScrollController();
  final _input = TextEditingController();

  /// 复测 #0：额度条（usage-stats.getEntitlementSnapshot）。
  String? _quotaLine;
  Timer? _quotaTimer;

  /// 复测 #0：添加上下文——引用一条已有消息随下一条消息发送
  /// （§9.3 conversationQuotes）。
  ({String text, String? senderName, DateTime? sentAt})? _quote;

  /// 复测 #15 项 1b：待发送附件（选文件 → chip → 发送时三段式上传后引用）。
  final List<PendingAttachment> _pendingFiles = [];

  ZcodeAdapter get zc => widget.controller.zcode;

  @override
  void initState() {
    super.initState();
    _loadQuota();
    _quotaTimer = Timer.periodic(const Duration(minutes: 5), (_) => _loadQuota());
  }

  @override
  void dispose() {
    _quotaTimer?.cancel();
    _scroll.dispose();
    _input.dispose();
    super.dispose();
  }

  Future<void> _loadQuota() async {
    final (e, err) = await zc.usageEntitlementE();
    if (!mounted) return;
    setState(() {
      // 复测 #15 项 4：RPC 失败与「桌面如实上报无额度」分开呈现——
      // unavailableReason ∈ no_plan|not_configured|unavailable（bundle
      // getSnapshotForRequest 逐字），桌面同状态下也显示为空。
      if (e == null) {
        _quotaLine = '额度查询失败：${err ?? '未知'}（点按重试）';
        return;
      }
      final remaining = e['remaining'];
      if (remaining is! Map) {
        final reason = e['unavailableReason']?.toString() ?? '';
        _quotaLine = switch (reason) {
          'no_plan' => '桌面端账号未订阅编码套餐——没有套餐额度可显示（桌面端同状态）',
          'not_configured' => '桌面端未登录编码套餐或未配置 BigModel Key——桌面端登录后此处可显示',
          'unavailable' => '桌面端用量服务暂不可用——稍后点按重试',
          _ => '额度不可用（桌面端返回：${reason.isEmpty ? '无 remaining 字段' : reason}）',
        };
        return;
      }
      final count = remaining['count'];
      final pct = remaining['percentage'];
      final reset = remaining['nextResetTime'];
      var resetTxt = '';
      if (reset is num && reset > 0) {
        final d = DateTime.fromMillisecondsSinceEpoch(reset.toInt());
        final diff = d.difference(DateTime.now());
        if (!diff.isNegative) {
          resetTxt = ' · 刷新${diff.inHours >= 24 ? '${diff.inDays}天' : '${diff.inHours}h${diff.inMinutes % 60}m'}后';
        }
      }
      _quotaLine = '额度 ${count ?? '?'}'
          '${pct is num ? ' · ${pct.toStringAsFixed(0)}%' : ''}$resetTxt';
    });
  }

  void _scrollBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(_scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
    });
  }

  Future<void> _send() async {
    final t = _input.text.trim();
    if (t.isEmpty && _pendingFiles.isEmpty) return;
    _input.clear();
    final q = _quote;
    final files = List<PendingAttachment>.from(_pendingFiles);
    setState(() {
      _quote = null;
      _pendingFiles.clear();
    });
    try {
      if (q != null) {
        // 引用 + 附件同发：引用走 conversationQuotes，附件走三段式
        if (files.isEmpty) {
          await zc.sendMessageWithQuotes(widget.sessionId, t, [q]);
        } else {
          final refs = [
            for (final f in files) await zc.uploadAttachment(widget.sessionId, f)
          ];
          final envelope = V4Commands.sendTextPayloadWithQuotes(
              t.isEmpty ? '（附件）' : t, [q]);
          envelope['attachments'] = refs;
          await zc.sendRawText(widget.sessionId, envelope);
        }
      } else {
        await zc.sendMessage(widget.sessionId, t, attachments: files);
      }
      _scrollBottom();
    } catch (e) {
      widget.onToast('发送失败：$e');
      _input.text = t;
      if (mounted) setState(() => _pendingFiles.addAll(files));
    }
  }

  /// 复测 #15 项 2：`+` → 选文件（不立即上传——发送时三段式上传，可撤销）。
  Future<void> _pickAttachment() async {
    final file = await openFile();
    if (file == null) return;
    if (_pendingFiles.length >= 9) {
      widget.onToast('单条消息最多 9 个附件');
      return;
    }
    try {
      final bytes = await file.readAsBytes();
      setState(() => _pendingFiles.add(PendingAttachment(
          path: file.path, name: file.name, bytes: bytes)));
    } catch (e) {
      widget.onToast('读取文件失败：$e');
    }
  }

  /// 复测 #15 项 2：`@` → 引用一条已有消息作上下文（与长按菜单同源）。
  Future<void> _pickQuote() async {
    final state = zc.v4StateOf(widget.sessionId);
    final rows = state == null
        ? const <V4Row>[]
        : state.rows.toList()..sort((a, b) => b.rowId.compareTo(a.rowId));
    final picked = await showModalBottomSheet<({String text, String? senderName, DateTime? sentAt})>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Container(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.62),
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: const Color(0xF60D0E10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.2), width: 0.8),
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 6, 16, 8),
                child: Text('添加上下文——引用一条消息',
                    style: TextStyle(color: Tech.ink, fontSize: 13.5, fontWeight: FontWeight.w600)),
              ),
              for (final r in rows)
                if (r.kind == V4RowKind.userInput || r.kind == V4RowKind.assistantText)
                  ListTile(
                    dense: true,
                    leading: Icon(
                        r.kind == V4RowKind.userInput
                            ? Icons.person_outline_rounded
                            : Icons.smart_toy_outlined,
                        size: 16, color: Tech.inkDim),
                    title: Text(
                        (r.inputText?.isNotEmpty == true ? r.inputText! : r.text)
                            .replaceAll(RegExp(r'\s+'), ' '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Tech.inkDim, fontSize: 12.5)),
                    onTap: () {
                      final text =
                          r.inputText?.isNotEmpty == true ? r.inputText! : r.text;
                      Navigator.pop(ctx, (
                        text: text.length > 8000 ? text.substring(0, 8000) : text,
                        senderName: null,
                        sentAt: null,
                      ));
                    },
                  ),
              if (rows.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('会话还没有可引用的消息',
                      style: TextStyle(color: Tech.inkFaint, fontSize: 12)),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() => _quote = picked);
    }
  }

  /// 复测 #15 项 2：`/` → 命令面板（workspace-config.slashCommands 订阅
  /// 投影；订阅不可用时退回常用命令静态表，明示来源）。
  Future<void> _pickCommand() async {
    final live = zc.slashCommands;
    final items = live.isNotEmpty
        ? [for (final c in live) (name: c['name']!, desc: c['description'] ?? '')]
        : _fallbackCommands;
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Container(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.62),
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: const Color(0xF60D0E10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.2), width: 0.8),
          ),
          child: ListView(
            shrinkWrap: true,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                child: Text(
                    live.isEmpty ? '命令（桌面目录未同步——常用表）' : '命令与能力（桌面目录）',
                    style: const TextStyle(
                        color: Tech.ink, fontSize: 13.5, fontWeight: FontWeight.w600)),
              ),
              for (final c in items)
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.terminal_rounded, size: 16, color: Tech.inkDim),
                  title: Text('/${c.name}',
                      style: const TextStyle(color: Tech.ink, fontSize: 12.5)),
                  subtitle: c.desc.isEmpty
                      ? null
                      : Text(c.desc,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5)),
                  onTap: () => Navigator.pop(ctx, c.name),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) {
      _input
        ..text = '/$picked '
        ..selection = TextSelection.collapsed(offset: picked.length + 2);
      FocusScope.of(context).requestFocus();
    }
  }

  /// 复测 #15 项 2：语音输入（共享 SkVoice；结果填输入框不自动发送）。
  /// 复测 #16：失败分类提示收敛进 SkVoice（权限类点按直达系统设置）。
  Future<void> _voice() async {
    await SkVoice.toggle(context, target: _input, platform: 'ZCode');
    if (mounted) setState(() {});
  }

  void _quoteMessage(V4Row r) {
    final text = r.inputText?.isNotEmpty == true ? r.inputText! : r.text;
    if (text.isEmpty) return;
    setState(() => _quote =
        (text: text.length > 8000 ? text.substring(0, 8000) : text, senderName: null, sentAt: null));
    widget.onToast('已引用为上下文——随下一条消息发送');
  }

  @override
  Widget build(BuildContext context) {
    final skin = PlatformSkin.zcode;
    final state = zc.v4StateOf(widget.sessionId);
    final rows = state == null ? const <V4Row>[] : (state.rows.toList()..sort((a, b) => a.rowId.compareTo(b.rowId)));
    final interactions = state?.pendingInteractions ?? const <V4Interaction>[];
    final queue = _queueEntries(state);
    final cfg = zc.sessionConfig(widget.sessionId);
    final mode = cfg?['mode']?.toString() ?? 'build';
    return Column(
      children: [
        // 模型条（点击：模型目录/思考等级/协作模式/跟随模式/压缩上下文）
        InkWell(
          onTap: () => _showModelSheet(context, widget.sessionId, zc, cfg, (m) {
            widget.onToast(m);
            if (mounted) setState(() {});
          }),
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            color: Colors.white.withValues(alpha: 0.03),
            child: Row(
              children: [
                const Icon(Icons.memory_rounded, size: 13, color: Tech.inkDim),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    '${cfg?['model'] ?? '模型'} · 思考:${cfg?['thought'] ?? '?'} · $mode',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Tech.inkDim, fontSize: 11),
                  ),
                ),
                const Spacer(),
                if (state?.control?['phase'] != null)
                  Text('phase: ${state!.control?['phase']}',
                      style: TextStyle(
                          color: state.control?['phase'] == 'running'
                              ? const Color(0xFF38BDF8)
                              : Tech.inkFaint,
                          fontSize: 10.5)),
                const Icon(Icons.expand_more_rounded, size: 15, color: Tech.inkFaint),
              ],
            ),
          ),
        ),
        // 额度条（复测 #0：显示额度）
        if (_quotaLine != null)
          InkWell(
            onTap: _loadQuota,
            child: Container(
              height: 22,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              color: Colors.white.withValues(alpha: 0.02),
              child: Row(
                children: [
                  const Icon(Icons.bolt_rounded, size: 12, color: Color(0xFF38BDF8)),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(_quotaLine!,
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5)),
                  ),
                  const Icon(Icons.refresh_rounded, size: 12, color: Tech.inkFaint),
                ],
              ),
            ),
          ),
        Expanded(
          child: TechScrollFeedback(
            color: skin.accent,
            child: ListView.builder(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            itemCount: rows.length + interactions.length + 1,
            itemBuilder: (context, i) {
              if (i < rows.length) return _row(context, rows[i]);
              if (i < rows.length + interactions.length) {
                return _interaction(context, interactions[i - rows.length]);
              }
              return const SizedBox(height: 10);
            },
          ),
          ),
        ),
        if (queue.isNotEmpty) _QueueStripZ(queue: queue, zc: zc, sessionId: widget.sessionId),
        _InputBarZ(
          controller: _input,
          onSend: _send,
          // 复测 #14 项 2：排队仅运行中出现（空闲排队 = 桌面端永不 drain）。
          onQueue: _running
              ? () async {
                  final t = _input.text.trim();
                  if (t.isEmpty) return;
                  _input.clear();
                  try {
                    await zc.queueMessage(widget.sessionId, t);
                    widget.onToast('已加入队列（当前回合结束后自动发送）');
                  } catch (e) {
                    widget.onToast('排队失败：$e');
                    _input.text = t;
                  }
                }
              : null,
          // 复测 #12：打断失败必须可见（旧实现静默吞掉，按钮像坏的）
          onInterrupt: () async {
            try {
              await zc.interrupt(widget.sessionId);
            } catch (e) {
              widget.onToast('打断失败：$e');
            }
          },
          running: _running,
          // 复测 #15 项 1b/2：附件 / @ 上下文 / / 命令 / 语音
          attachments: _pendingFiles,
          onRemoveAttachment: (i) => setState(() => _pendingFiles.removeAt(i)),
          onPickAttachment: _pickAttachment,
          quoteText: _quote?.text,
          onRemoveQuote: () => setState(() => _quote = null),
          onPickQuote: _pickQuote,
          onPickCommand: _pickCommand,
          onVoice: _voice,
          listening: SkVoice.isListening,
          metaChips: _metaChipsRow(cfg),
          quickChips: _quickChipsRow(),
        ),
      ],
    );
  }

  /// 会话是否运行中（队列按钮可见性与此处同源）。
  bool get _running => zc.v4StateOf(widget.sessionId)?.control?['phase'] == 'running';

  /// 复测 #15 项 2：模型 · 思考 · 权限模式 · 分支 chips 行（对照桌面
  /// composer 上方：模型选择器「GLM-5.4 高」+ 权限模式「完全访问」）。
  Widget _metaChipsRow(Map<String, dynamic>? cfg) {
    final model = cfg?['model']?.toString() ?? '模型';
    final thought = cfg?['thought']?.toString() ?? '';
    final mode = cfg?['mode']?.toString() ?? 'build';
    final fullAccess = mode == 'yolo';
    Widget chip(Widget child, {VoidCallback? onTap, Color? border, Color? fill}) =>
        BouncyPress(
          scale: 0.94,
          onTap: onTap,
          child: Container(
            height: 26,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(13),
              color: fill ?? Colors.white.withValues(alpha: 0.05),
              border: Border.all(
                  color: border ?? Colors.white.withValues(alpha: 0.14), width: 0.7),
            ),
            child: child,
          ),
        );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          chip(Row(children: [
            const Icon(Icons.memory_rounded, size: 12, color: Tech.inkDim),
            const SizedBox(width: 4),
            Text('$model${thought.isEmpty ? '' : ' · $thought'}',
                style: const TextStyle(color: Tech.inkDim, fontSize: 11)),
            const Icon(Icons.expand_more_rounded, size: 13, color: Tech.inkFaint),
          ]), onTap: () => _showModelSheet(context, widget.sessionId, zc, cfg, widget.onToast)),
          const SizedBox(width: 6),
          // 权限/协作模式下拉（橙色 = 完全访问，对照桌面「完全访问」）
          chip(Row(children: [
            Icon(Icons.shield_outlined,
                size: 12, color: fullAccess ? const Color(0xFFFF8A30) : Tech.inkDim),
            const SizedBox(width: 4),
            Text(fullAccess ? '完全访问' : (_modeLabels[mode] ?? mode),
                style: TextStyle(
                    color: fullAccess ? const Color(0xFFFF8A30) : Tech.inkDim,
                    fontSize: 11)),
            const Icon(Icons.expand_more_rounded, size: 13, color: Tech.inkFaint),
          ]),
              border: fullAccess ? const Color(0x66FF8A30) : null,
              fill: fullAccess ? const Color(0x1AFF8A30) : null,
              onTap: () => _pickMode(mode)),
          const SizedBox(width: 6),
          // 分支 / 工作区（git 通道；桌面同款分支下拉的移动位）
          chip(Row(children: [
            const Icon(Icons.account_tree_outlined, size: 12, color: Tech.inkDim),
            const SizedBox(width: 4),
            const Text('分支 / 工作区',
                style: TextStyle(color: Tech.inkDim, fontSize: 11)),
            const Icon(Icons.expand_more_rounded, size: 13, color: Tech.inkFaint),
          ]), onTap: () => _showWorkspaceBranchSheet(context, zc, widget.onToast)),
        ],
      ),
    );
  }

  /// 权限/协作模式选择（switchCollaborationMode；「完全访问」= yolo）。
  Future<void> _pickMode(String current) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: const Color(0xF60D0E10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.2), width: 0.8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 6, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('权限模式',
                      style: TextStyle(
                          color: Tech.ink, fontSize: 13.5, fontWeight: FontWeight.w600)),
                ),
              ),
              for (final m in _collabModes)
                ListTile(
                  dense: true,
                  leading: Icon(
                      m == 'yolo' ? Icons.gpp_bad_outlined : Icons.shield_outlined,
                      size: 16,
                      color: m == 'yolo' ? const Color(0xFFFF8A30) : Tech.inkDim),
                  title: Text(
                      m == 'yolo' ? '完全访问（yolo）' : (_modeLabels[m] ?? m),
                      style: TextStyle(
                          color: m == current
                              ? const Color(0xFF38BDF8)
                              : Colors.white70,
                          fontSize: 12.5)),
                  subtitle: Text(
                      switch (m) {
                        'build' => '按审批规则构建',
                        'edit' => '允许编辑文件',
                        'plan' => '只做规划不执行',
                        'yolo' => '跳过审批——桌面端将不再询问',
                        _ => '守护模式：逐步确认',
                      },
                      style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5)),
                  onTap: () => Navigator.pop(ctx, m),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null || picked == current) return;
    try {
      await zc.switchMode(widget.sessionId, picked);
      widget.onToast('权限模式 → ${picked == 'yolo' ? '完全访问' : (_modeLabels[picked] ?? picked)}');
    } catch (e) {
      widget.onToast('切换失败：$e');
    }
  }

  /// 复测 #15 项 2：底部快捷能力入口（周报总结 / 报错修复 / PPT 制作 /
  /// 闲时任务——对照桌面 composer 下方快捷卡；前三项填入输入框，末项开面板）。
  Widget _quickChipsRow() {
    Widget entry(String label, IconData icon, VoidCallback onTap) => BouncyPress(
          scale: 0.94,
          onTap: onTap,
          child: Container(
            height: 27,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              color: Colors.white.withValues(alpha: 0.04),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 0.7),
            ),
            child: Row(children: [
              Icon(icon, size: 13, color: const Color(0xFF38BDF8)),
              const SizedBox(width: 5),
              Text(label, style: const TextStyle(color: Tech.inkDim, fontSize: 11)),
            ]),
          ),
        );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          for (final (label, prompt, icon) in _quickCapabilities)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: entry(label, icon, () {
                _input
                  ..text = prompt
                  ..selection = TextSelection.collapsed(offset: prompt.length);
              }),
            ),
          entry('闲时任务', Icons.nightlight_round,
              () => _showAutomationSheet(context, zc, widget.onToast)),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> _queueEntries(ZcodeV4SessionState? state) {
    final q = state?.queue;
    final items = q?['items'];
    return items is List ? items.whereType<Map<String, dynamic>>().toList() : const [];
  }

  Widget _row(BuildContext context, V4Row r) {
    const skin = PlatformSkin.zcode;
    if (!r.visible) return const SizedBox.shrink();
    switch (r.kind) {
      case V4RowKind.userInput:
        return _InkBubble(
          text: r.inputText?.isNotEmpty == true ? r.inputText! : r.text,
          onLongPress: () => _messageMenu(context, r),
        );
      case V4RowKind.assistantText:
        return _WhiteBubble(
          text: r.text,
          streaming: r.state == 'streaming',
          onLongPress: () => _messageMenu(context, r),
        );
      case V4RowKind.reasoning:
        return _InkFold(text: r.text, accent: skin.accent, label: '思考');
      case V4RowKind.toolCall:
        return _ToolRowZ(r: r, accent: skin.accent);
      case V4RowKind.subagent:
        return _SubagentRow(r: r, accent: skin.accent);
      case V4RowKind.turnHeader:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Container(width: 18, height: 1, color: Colors.white.withValues(alpha: 0.18)),
              const SizedBox(width: 8),
              Text(_turnLabel(r.state), style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5)),
              const SizedBox(width: 8),
              Expanded(child: Container(height: 1, color: Colors.white.withValues(alpha: 0.08))),
            ],
          ),
        );
      case V4RowKind.artifact:
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.description_outlined, size: 13, color: Tech.inkDim),
              const SizedBox(width: 6),
              Flexible(
                child: Text(r.summaryText ?? r.text,
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Tech.inkDim, fontSize: 11.5)),
              ),
            ],
          ),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  String _turnLabel(String state) => switch (state) {
        'running' => '── 进行中',
        'completedSuccess' => '── 完成',
        'completedInterrupted' => '── 已打断',
        'failed' => '── 失败',
        _ => '──',
      };

  /// 消息长按菜单：复制 / 引用为上下文（复测 #0）/ 重命名与删除会话入口。
  Future<void> _messageMenu(BuildContext context, V4Row r) async {
    final text = r.inputText?.isNotEmpty == true ? r.inputText! : r.text;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Container(
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            color: const Color(0xF60D0E10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.2), width: 0.8),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: Text(
                    text.length > 42 ? '${text.substring(0, 42)}…' : (text.isEmpty ? '（空）' : text),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Tech.inkFaint, fontSize: 11)),
              ),
              _menuTile(ctx, Icons.copy_rounded, '复制', () async {
                await Clipboard.setData(ClipboardData(text: text));
                if (ctx.mounted) Navigator.pop(ctx);
              }),
              _menuTile(ctx, Icons.format_quote_rounded, '引用为上下文', () {
                Navigator.pop(ctx);
                _quoteMessage(r);
              }),
              // #18 项 5：编辑后重发（V4 editUserQuery——桌面回退到该消息
              // 之前按新文本重跑；blocked 时 reasonCode 透传成 toast）
              if (r.kind == V4RowKind.userInput && r.entityId != null)
                _menuTile(
                  ctx,
                  Icons.edit_rounded,
                  r.canEdit == false ? '编辑后重发（桌面标记不可编辑）' : '编辑后重发',
                  r.canEdit == false
                      ? () {}
                      : () {
                          Navigator.pop(ctx);
                          _editAndResend(r);
                        },
                ),
              // #18 项 5：重新回答（V4 retryTurn——对最后一条回复重新生成）
              if (r.kind == V4RowKind.assistantText && r.entityId != null)
                _menuTile(
                  ctx,
                  Icons.refresh_rounded,
                  r.canRetry == false ? '重新回答（桌面标记不可重试）' : '重新回答',
                  r.canRetry == false
                      ? () {}
                      : () {
                          Navigator.pop(ctx);
                          _retryTurn(r);
                        },
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _menuTile(BuildContext ctx, IconData icon, String label, VoidCallback onTap) {
    return ListTile(
      dense: true,
      leading: Icon(icon, size: 18, color: Colors.white70),
      title: Text(label, style: const TextStyle(color: Tech.ink, fontSize: 13.5)),
      onTap: onTap,
    );
  }

  /// #18 项 5：编辑后重发——弹编辑框（预填原文）→ editUserQuery（桌面
  /// 回退重跑；会话流经订阅 delta 自动呈现回退后的新回合）。
  Future<void> _editAndResend(V4Row r) async {
    final original = r.inputText?.isNotEmpty == true ? r.inputText! : r.text;
    final ctrl = TextEditingController(text: original);
    final edited = await showDialog<String>(
      context: context,
      builder: (dctx) => AlertDialog(
        backgroundColor: const Color(0xF60D0E10),
        title: const Text('编辑后重发',
            style: TextStyle(color: Tech.ink, fontSize: 15)),
        content: TextField(
          controller: ctrl,
          maxLines: 6,
          minLines: 2,
          autofocus: true,
          style: const TextStyle(color: Tech.ink, fontSize: 13.5),
          decoration: const InputDecoration(
            hintText: '修改这条消息后重新发送',
            hintStyle: TextStyle(color: Tech.inkFaint, fontSize: 12),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx),
            child: const Text('取消', style: TextStyle(color: Tech.inkDim)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dctx, ctrl.text),
            child: Text('重发',
                style: TextStyle(color: PlatformSkin.zcode.accent)),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (edited == null) return;
    final t = edited.trim();
    if (t.isEmpty || t == original.trim()) return;
    try {
      await zc.editUserQuery(_sessionIdOf, r.rowId, r.entityId!, t);
      widget.onToast('已编辑重发——桌面正在回退重跑');
    } catch (e) {
      widget.onToast('编辑重发失败：$e');
    }
  }

  /// #18 项 5：重新回答——retryTurn（桌面回退到该回合之前重新生成）。
  Future<void> _retryTurn(V4Row r) async {
    try {
      await zc.retryTurn(_sessionIdOf, r.rowId, r.entityId!);
      widget.onToast('正在重新回答');
    } catch (e) {
      widget.onToast('重新回答失败：$e');
    }
  }

  /// 当前行所属会话 id（_V4ChatView 渲染的就是它自己的 sessionId）。
  String get _sessionIdOf => widget.sessionId;

  Widget _interaction(BuildContext context, V4Interaction i) {
    const skin = PlatformSkin.zcode;
    return switch (i.kind) {
      V4InteractionKind.permission => _InkApproval(
          title: '调用 ${i.toolName ?? '工具'}',
          body: i.summary ?? '',
          options: i.options,
          onPick: (optionId) async {
            try {
              await zc.respondApproval(i.interactionId, ApprovalOption(
                  optionId: optionId, label: '', kind: optionId == 'decline' ? ApprovalKind.deny : ApprovalKind.allowOnce));
            } catch (e) {
              widget.onToast('审批失败：$e');
            }
          },
        ),
      V4InteractionKind.userInput => i.freeText
          ? _InkQuestion(prompt: i.prompt ?? '请输入', accent: skin.accent,
              onAnswer: (t) async {
                try {
                  await zc.answerQuestion(i.interactionId, t);
                } catch (e) {
                  widget.onToast('回答失败：$e');
                }
              })
          : _InkApproval(
              title: i.prompt ?? '请选择',
              body: '',
              options: i.options,
              onPick: (optionId) async {
                try {
                  await zc.respondApproval(i.interactionId, ApprovalOption(
                      optionId: optionId, label: '', kind: ApprovalKind.custom));
                } catch (e) {
                  widget.onToast('回答失败：$e');
                }
              },
            ),
      _ => const SizedBox.shrink(),
    };
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// ZCode 行组件（墨白语言：用户=白底墨字，助手=墨底白字）
// ═══════════════════════════════════════════════════════════════════════════

class _InkBubble extends StatelessWidget {
  const _InkBubble({required this.text, this.onLongPress});

  final String text;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    // 复测 #4：流动边框（墨黑白皮肤 → 白墨流光）
    return Align(
      alignment: Alignment.centerRight,
      child: TechFlowBorder(
        color: const Color(0xFFF2F2F3),
        radius: 15,
        intensity: 0.7,
        child: GestureDetector(
        onLongPress: onLongPress,
        child: Container(
        margin: const EdgeInsets.only(left: 40, top: 4, bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
        decoration: BoxDecoration(
          color: const Color(0xFFF2F2F3),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(15), topRight: Radius.circular(15),
            bottomLeft: Radius.circular(15), bottomRight: Radius.circular(3),
          ),
        ),
        child: SelectableText(text,
            style: const TextStyle(color: Color(0xFF0A0A0B), fontSize: 14, height: 1.45)),
        ),
      ),
      ),
    );
  }
}

class _WhiteBubble extends StatelessWidget {
  const _WhiteBubble({required this.text, required this.streaming, this.onLongPress});

  final String text;
  final bool streaming;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    // 复测 #4：助手行也收进框体 + 流动边框
    return Align(
      alignment: Alignment.centerLeft,
      child: TechFlowBorder(
        color: Tech.inkDim,
        radius: 14,
        intensity: 0.5,
        child: GestureDetector(
        onLongPress: onLongPress,
        child: Container(
        margin: const EdgeInsets.only(right: 30, top: 3, bottom: 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.9),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.7),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(text,
                style: const TextStyle(color: Color(0xFFF2F2F3), fontSize: 14, height: 1.55)),
            if (streaming)
              Container(
                margin: const EdgeInsets.only(top: 3),
                width: 7,
                height: 7,
                decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF38BDF8)),
              ),
          ],
        ),
        ),
        ),
      ),
    );
  }
}

/// 墨折（思考/长过程收起）。
class _InkFold extends StatefulWidget {
  const _InkFold({required this.text, required this.accent, required this.label});

  final String text;
  final Color accent;
  final String label;

  @override
  State<_InkFold> createState() => _InkFoldState();
}

class _InkFoldState extends State<_InkFold> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: widget.accent.withValues(alpha: 0.4), width: 2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(widget.label,
                      style: TextStyle(color: widget.accent, fontSize: 10.5, fontWeight: FontWeight.w600)),
                  const SizedBox(width: 6),
                  Icon(_open ? Icons.unfold_less_rounded : Icons.unfold_more_rounded,
                      size: 12, color: Tech.inkFaint),
                ],
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
              child: SelectableText(widget.text,
                  style: const TextStyle(color: Tech.inkDim, fontSize: 12, height: 1.5)),
            ),
        ],
      ),
    );
  }
}

class _ToolRowZ extends StatefulWidget {
  const _ToolRowZ({required this.r, required this.accent});

  final V4Row r;
  final Color accent;

  @override
  State<_ToolRowZ> createState() => _ToolRowZState();
}

class _ToolRowZState extends State<_ToolRowZ> {
  bool _open = false;

  String get _stateLabel => switch (widget.r.state) {
        'inputStreaming' || 'pendingApproval' => '待批',
        'running' => '执行中',
        'success' => '完成',
        'error' => '失败',
        'cancelled' => '取消',
        _ => widget.r.state,
      };

  Color get _stateColor => switch (widget.r.state) {
        'success' => Tech.ok,
        'error' => Tech.bad,
        'inputStreaming' || 'pendingApproval' => Tech.warn,
        _ => const Color(0xFF38BDF8),
      };

  @override
  Widget build(BuildContext context) {
    final sc = _stateColor;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 0.7),
      ),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() => _open = !_open),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  Icon(Icons.terminal_rounded, size: 13, color: sc),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(widget.r.toolName ?? 'tool',
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Color(0xFFF2F2F3), fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                  Text(_stateLabel, style: TextStyle(color: sc, fontSize: 10, fontWeight: FontWeight.w600)),
                  const SizedBox(width: 4),
                  Icon(_open ? Icons.expand_less : Icons.expand_more, size: 14, color: Tech.inkDim),
                ],
              ),
            ),
          ),
          if (_open) ...[
            if ((widget.r.inputText ?? '').isNotEmpty)
              _kv('输入', widget.r.inputText!),
            if ((widget.r.outputText ?? '').isNotEmpty)
              _kv('输出', widget.r.outputText!),
            const SizedBox(height: 6),
          ],
        ],
      ),
    );
  }

  Widget _kv(String k, String v) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(k, style: TextStyle(color: widget.accent, fontSize: 10)),
            const SizedBox(height: 2),
            Container(
              padding: const EdgeInsets.all(7),
              constraints: const BoxConstraints(maxHeight: 180),
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(7),
              ),
              child: SingleChildScrollView(
                child: SelectableText(v,
                    style: const TextStyle(color: Tech.inkDim, fontSize: 10.5, fontFamily: 'monospace')),
              ),
            ),
          ],
        ),
      );
}

class _SubagentRow extends StatelessWidget {
  const _SubagentRow({required this.r, required this.accent});

  final V4Row r;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 2, horizontal: 14),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: accent.withValues(alpha: 0.4), width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.account_tree_outlined, size: 13, color: accent),
          const SizedBox(width: 7),
          Flexible(
            child: Text('子智能体 · ${r.summaryText ?? r.toolName ?? r.childSessionId ?? ''}',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Tech.inkDim, fontSize: 11.5)),
          ),
        ],
      ),
    );
  }
}

class _InkApproval extends StatelessWidget {
  const _InkApproval({
    required this.title,
    required this.body,
    required this.options,
    required this.onPick,
  });

  final String title;
  final String body;
  final List<({String optionId, String label})> options;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final opts = options.isNotEmpty
        ? options
        : const [
            (optionId: 'accept', label: '允许'),
            (optionId: 'decline', label: '拒绝'),
          ];
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        color: Colors.white.withValues(alpha: 0.06),
        border: Border.all(color: Colors.white.withValues(alpha: 0.3), width: 1),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.shield_rounded, size: 15, color: Colors.white),
              const SizedBox(width: 8),
              Expanded(child: Text(title,
                  style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700))),
            ],
          ),
          if (body.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 23),
              child: Text(body, maxLines: 4, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Tech.inkDim, fontSize: 12, height: 1.4)),
            ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final o in opts)
                BouncyPress(
                  scale: 0.94,
                  onTap: () => onPick(o.optionId),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      color: o.optionId == 'decline'
                          ? Colors.white.withValues(alpha: 0.06)
                          : const Color(0xFFF2F2F3),
                      border: o.optionId == 'decline'
                          ? Border.all(color: Colors.white.withValues(alpha: 0.4), width: 1)
                          : null,
                    ),
                    child: Text(o.label.isEmpty ? o.optionId : o.label,
                        style: TextStyle(
                            color: o.optionId == 'decline' ? Tech.inkDim : const Color(0xFF0A0A0B),
                            fontSize: 13, fontWeight: FontWeight.w700)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _InkQuestion extends StatefulWidget {
  const _InkQuestion({required this.prompt, required this.accent, required this.onAnswer});

  final String prompt;
  final Color accent;
  final Future<void> Function(String) onAnswer;

  @override
  State<_InkQuestion> createState() => _InkQuestionState();
}

class _InkQuestionState extends State<_InkQuestion> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(13),
        color: widget.accent.withValues(alpha: 0.08),
        border: Border.all(color: widget.accent.withValues(alpha: 0.5), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.prompt, style: const TextStyle(color: Tech.ink, fontSize: 13.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ctrl,
                  autofocus: true,
                  style: const TextStyle(color: Tech.ink, fontSize: 13.5),
                  decoration: const InputDecoration(
                    hintText: '输入回答…',
                    isDense: true,
                    filled: true,
                    fillColor: Color(0x14FFFFFF),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              BouncyPress(
                scale: 0.9,
                onTap: () {
                  final t = _ctrl.text.trim();
                  if (t.isNotEmpty) widget.onAnswer(t);
                },
                child: Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFFF2F2F3)),
                  child: const Icon(Icons.arrow_upward_rounded, color: Color(0xFF0A0A0B), size: 19),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 队列条 + 输入栏
// ═══════════════════════════════════════════════════════════════════════════

class _QueueStripZ extends StatelessWidget {
  const _QueueStripZ({required this.queue, required this.zc, required this.sessionId});

  final List<Map<String, dynamic>> queue;
  final ZcodeAdapter zc;
  final String sessionId;

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(maxHeight: 110),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: Color(0x1AFFFFFF), width: 0.6)),
      ),
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        itemCount: queue.length,
        itemBuilder: (context, i) {
          final e = queue[i];
          final id = e['queueItemId']?.toString() ?? e['id']?.toString() ?? '';
          final text = e['inputText']?.toString() ?? e['text']?.toString() ?? '';
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              children: [
                const Icon(Icons.low_priority_rounded, size: 13, color: Tech.inkDim),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(text.isEmpty ? '(队列项)' : text,
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Tech.inkDim, fontSize: 11.5)),
                ),
                Tooltip(
                  message: '立即发送',
                  child: InkWell(
                    onTap: () => zc.sendQueuedNow(sessionId, id),
                    child: const Icon(Icons.bolt_rounded, size: 15, color: Color(0xFF38BDF8)),
                  ),
                ),
                const SizedBox(width: 8),
                Tooltip(
                  message: '移出队列',
                  child: InkWell(
                    onTap: () => zc.deleteQueueItem(sessionId, id),
                    child: const Icon(Icons.delete_outline_rounded, size: 15, color: Tech.inkDim),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// 输入栏（复测 #15 项 2 对照桌面 composer 重做）：
/// - 占位 = 官方同款「向 ZCode 提问，使用 @ 添加上下文，使用 / 选择命令或能力」
/// - 左下 `+` = 附件入口（选文件 → chip → 发送时三段式上传）
/// - `@`（空框时输入）= 引用消息作上下文；`/` = 命令面板
/// - 右侧：语音（麦克风）→ 发送/打断/排队
/// - 可选行：附件 chip / 引用 chip / 模型·思考·权限模式 chips / 底部快捷能力
class _InputBarZ extends StatelessWidget {
  const _InputBarZ({
    required this.controller,
    required this.onSend,
    required this.onQueue,
    required this.onInterrupt,
    required this.running,
    this.busy = false,
    this.onPickAttachment,
    this.onPickQuote,
    this.onPickCommand,
    this.onVoice,
    this.listening = false,
    this.attachments = const [],
    this.onRemoveAttachment,
    this.quoteText,
    this.onRemoveQuote,
    this.metaChips,
    this.quickChips,
  });

  final TextEditingController controller;
  final VoidCallback onSend;

  /// null = 不显示排队按钮（空对话视图没有排队语义，复测 #12）。
  final VoidCallback? onQueue;
  final VoidCallback onInterrupt;
  final bool running;

  /// 发送在途（防重复提交）。
  final bool busy;

  // 复测 #15：附件 / 上下文 / 命令 / 语音
  final VoidCallback? onPickAttachment;
  final VoidCallback? onPickQuote;
  final VoidCallback? onPickCommand;
  final VoidCallback? onVoice;
  final bool listening;
  final List<PendingAttachment> attachments;
  final void Function(int index)? onRemoveAttachment;
  final String? quoteText;
  final VoidCallback? onRemoveQuote;

  /// 模型 · 思考 · 权限模式 chips 行（视图层组装，null 不显示）。
  final Widget? metaChips;

  /// 底部快捷能力入口行（周报总结 / 报错修复 / PPT 制作 / 闲时任务）。
  final Widget? quickChips;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (quickChips != null) quickChips!,
            if (metaChips != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: metaChips!,
              ),
            if (attachments.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: SizedBox(
                  height: 30,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: attachments.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 6),
                    itemBuilder: (context, i) {
                      final a = attachments[i];
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(9),
                          color: Colors.white.withValues(alpha: 0.06),
                          border: Border.all(
                              color: Colors.white.withValues(alpha: 0.18), width: 0.7),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.insert_drive_file_outlined,
                                size: 13, color: Tech.inkDim),
                            const SizedBox(width: 5),
                            Text(
                              (a.name ?? a.path)
                                  .split(RegExp(r'[\\/]'))
                                  .last,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Tech.inkDim, fontSize: 11),
                            ),
                            const SizedBox(width: 4),
                            InkWell(
                              onTap: () => onRemoveAttachment?.call(i),
                              child: const Icon(Icons.close_rounded,
                                  size: 13, color: Tech.inkDim),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            if (quoteText != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: const Color(0xFF38BDF8).withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                        color: const Color(0xFF38BDF8).withValues(alpha: 0.4), width: 0.7),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.format_quote_rounded, size: 13, color: Color(0xFF38BDF8)),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(quoteText!.replaceAll('\n', ' '),
                            maxLines: 1, overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Tech.inkDim, fontSize: 11)),
                      ),
                      InkWell(
                        onTap: onRemoveQuote,
                        child: const Icon(Icons.close_rounded, size: 14, color: Tech.inkDim),
                      ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                // 左下 `+`（对照桌面：附件/更多入口）
                if (onPickAttachment != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 8, bottom: 1),
                    child: Tooltip(
                      message: '添加附件',
                      child: BouncyPress(
                        scale: 0.9,
                        onTap: onPickAttachment,
                        child: Container(
                          width: 38,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(13),
                            color: Colors.white.withValues(alpha: 0.05),
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.13), width: 0.7),
                          ),
                          child: const Icon(Icons.add_rounded, size: 20, color: Tech.inkDim),
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.16), width: 0.8),
                      color: Colors.white.withValues(alpha: 0.045),
                    ),
                    child: TextField(
                      controller: controller,
                      minLines: 1,
                      maxLines: 5,
                      style: const TextStyle(color: Color(0xFFF2F2F3), fontSize: 14),
                      onChanged: (v) {
                        // 空框输入 @ / → 上下文引用 / 命令面板（对齐桌面触发语义）
                        if (v == '@' && onPickQuote != null) {
                          controller.clear();
                          onPickQuote!();
                        } else if (v == '/' && onPickCommand != null) {
                          controller.clear();
                          onPickCommand!();
                        }
                      },
                      decoration: const InputDecoration(
                        hintText: '向 ZCode 提问，使用 @ 添加上下文，使用 / 选择命令或能力',
                        hintStyle: TextStyle(color: Tech.inkFaint, fontSize: 12),
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                      ),
                    ),
                  ),
                ),
                if (onQueue != null) ...[
                  const SizedBox(width: 8),
                  // 排队（不占用当前运行）
                  Tooltip(
                    message: '加入队列',
                    child: BouncyPress(
                      scale: 0.9,
                      onTap: onQueue,
                      child: Container(
                        width: 40,
                        height: 44,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(13),
                          color: Colors.white.withValues(alpha: 0.05),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.13), width: 0.7),
                        ),
                        child: const Icon(Icons.playlist_add_rounded, size: 18, color: Tech.inkDim),
                      ),
                    ),
                  ),
                ],
                if (onVoice != null) ...[
                  const SizedBox(width: 8),
                  Tooltip(
                    message: listening ? '停止语音' : '语音输入',
                    child: BouncyPress(
                      scale: 0.9,
                      onTap: onVoice,
                      child: Container(
                        width: 40,
                        height: 44,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(13),
                          color: listening
                              ? const Color(0xFF38BDF8).withValues(alpha: 0.16)
                              : Colors.white.withValues(alpha: 0.05),
                          border: Border.all(
                              color: listening
                                  ? const Color(0xFF38BDF8).withValues(alpha: 0.6)
                                  : Colors.white.withValues(alpha: 0.13),
                              width: 0.7),
                        ),
                        child: Icon(
                            listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                            size: 18,
                            color: listening ? const Color(0xFF38BDF8) : Tech.inkDim),
                      ),
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                running
                    ? Tooltip(
                        message: '打断',
                        child: BouncyPress(
                          scale: 0.9,
                          onTap: onInterrupt,
                          child: Container(
                            width: 44,
                            height: 44,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(color: Tech.bad.withValues(alpha: 0.7), width: 1),
                              color: Tech.bad.withValues(alpha: 0.14),
                            ),
                            child: const Icon(Icons.stop_rounded, color: Tech.bad, size: 22),
                          ),
                        ),
                      )
                    : BouncyPress(
                        scale: 0.9,
                        onTap: busy ? null : onSend,
                        child: Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: busy
                                  ? const Color(0xFFF2F2F3).withValues(alpha: 0.4)
                                  : const Color(0xFFF2F2F3)),
                          child: busy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Color(0xFF0A0A0B)))
                              : const Icon(Icons.arrow_upward_rounded,
                                  color: Color(0xFF0A0A0B), size: 22),
                        ),
                      ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 工作区 / 分支 sheet（复测 #15 项 1a/2：桌面左上角工作区选择器 + 「main」
// 分支下拉的移动位）
// ═══════════════════════════════════════════════════════════════════════════

Future<void> _showWorkspaceBranchSheet(
  BuildContext context,
  ZcodeAdapter zc,
  void Function(String) onToast,
) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => SafeArea(
      child: Container(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.72),
        margin: const EdgeInsets.all(12),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          color: const Color(0xF60D0E10),
          border: Border.all(color: Colors.white.withValues(alpha: 0.2), width: 0.8),
        ),
        child: _WorkspaceBranchSheet(zc: zc, onToast: onToast),
      ),
    ),
  );
}

class _WorkspaceBranchSheet extends StatefulWidget {
  const _WorkspaceBranchSheet({required this.zc, required this.onToast});

  final ZcodeAdapter zc;
  final void Function(String) onToast;

  @override
  State<_WorkspaceBranchSheet> createState() => _WorkspaceBranchSheetState();
}

class _WorkspaceBranchSheetState extends State<_WorkspaceBranchSheet> {
  List<String> _branches = const [];
  String? _branchError;
  bool _switching = false;

  @override
  void initState() {
    super.initState();
    _loadBranches();
  }

  Future<void> _loadBranches() async {
    final (b, err) = await widget.zc.listBranches();
    if (!mounted) return;
    setState(() {
      _branches = b;
      _branchError = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final zc = widget.zc;
    final activeKey = zc.activeWorkspace == null
        ? null
        : zcodeWorkspaceKey(zc.activeWorkspace!);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 6, 16, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text('工作区与分支',
                style: TextStyle(
                    color: Tech.ink, fontSize: 13.5, fontWeight: FontWeight.w600)),
          ),
        ),
        Flexible(
          child: ListView(
            shrinkWrap: true,
            children: [
              // 工作区（全同步的入口：桌面会话按工作区隔离，切换 = 换桥重列）
              // #18 项 4：用户在这里的显式选择会按设备持久化——重连后仍回这里，
              // 不再跟随桌面 active（桌面常停在 draft 草稿工作区）。
              for (final w in zc.workspaces)
                ListTile(
                  dense: true,
                  leading: Icon(
                      Icons.folder_outlined,
                      size: 16,
                      color: zcodeWorkspaceKey(w) == activeKey
                          ? const Color(0xFF38BDF8)
                          : Tech.inkDim),
                  title: Row(children: [
                    Flexible(
                      child: Text(
                          (w['label']?.toString() ?? zcodeWorkspaceKey(w)),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: zcodeWorkspaceKey(w) == activeKey
                                  ? const Color(0xFF38BDF8)
                                  : Tech.inkDim,
                              fontSize: 12.5)),
                    ),
                    if (ZcodeAdapter.isDraftWorkspace(w)) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: Tech.warn.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: const Text('草稿',
                            style:
                                TextStyle(color: Tech.warn, fontSize: 9.5)),
                      ),
                    ],
                  ]),
                  subtitle: Text(zcodeWorkspaceKey(w),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Tech.inkFaint, fontSize: 10)),
                  trailing: zcodeWorkspaceKey(w) == activeKey
                      ? const Icon(Icons.check_rounded, size: 15, color: Color(0xFF38BDF8))
                      : null,
                  onTap: () async {
                    Navigator.pop(context);
                    try {
                      await zc.switchWorkspace(w);
                      widget.onToast('正在切换工作区：${w['label'] ?? ''}');
                    } catch (e) {
                      widget.onToast('切换失败：$e');
                    }
                  },
                ),
              const Divider(height: 16, color: Color(0x1AFFFFFF)),
              // 分支（git 通道；桌面端同款分支下拉的只读/切换移动位）
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                child: Row(children: [
                  const Text('本地分支',
                      style: TextStyle(
                          color: Tech.inkDim, fontSize: 12, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  InkWell(
                    onTap: _switching ? null : _loadBranches,
                    child: const Icon(Icons.refresh_rounded, size: 14, color: Tech.inkFaint),
                  ),
                ]),
              ),
              if (_branchError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text('分支不可用：$_branchError',
                      style: const TextStyle(color: Tech.warn, fontSize: 11)),
                )
              else
                for (final b in _branches)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.call_split_rounded,
                        size: 15, color: Tech.inkDim),
                    title: Text(b,
                        style: const TextStyle(color: Tech.inkDim, fontSize: 12.5)),
                    onTap: _switching
                        ? null
                        : () async {
                            setState(() => _switching = true);
                            try {
                              await widget.zc.switchBranch(b);
                              widget.onToast('已切换分支：$b（桌面端生效）');
                            } catch (e) {
                              widget.onToast('切换分支失败：$e');
                            }
                            if (mounted) setState(() => _switching = false);
                          },
                  ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                    '说明：手机端切换分支在桌面工作区生效；从手机新建 worktree '
                    '需要桌面 managed-worktrees 服务（移动桥白名单未包含）——'
                    '请在桌面端创建后在此切换。',
                    style: TextStyle(color: Tech.inkFaint, fontSize: 10.5, height: 1.5)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 模型/思考等级/协作模式 sheet（复测 #0）
// - 模型目录：model-selection.getView（providers[].models[]，hidden 过滤）；
//   目录不可用时退回手输（switchModelConfig 三字段必填，docs/phase0/08 §11/§20）
// - 协作模式：switchCollaborationMode{mode: build|edit|plan|yolo|guarded}
// - 跟随模式：setFollowupMode{mode: queue|guide}
// - 压缩上下文：compact{}
// ═══════════════════════════════════════════════════════════════════════════

const _collabModes = ['build', 'edit', 'plan', 'yolo', 'guarded'];
const _modeLabels = {
  'build': '构建', 'edit': '编辑', 'plan': '规划', 'yolo': 'YOLO', 'guarded': '守护',
};

Future<void> _showModelSheet(
  BuildContext context,
  String sessionId,
  ZcodeAdapter zc,
  Map<String, dynamic>? cfg,
  void Function(String msg) onToast,
) async {
  final thoughtLevels = (cfg?['thoughtLevels'] as List?)?.map((e) => e.toString()).toList()
      ?? ['off', 'low', 'high'];
  String model = cfg?['model']?.toString() ?? '';
  String provider = cfg?['provider']?.toString() ?? '';
  String thought = cfg?['thought']?.toString() ?? thoughtLevels.first;
  final mode = cfg?['mode']?.toString() ?? 'build';
  final catalog = await zc.modelCatalog(); // 打开 sheet 前先拉目录
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('模型 / 模式'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (catalog != null && catalog.isNotEmpty) ...[
                const Text('模型目录', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 200),
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final m in catalog)
                          ListTile(
                            dense: true,
                            visualDensity: VisualDensity.compact,
                            title: Text(m.modelId,
                                style: const TextStyle(fontSize: 12.5)),
                            subtitle: Text(m.providerName,
                                style: const TextStyle(fontSize: 10.5)),
                            selected: m.modelId == model,
                            onTap: () {
                              setState(() {
                                model = m.modelId;
                                provider = m.providerId;
                              });
                            },
                            trailing: m.modelId == model
                                ? const Icon(Icons.check_rounded, size: 16)
                                : null,
                          ),
                      ],
                    ),
                  ),
                ),
                const Divider(height: 18),
              ] else ...[
                TextField(
                  controller: TextEditingController(text: model),
                  decoration: const InputDecoration(labelText: 'model（如 glm-5.3）'),
                  onChanged: (v) => model = v.trim(),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: TextEditingController(text: provider),
                  decoration: const InputDecoration(labelText: 'provider（可选）'),
                  onChanged: (v) => provider = v.trim(),
                ),
                const SizedBox(height: 10),
              ],
              const Text('思考等级', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                children: [
                  for (final t in thoughtLevels)
                    ChoiceChip(
                      label: Text(t, style: const TextStyle(fontSize: 11.5)),
                      selected: thought == t,
                      onSelected: (_) => setState(() => thought = t),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              const Text('协作模式', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                children: [
                  for (final m in _collabModes)
                    ChoiceChip(
                      label: Text(_modeLabels[m] ?? m, style: const TextStyle(fontSize: 11.5)),
                      selected: mode == m,
                      onSelected: (_) async {
                        Navigator.pop(ctx, null);
                        try {
                          await zc.switchMode(sessionId, m);
                          onToast('已切换协作模式：${_modeLabels[m] ?? m}');
                        } catch (e) {
                          onToast('切换失败：$e');
                        }
                      },
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.compress_rounded, size: 15),
                    label: const Text('压缩上下文', style: TextStyle(fontSize: 12)),
                    onPressed: () async {
                      Navigator.pop(ctx, null);
                      try {
                        await zc.compactContext(sessionId);
                        onToast('已请求压缩上下文');
                      } catch (e) {
                        onToast('压缩失败：$e');
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('切换')),
        ],
      ),
    ),
  );
  if (ok != true || model.isEmpty) return;
  try {
    await zc.switchModel(sessionId, model: model, thought: thought,
        provider: provider.isEmpty ? null : provider);
    onToast('已切换：$model · $thought');
  } catch (e) {
    onToast('切换失败：$e');
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 定时 / 闲时任务 sheet（复测 #0 → #11 通道层根因修复）
// - 定时：zcode-agent 终端面 listAutomations/createAutomation/
//   setAutomationEnabled/deleteAutomation（旧 zcode-task.automationList 等
//   三个名字全不在 zcodeTaskService 方法表上 → 必然 method-not-found）
// - 闲时：移动桥唯一来源 = onDynamicOffPeakLifecycle 事件积累；列表拉取与
//   创建在桌面属窗口侧服务，4.2.1 终端面未暴露 → UI 明示
// ═══════════════════════════════════════════════════════════════════════════

Future<void> _showAutomationSheet(
  BuildContext context,
  ZcodeAdapter zc,
  void Function(String) onToast,
) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _AutomationSheet(zc: zc, onToast: onToast),
  );
}

class _AutomationSheet extends StatefulWidget {
  const _AutomationSheet({required this.zc, required this.onToast});

  final ZcodeAdapter zc;
  final void Function(String) onToast;

  @override
  State<_AutomationSheet> createState() => _AutomationSheetState();
}

class _AutomationSheetState extends State<_AutomationSheet> {
  List<Map<String, dynamic>>? _automations;
  String? _autoError;
  bool _creating = false; // false=定时 tab，true=闲时 tab

  @override
  void initState() {
    super.initState();
    _load();
    // 闲时列表来自生命周期事件流（复测 #11）——订阅适配器刷新
    widget.zc.addListener(_onAdapterChanged);
  }

  @override
  void dispose() {
    widget.zc.removeListener(_onAdapterChanged);
    super.dispose();
  }

  void _onAdapterChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    setState(() => _autoError = null);
    final (autos, err) = await widget.zc.listAutomationsE();
    if (!mounted) return;
    setState(() {
      _automations = autos;
      _autoError = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.82),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              const Expanded(
                child: Text('定时 / 闲时任务',
                    style: TextStyle(color: Tech.ink, fontSize: 16, fontWeight: FontWeight.w700)),
              ),
              TextButton(onPressed: _load, child: const Text('刷新', style: TextStyle(fontSize: 12.5))),
            ]),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                child: _segBtn('定时任务', !_creating, () => setState(() => _creating = false)),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _segBtn('闲时任务', _creating, () => setState(() => _creating = true)),
              ),
            ]),
            const SizedBox(height: 10),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  if (!_creating) ...[
                    if (_autoError != null)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text('定时任务不可用：$_autoError\n\n'
                            '（复测 #11 已改走 zcode-agent.listAutomations；'
                            '若提示无活动运行时，先在桌面端打开一个会话）',
                            style: const TextStyle(
                                color: Tech.warn, fontSize: 11.5, height: 1.5)),
                      )
                    else if (_automations == null)
                      const Padding(
                        padding: EdgeInsets.all(12),
                        child: Center(child: SizedBox(width: 20, height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2))),
                      )
                    else if (_automations!.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text('暂无定时任务（下方按钮新建）',
                            style: TextStyle(color: Tech.inkFaint, fontSize: 12.5)),
                      )
                    else
                      for (final a in _automations!) _autoRow(a),
                    const SizedBox(height: 8),
                    _CreateAutomationCard(zc: widget.zc, onToast: widget.onToast, onDone: _load),
                  ] else ...[
                    // 闲时（复测 #11）：列表 = 生命周期事件积累视图；桌面 4.2.1
                    // 不向移动桥暴露闲时列表拉取与创建 —— 空视图时明示。
                    Builder(builder: (ctx) {
                      final off = widget.zc.listOffPeakTasks();
                      return Column(children: [
                        if (off.isEmpty)
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text(
                                '桌面端 4.2.1 未向移动桥暴露闲时任务的列表拉取与新建'
                                '（只推送生命周期事件）——这里实时积累桌面端闲时活动：\n'
                                '· 桌面端有任务进入闲时队列时自动出现，运行中的可在此取消；\n'
                                '· 新建请在桌面端操作，或直接在对话里让 agent 用闲时工具建',
                                style: const TextStyle(color: Tech.inkFaint, fontSize: 12, height: 1.5)),
                          )
                        else
                          for (final t in off) _offPeakRow(t),
                      ]);
                    }),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _segBtn(String label, bool active, VoidCallback onTap) {
    return BouncyPress(
      scale: 0.97,
      onTap: onTap,
      child: Container(
        height: 32,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(9),
          color: active ? Colors.white.withValues(alpha: 0.13) : Colors.white.withValues(alpha: 0.04),
          border: Border.all(
              color: active ? Colors.white.withValues(alpha: 0.5) : Colors.white.withValues(alpha: 0.12),
              width: 0.8),
        ),
        child: Text(label,
            style: TextStyle(
                color: active ? Colors.white : Tech.inkDim,
                fontSize: 12.5, fontWeight: FontWeight.w600)),
      ),
    );
  }

  Widget _autoRow(Map<String, dynamic> a) {
    final title = a['title']?.toString() ?? '(未命名)';
    final cron = a['cronExpr']?.toString() ?? '';
    final status = a['lifecycleStatus']?.toString() ?? a['enabled']?.toString() ?? '';
    final next = a['nextRunAt'];
    String nextTxt = '';
    if (next is num && next > 0) {
      final d = DateTime.fromMillisecondsSinceEpoch(next.toInt());
      nextTxt = ' · 下次 ${d.month}/${d.day} ${d.hour}:${d.minute.toString().padLeft(2, '0')}';
    }
    final id = a['automationId']?.toString() ?? '';
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1), width: 0.7),
      ),
      child: Row(
        children: [
          Icon(status == 'paused' ? Icons.pause_circle_outline_rounded : Icons.schedule_rounded,
              size: 15, color: status == 'paused' ? Tech.warn : const Color(0xFF38BDF8)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Tech.ink, fontSize: 12.5, fontWeight: FontWeight.w600)),
              Text('$cron$nextTxt · $status', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5)),
            ]),
          ),
          if (id.isNotEmpty) ...[
            Tooltip(
              message: '暂停/恢复',
              child: InkWell(
                onTap: () async {
                  final ok = await widget.zc.pauseAutomation(id, pause: status != 'paused');
                  widget.onToast(ok ? '已切换暂停状态' : '桌面端未响应暂停操作');
                  _load();
                },
                child: Icon(status == 'paused' ? Icons.play_arrow_rounded : Icons.pause_rounded,
                    size: 16, color: Tech.inkDim),
              ),
            ),
            const SizedBox(width: 10),
            Tooltip(
              message: '删除',
              child: InkWell(
                onTap: () async {
                  final ok = await widget.zc.deleteAutomation(id);
                  widget.onToast(ok ? '已删除定时任务' : '桌面端未响应删除操作');
                  _load();
                },
                child: const Icon(Icons.delete_outline_rounded, size: 16, color: Tech.inkDim),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _offPeakRow(Map<String, dynamic> t) {
    final title = t['title']?.toString() ?? '(未命名)';
    final status = t['status']?.toString() ?? '';
    final pos = t['queuePosition'];
    final session = t['sessionId']?.toString() ?? '';
    final execution = t['executionId']?.toString() ?? '';
    final id = (t['offPeakTaskId'] ?? t['executionId'] ?? t['id'])?.toString() ?? '';
    // 复测 #12：运行中执行可取消（终端面唯一控制通道 controlOffPeakExecutionV4）
    final runningLike = status.isEmpty ||
        status == 'running' ||
        status == 'queued' ||
        status == 'pending';
    final canCancel = runningLike && session.isNotEmpty && execution.isNotEmpty;
    final created = t['createdAt'];
    String createdTxt = '';
    if (created is num && created > 0) {
      final d = DateTime.fromMillisecondsSinceEpoch(created.toInt());
      createdTxt = ' · ${d.month}/${d.day} ${d.hour}:${d.minute.toString().padLeft(2, '0')}';
    }
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1), width: 0.7),
      ),
      child: Row(
        children: [
          const Icon(Icons.nightlight_round, size: 15, color: Color(0xFF8B7CFF)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Tech.ink, fontSize: 12.5, fontWeight: FontWeight.w600)),
              Text('${pos is num ? '$status · 队列位 $pos' : (status.isEmpty ? '运行中' : status)}$createdTxt'
                      '${id.isEmpty ? '' : ' · ${id.length > 10 ? id.substring(0, 10) : id}'}',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5)),
            ]),
          ),
          if (canCancel)
            Tooltip(
              message: '取消本次执行',
              child: InkWell(
                onTap: () async {
                  final (r, err) = await widget.zc.controlOffPeakExecution(
                      sessionId: session, executionId: execution);
                  widget.onToast(err != null
                      ? '取消失败：$err'
                      : (r == null ? '桌面端未回执，状态以刷新为准' : '已请求取消闲时执行'));
                },
                child: const Icon(Icons.cancel_outlined, size: 16, color: Tech.inkDim),
              ),
            ),
        ],
      ),
    );
  }
}

/// 新建定时任务卡（cron 预设 + 自定义）。
class _CreateAutomationCard extends StatefulWidget {
  const _CreateAutomationCard({required this.zc, required this.onToast, required this.onDone});

  final ZcodeAdapter zc;
  final void Function(String) onToast;
  final VoidCallback onDone;

  @override
  State<_CreateAutomationCard> createState() => _CreateAutomationCardState();
}

class _CreateAutomationCardState extends State<_CreateAutomationCard> {
  final _prompt = TextEditingController();
  final _title = TextEditingController();
  final _cron = TextEditingController();
  String _preset = 'hourly';
  bool _busy = false;

  static const _presets = <String, (String, String)>{
    // key → (label, cronExpr)
    'every30m': ('每 30 分钟', '*/30 * * * *'),
    'hourly': ('每小时', '0 * * * *'),
    'daily9': ('每天 9 点', '0 9 * * *'),
    'daily21': ('每天 21 点', '0 21 * * *'),
    'custom': ('自定义 cron', ''),
  };

  @override
  void dispose() {
    _prompt.dispose();
    _title.dispose();
    _cron.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final prompt = _prompt.text.trim();
    if (prompt.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final cron = _preset == 'custom' ? _cron.text.trim() : _presets[_preset]!.$2;
      final id = await widget.zc.createAutomation(
        prompt: prompt,
        title: _title.text.trim().isEmpty ? null : _title.text.trim(),
        cronExpr: cron,
      );
      widget.onToast(id != null ? '定时任务已创建' : '已提交（桌面端未回执 id，稍后刷新查看）');
      widget.onDone();
    } catch (e) {
      widget.onToast('创建失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.03),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _title,
            style: const TextStyle(color: Tech.ink, fontSize: 12.5),
            decoration: const InputDecoration(hintText: '任务名（可选）', isDense: true),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: _prompt,
            maxLines: 2,
            style: const TextStyle(color: Tech.ink, fontSize: 12.5),
            decoration: const InputDecoration(hintText: '触发时要执行的提示词', isDense: true),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final e in _presets.entries)
                ChoiceChip(
                  label: Text(e.value.$1, style: const TextStyle(fontSize: 11)),
                  selected: _preset == e.key,
                  onSelected: (_) => setState(() => _preset = e.key),
                ),
            ],
          ),
          if (_preset == 'custom') ...[
            const SizedBox(height: 6),
            TextField(
              controller: _cron,
              style: const TextStyle(color: Tech.ink, fontSize: 12.5, fontFamily: 'monospace'),
              decoration: const InputDecoration(hintText: 'cron 表达式（如 0 */2 * * *）', isDense: true),
            ),
          ],
          const SizedBox(height: 8),
          GlowButton(
            label: _busy ? '创建中…' : '创建定时任务',
            icon: Icons.schedule_rounded,
            color: Colors.white,
            outlined: true,
            busy: _busy,
            onPressed: _create,
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 额度 / 使用统计 sheet（复测 #11：zcode-agent.getAppUsageStats{range,timeZone}）
// ═══════════════════════════════════════════════════════════════════════════

Future<void> _showUsageSheet(BuildContext context, ZcodeAdapter zc) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => _UsageSheet(zc: zc),
  );
}

class _UsageSheet extends StatefulWidget {
  const _UsageSheet({required this.zc});

  final ZcodeAdapter zc;

  @override
  State<_UsageSheet> createState() => _UsageSheetState();
}

class _UsageSheetState extends State<_UsageSheet> {
  String _range = '7d';
  Map<String, dynamic>? _stats;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    final (r, err) = await widget.zc.usageStatsE(range: _range);
    if (!mounted) return;
    setState(() {
      _stats = r;
      _error = err;
      _loading = false;
    });
  }

  static String _fmtTokens(num n) {
    if (n >= 1e9) return '${(n / 1e9).toStringAsFixed(2)}B';
    if (n >= 1e6) return '${(n / 1e6).toStringAsFixed(2)}M';
    if (n >= 1e3) return '${(n / 1e3).toStringAsFixed(1)}k';
    return '$n';
  }

  @override
  Widget build(BuildContext context) {
    final summary = _stats?['summary'];
    final models = _stats?['models'];
    return SafeArea(
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              const Expanded(
                child: Text('使用统计',
                    style: TextStyle(color: Tech.ink, fontSize: 16, fontWeight: FontWeight.w700)),
              ),
              for (final r in const ['7d', '30d', 'all'])
                TextButton(
                  onPressed: () {
                    _range = r;
                    _load();
                  },
                  child: Text(r == 'all' ? '全部' : r,
                      style: TextStyle(
                          fontSize: 12,
                          color: _range == r ? Colors.white : Tech.inkDim)),
                ),
            ]),
            const SizedBox(height: 6),
            Flexible(
              child: _loading
                  ? const Center(child: SizedBox(width: 22, height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2)))
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        if (_stats == null)
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Text('统计不可用：${_error ?? '未知原因'}\n\n'
                                '（复测 #11 已改走 zcode-agent.getAppUsageStats；'
                                '若提示无活动运行时，先在桌面端打开一个会话）',
                                style: const TextStyle(color: Tech.warn, fontSize: 12, height: 1.4)),
                          )
                        else if (summary is! Map)
                          const Padding(
                            padding: EdgeInsets.all(12),
                            child: Text('统计为空（该时间范围内无使用记录）',
                                style: TextStyle(color: Tech.inkFaint, fontSize: 12.5)),
                          )
                        else ...[
                          GridView.count(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            crossAxisCount: 3,
                            childAspectRatio: 2.4,
                            mainAxisSpacing: 6,
                            crossAxisSpacing: 6,
                            padding: EdgeInsets.zero,
                            children: [
                              _statCard('总 Tokens', _fmtTokens(summary['totalTokens'] as num? ?? 0)),
                              _statCard('输入', _fmtTokens(summary['inputTokens'] as num? ?? 0)),
                              _statCard('输出', _fmtTokens(summary['outputTokens'] as num? ?? 0)),
                              _statCard('会话数', '${summary['totalSessions'] ?? '?'}'),
                              _statCard('轮次数', '${summary['totalTurns'] ?? '?'}'),
                              _statCard('工具调用', '${summary['toolCallCount'] ?? '?'}'),
                              _statCard('活跃天', '${summary['activeDays'] ?? '?'}'),
                              _statCard('缓存命中', summary['cacheHitRate'] is num
                                  ? '${((summary['cacheHitRate'] as num) * 100).toStringAsFixed(0)}%'
                                  : '—'),
                              _statCard('平均TTFT', summary['avgTimeToFirstTokenMs'] is num
                                  ? '${(summary['avgTimeToFirstTokenMs'] as num).toStringAsFixed(0)}ms'
                                  : '—'),
                            ],
                          ),
                          const SizedBox(height: 8),
                          if (models is List && models.isNotEmpty) ...[
                            const Text('模型分布',
                                style: TextStyle(color: Tech.inkFaint, fontSize: 11.5)),
                            const SizedBox(height: 4),
                            for (final m in models.take(6))
                              if (m is Map)
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 2),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(m['modelId']?.toString() ?? '(未命名)',
                                            maxLines: 1, overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(color: Tech.inkDim, fontSize: 11.5)),
                                      ),
                                      Text(_fmtTokens(m['totalTokens'] as num? ?? 0),
                                          style: const TextStyle(color: Tech.ink, fontSize: 11.5)),
                                      if (m['share'] is num)
                                        SizedBox(
                                          width: 52,
                                          child: Text(
                                              '${((m['share'] as num) * 100).toStringAsFixed(0)}%',
                                              textAlign: TextAlign.right,
                                              style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5)),
                                        ),
                                    ],
                                  ),
                                ),
                          ],
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statCard(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1), width: 0.7),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Tech.inkFaint, fontSize: 9.5)),
          const SizedBox(height: 2),
          Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Tech.ink, fontSize: 13, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
// 设备 / 子智能体 / 链路诊断 sheets
// ═══════════════════════════════════════════════════════════════════════════

/// 协议步骤诊断：relay → bootstrap → bridge → handshake → tasks →
/// sessions-index 每步的状态，加最近日志（可复制）。
Future<void> _showLinkDiagnostics(BuildContext context, ZcodeAdapter zc) {
  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => AnimatedBuilder(
      animation: zc,
      builder: (ctx, _) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                const Expanded(
                  child: Text('ZCode 远控链路诊断',
                      style: TextStyle(
                          color: Tech.ink, fontSize: 16, fontWeight: FontWeight.w700)),
                ),
                TextButton(
                  onPressed: () {
                    final text = StringBuffer()
                      ..writeln('phase: ${zc.linkPhase} ${zc.linkPhaseDetail ?? ''}')
                      ..writeln('relay: ${zc.relayStateName}')
                      ..writeln('sessionRows: ${zc.sessionRowCount}')
                      ..writeln('--- steps ---');
                    for (final s in zc.linkSteps) {
                      text.writeln('${s.at.toIso8601String()} [${s.name}] ${s.state.name} ${s.detail}');
                    }
                    text.writeln('--- log ---');
                    text.writeln(zc.debugLog().join('\n'));
                    Clipboard.setData(ClipboardData(text: text.toString()));
                    ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(content: Text('诊断信息已复制')));
                  },
                  child: const Text('复制', style: TextStyle(fontSize: 12.5)),
                ),
              ]),
              const SizedBox(height: 4),
              Text(
                '阶段：${zc.linkPhase}  ·  relay：${zc.relayStateName}  ·  会话：${zc.sessionRowCount}',
                style: const TextStyle(color: Tech.inkDim, fontSize: 12),
              ),
              if (zc.linkPhaseDetail != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(zc.linkPhaseDetail!,
                      style: const TextStyle(color: Tech.warn, fontSize: 12)),
                ),
              const SizedBox(height: 10),
              const Text('协议步骤',
                  style: TextStyle(color: Tech.inkFaint, fontSize: 11.5)),
              const SizedBox(height: 4),
              if (zc.linkSteps.isEmpty)
                const Text('（尚无步骤：进入 paired 后开始引导）',
                    style: TextStyle(color: Tech.inkFaint, fontSize: 12))
              else
                for (final s in zc.linkSteps.reversed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2.5),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(
                        switch (s.state) {
                          ZcodeLinkState.ok => Icons.check_circle_outline_rounded,
                          ZcodeLinkState.failed => Icons.cancel_outlined,
                          ZcodeLinkState.pending => Icons.timelapse_rounded,
                        },
                        size: 14,
                        color: switch (s.state) {
                          ZcodeLinkState.ok => Tech.ok,
                          ZcodeLinkState.failed => Tech.bad,
                          ZcodeLinkState.pending => const Color(0xFF38BDF8),
                        },
                      ),
                      const SizedBox(width: 8),
                      SizedBox(
                        width: 92,
                        child: Text('${s.name}\n${_hms(s.at)}',
                            style: const TextStyle(
                                color: Tech.inkDim, fontSize: 11, height: 1.3)),
                      ),
                      Expanded(
                        child: Text(s.detail,
                            style: const TextStyle(
                                color: Tech.ink, fontSize: 11.5, height: 1.3)),
                      ),
                    ]),
                  ),
              const SizedBox(height: 10),
              const Text('最近日志',
                  style: TextStyle(color: Tech.inkFaint, fontSize: 11.5)),
              const SizedBox(height: 4),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectionArea(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final line in zc.debugLog().reversed.take(80).toList().reversed)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 1),
                            child: Text(line,
                                style: const TextStyle(
                                    color: Tech.inkDim,
                                    fontSize: 10,
                                    fontFamily: 'monospace',
                                    height: 1.3)),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

String _hms(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}:${t.second.toString().padLeft(2, '0')}';

Future<void> _showDevices(BuildContext context, AppController controller) {
  final zc = controller.zcode;
  return showModalBottomSheet(
    context: context,
    builder: (ctx) => AnimatedBuilder(
      animation: controller,
      builder: (ctx, _) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.all(16),
          children: [
            const Text('设备（多端配对管理）',
                style: TextStyle(color: Tech.ink, fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            for (final d in controller.devices)
              ListTile(
                leading: Icon(
                  Icons.devices_rounded,
                  color: d.id == zc.activeDeviceId ? const Color(0xFF38BDF8) : Tech.inkDim,
                  size: 20,
                ),
                title: Text(d.label, style: const TextStyle(color: Tech.ink, fontSize: 13.5)),
                subtitle: d.id == zc.activeDeviceId
                    ? const Text('当前连接', style: TextStyle(color: Tech.inkFaint, fontSize: 11))
                    : null,
                trailing: PopupMenuButton<String>(
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'switch', child: Text('切换到此设备')),
                    PopupMenuItem(value: 'forget', child: Text('忘记此设备')),
                  ],
                  onSelected: (v) async {
                    if (v == 'switch') await zc.switchDevice(d.id);
                    if (v == 'forget') await zc.forgetDevice(d.id);
                  },
                ),
              ),
            if (controller.devices.isEmpty)
              const Text('暂无保存的设备（配对后自动保存，凭据加密）',
                  style: TextStyle(color: Tech.inkFaint, fontSize: 12)),
          ],
        ),
      ),
    ),
  );
}

void _showSubagents(BuildContext context, String? active, ZcodeAdapter zc) {
  final state = active == null ? null : zc.v4StateOf(active);
  final subs = state?.subagents;
  showModalBottomSheet(
    context: context,
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(16),
        children: [
          const Text('子智能体',
              style: TextStyle(color: Tech.ink, fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          if (subs == null || subs.isEmpty)
            const Text('（本会话暂无子智能体）', style: TextStyle(color: Tech.inkFaint, fontSize: 12.5))
          else
            Text(const JsonEncoder.withIndent('  ').convert(subs),
                style: const TextStyle(color: Tech.inkDim, fontSize: 11, fontFamily: 'monospace')),
        ],
      ),
    ),
  );
}
