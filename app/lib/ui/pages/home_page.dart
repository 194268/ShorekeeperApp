import 'package:flutter/material.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import '../../state/app_controller.dart';
import '../../theme/glass.dart';
import '../../theme/wave_backdrop.dart';
import '../../vcp/vcp_bridge_client.dart';
import '../widgets/glm_gauge.dart';
import 'chat_page.dart';
import 'settings_page.dart';
import 'vcp_page.dart';

/// 首页 —— 动态布局：「选择进入的平台」（DSH / ZCode / Antigravity 卡片）+
/// 统一会话列表（搜索/来源筛选/状态标签）。
///
/// 每张平台卡片内含原有功能入口：删除设备/配置、新建会话（ZCode createSession /
/// AG 工作台；DSH 会话由 PC 端发起）、token 计量（DSH=GLM 油表）。
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.controller});

  final AppController controller;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  AgentPlatform? _filter;
  String _query = '';
  final _searchCtrl = TextEditingController();
  GlmUsage? _usage;
  String? _usageNote;

  @override
  void initState() {
    super.initState();
    widget.controller.refreshSessions();
    _loadUsage();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadUsage() async {
    try {
      final u = await widget.controller.vcp.fetchUsage();
      if (mounted) {
        setState(() {
          _usage = u;
          _usageNote = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _usageNote = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final controller = widget.controller;
    var all = controller.sessions;
    if (_query.isNotEmpty) {
      final q = _query.toLowerCase();
      all = all
          .where((s) =>
              s.title.toLowerCase().contains(q) ||
              (s.subtitle ?? '').toLowerCase().contains(q))
          .toList();
    }
    final sessions =
        _filter == null ? all : all.where((s) => s.platform == _filter).toList();
    return WaveBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          flexibleSpace: const GlassChrome(),
          backgroundColor: Colors.transparent,
          title: Text('守岸人', style: theme.textTheme.titleLarge),
          leading: _TailscaleButton(controller: controller),
          actions: [
            IconButton(
              tooltip: '守岸人交流',
              icon: const Icon(Icons.forum_outlined),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => VcpPage(controller: controller),
              )),
            ),
            IconButton(
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => SettingsPage(controller: controller),
              )),
            ),
          ],
        ),
        body: SafeArea(
          child: RefreshIndicator(
            onRefresh: () async {
              await controller.refreshSessions();
              _loadUsage();
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                _PlatformCardsSection(
                  controller: controller,
                  usage: _usage,
                  usageNote: _usageNote,
                  onEnter: (p) => setState(() => _filter = p),
                  onDelete: (p) => _confirmForget(context, p),
                  onNewSession: (p) => _newSession(context, p),
                  onOpenAgWorkbench: () => _openAgWorkbench(context),
                  onProbeAg: () => _probeAg(context),
                ),
                const SizedBox(height: 14),
                _ConnectionPanel(controller: controller),
                const SizedBox(height: 10),
                TextField(
                  controller: _searchCtrl,
                  onChanged: (v) => setState(() => _query = v.trim()),
                  decoration: InputDecoration(
                    hintText: '搜索会话…',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    isDense: true,
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () {
                              _searchCtrl.clear();
                              setState(() => _query = '');
                            },
                          ),
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    _filterChip(context, null, '全部'),
                    _filterChip(context, AgentPlatform.dsh, 'DSH'),
                    _filterChip(context, AgentPlatform.zcode, 'ZCode'),
                    _filterChip(context, AgentPlatform.antigravity, 'AG'),
                  ],
                ),
                const SizedBox(height: 6),
                if (controller.loadingSessions && sessions.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (sessions.isEmpty)
                  _empty(context)
                else
                  for (final s in sessions) ...[
                    _sessionTile(context, s),
                    const SizedBox(height: 10),
                  ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _filterChip(BuildContext context, AgentPlatform? p, String label) {
    final theme = Theme.of(context);
    final selected = _filter == p;
    return FilterChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => setState(() => _filter = p),
      showCheckmark: false,
      labelPadding: const EdgeInsets.symmetric(horizontal: 10),
      visualDensity: VisualDensity.compact,
      selectedColor: theme.oceanAccent.withValues(alpha: 0.25),
      side: BorderSide(
        color: selected
            ? theme.oceanAccent
            : theme.oceanInkSub.withValues(alpha: 0.3),
      ),
      labelStyle: TextStyle(
        color: selected ? theme.oceanAccent : theme.oceanInkSub,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
      ),
    );
  }

  Widget _empty(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(28),
      child: Column(
        children: [
          Icon(Icons.inbox_outlined, size: 44, color: theme.oceanInkSub),
          const SizedBox(height: 10),
          Text('暂无会话 —— 从 PC 端发起一次对话试试',
              style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }

  Widget _sessionTile(BuildContext context, AgentSessionSummary s) {
    final theme = Theme.of(context);
    return GlassCard(
      accent: theme.platformAccent(s.platform),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ChatPage(controller: widget.controller, session: s),
      )),
      child: Row(
        children: [
          _platformBadge(context, s.platform),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  s.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 2),
                Text(
                  '${s.platform.label} · ${_relative(s.lastActiveAt)}',
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          _statusTag(context, s),
        ],
      ),
    );
  }

  Widget _statusTag(BuildContext context, AgentSessionSummary s) {
    final theme = Theme.of(context);
    if (s.running) return const StatusPill(state: 'connecting', label: '运行中');
    if (s.status == SessionStatus.waitingApproval) {
      return const StatusPill(state: 'reconnecting', label: '待审批');
    }
    if (s.status == SessionStatus.completed) {
      return Text('完成', style: theme.textTheme.labelSmall);
    }
    if (s.status == SessionStatus.error) {
      return Text('出错',
          style: theme.textTheme.labelSmall
              ?.copyWith(color: theme.colorScheme.error));
    }
    return Text('›', style: theme.textTheme.titleLarge
        ?.copyWith(color: theme.oceanInkSub));
  }

  Widget _platformBadge(BuildContext context, AgentPlatform p) {
    final theme = Theme.of(context);
    final color = theme.platformAccent(p);
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.14),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Icon(platformIcon(p), color: color, size: 22),
    );
  }

  String _relative(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return '刚刚';
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟前';
    if (d.inHours < 24) return '${d.inHours} 小时前';
    return '${d.inDays} 天前';
  }

  // ---- 卡片动作 ----

  Future<void> _confirmForget(BuildContext context, AgentPlatform p) async {
    final controller = widget.controller;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除 ${platformName(p)} 设备/配置？'),
        content: const Text('将删除该平台的加密凭据与配对信息，需要重新配对。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final devices = await controller.adapterFor(p)?.listDevices() ?? const [];
    for (final d in devices) {
      await controller.adapterFor(p)?.forgetDevice(d.id);
    }
    await controller.refreshSessions();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${platformName(p)} 配置已删除')));
    }
  }

  Future<void> _newSession(BuildContext context, AgentPlatform p) async {
    final controller = widget.controller;
    switch (p) {
      case AgentPlatform.zcode:
        final text = await _promptText(context, '新建 ZCode 会话',
            hint: '首条消息（将经 createSession 发起）');
        if (text == null || text.isEmpty) return;
        try {
          await controller.zcode.sendMessage('', text);
          if (context.mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(const SnackBar(content: Text('会话已发起，列表稍后刷新')));
          }
          await controller.refreshSessions();
        } catch (e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text('发起失败：$e')));
          }
        }
      case AgentPlatform.antigravity:
        await _openAgWorkbench(context);
      case AgentPlatform.dsh:
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('DSH 会话在 PC 端发起——手机侧实时跟进与对话')));
        }
    }
  }

  Future<String?> _promptText(BuildContext context, String title,
      {String hint = ''}) async {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLines: 3,
          minLines: 1,
          decoration: InputDecoration(hintText: hint),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('发送')),
        ],
      ),
    );
  }

  Future<void> _openAgWorkbench(BuildContext context) async {
    final r = await widget.controller.antigravity.openWorkbench();
    if (context.mounted && !r.ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('打开失败：${r.error}')));
    }
  }

  Future<void> _probeAg(BuildContext context) async {
    final r = await widget.controller.antigravity.probeInstance();
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(r.detail)));
    }
  }
}

String platformName(AgentPlatform p) => switch (p) {
      AgentPlatform.dsh => 'DSH',
      AgentPlatform.zcode => 'ZCode',
      AgentPlatform.antigravity => 'Antigravity',
    };

IconData platformIcon(AgentPlatform p) => switch (p) {
      AgentPlatform.dsh => Icons.sailing,
      AgentPlatform.zcode => Icons.terminal,
      AgentPlatform.antigravity => Icons.auto_awesome,
    };

/// 「选择进入的平台」卡片区。
class _PlatformCardsSection extends StatelessWidget {
  const _PlatformCardsSection({
    required this.controller,
    required this.usage,
    required this.usageNote,
    required this.onEnter,
    required this.onDelete,
    required this.onNewSession,
    required this.onOpenAgWorkbench,
    required this.onProbeAg,
  });

  final AppController controller;
  final GlmUsage? usage;
  final String? usageNote;
  final void Function(AgentPlatform) onEnter;
  final void Function(AgentPlatform) onDelete;
  final void Function(AgentPlatform) onNewSession;
  final VoidCallback onOpenAgWorkbench;
  final VoidCallback onProbeAg;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8, left: 2),
          child: Text('选择进入的平台', style: theme.textTheme.titleMedium),
        ),
        _PlatformCard(
          controller: controller,
          platform: AgentPlatform.dsh,
          meter: _DshMeter(usage: usage, usageNote: usageNote),
          actions: [
            (Icons.list_alt, '进入会话', () => onEnter(AgentPlatform.dsh)),
            (Icons.add_comment_outlined, '新建会话', () => onNewSession(AgentPlatform.dsh)),
            (Icons.delete_outline, '删除配置', () => onDelete(AgentPlatform.dsh)),
          ],
        ),
        const SizedBox(height: 10),
        _PlatformCard(
          controller: controller,
          platform: AgentPlatform.zcode,
          meter: const _ZcodeMeter(),
          actions: [
            (Icons.list_alt, '进入会话', () => onEnter(AgentPlatform.zcode)),
            (Icons.add_comment_outlined, '新建会话', () => onNewSession(AgentPlatform.zcode)),
            (Icons.delete_outline, '删除设备', () => onDelete(AgentPlatform.zcode)),
          ],
        ),
        const SizedBox(height: 10),
        _PlatformCard(
          controller: controller,
          platform: AgentPlatform.antigravity,
          meter: const _AgMeter(),
          actions: [
            (Icons.open_in_new, '打开工作台', onOpenAgWorkbench),
            (Icons.radar, '验证登录态', onProbeAg),
            (Icons.delete_outline, '删除配置', () => onDelete(AgentPlatform.antigravity)),
          ],
        ),
      ],
    );
  }
}

class _PlatformCard extends StatelessWidget {
  const _PlatformCard({
    required this.controller,
    required this.platform,
    required this.actions,
    required this.meter,
  });

  final AppController controller;
  final AgentPlatform platform;
  final List<(IconData, String, VoidCallback)> actions;
  final Widget meter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final adapter = controller.adapterFor(platform);
    final accent = theme.platformAccent(platform);
    return GlassCard(
      accent: accent,
      onTap: actions.firstOrNull?.$3,
      padding: const EdgeInsets.all(14),
      child: AnimatedBuilder(
        animation: Listenable.merge(<Listenable?>[
          if (adapter != null) adapter as Listenable,
          controller,
        ]),
        builder: (context, _) {
          final status = adapter?.status.value;
          final state = status == null
              ? 'disconnected'
              : (status.link == LinkState.connected
                  ? 'connected'
                  : (status.link == LinkState.connecting ||
                          status.link == LinkState.reconnecting
                      ? 'connecting'
                      : 'disconnected'));
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [
                          accent.withValues(alpha: 0.35),
                          accent.withValues(alpha: 0.12),
                        ],
                      ),
                      border: Border.all(color: accent.withValues(alpha: 0.5)),
                    ),
                    child: Icon(platformIcon(platform), size: 20, color: accent),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(platformName(platform),
                        style: theme.textTheme.titleMedium),
                  ),
                  StatusPill(state: state),
                ],
              ),
              if (status?.detail != null && status!.detail!.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(status.detail!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall),
              ],
              const SizedBox(height: 10),
              meter,
              const SizedBox(height: 12),
              Row(
                children: [
                  for (final (i, (icon, label, onTap)) in actions.indexed) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        icon: Icon(icon, size: 15),
                        label: Text(label,
                            style: theme.textTheme.labelSmall,
                            overflow: TextOverflow.ellipsis),
                        onPressed: onTap,
                      ),
                    ),
                  ],
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// DSH 油表（GLM Coding Plan 桥投影）。
class _DshMeter extends StatelessWidget {
  const _DshMeter({required this.usage, required this.usageNote});
  final GlmUsage? usage;
  final String? usageNote;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (usage != null) return GlmGauge(usage: usage!, compact: true);
    return Text('GLM 油表：${usageNote ?? '读取中…'}',
        style: theme.textTheme.labelSmall);
  }
}

/// ZCode 上下文用量（V4 usage 投影；未连接显示占位）。
class _ZcodeMeter extends StatelessWidget {
  const _ZcodeMeter();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text('token 计量：会话打开后显示上下文用量',
        style: theme.textTheme.labelSmall);
  }
}

/// AG 用量（无第三方配额 API —— 05 §3）。
class _AgMeter extends StatelessWidget {
  const _AgMeter();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text('配额：工作台内查看（Google 会话托管）',
        style: theme.textTheme.labelSmall);
  }
}

/// Tailscale 跳转按钮 —— legacy MainActivity 引导页同款行为：
/// 双发行版探测（官方/Play com.tailscale.ipn / F-Droid io.tailscale.ipn）并拉起。
class _TailscaleButton extends StatelessWidget {
  const _TailscaleButton({required this.controller});

  final AppController controller;

  Future<void> _launch(BuildContext context) async {
    final r = await controller.guard.launchTailscale();
    if (!context.mounted) return;
    final msg = r.startsWith('launched:')
        ? '已拉起 Tailscale，连接后回到守岸人'
        : '未检测到 Tailscale，请先安装';
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: '打开 Tailscale',
      icon: const Icon(Icons.lan_outlined),
      onPressed: () => _launch(context),
    );
  }
}

/// 连接状态面板 —— 三平台各行，波浪脉冲指示。
class _ConnectionPanel extends StatelessWidget {
  const _ConnectionPanel({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: AnimatedBuilder(
        animation: Listenable.merge(<Listenable?>[
          controller.dsh,
          controller.zcode,
          controller.antigravity,
          controller.guard.bridgeOnline,
        ]),
        builder: (context, _) {
          final rows = <(IconData, AgentAdapter)>[
            (Icons.sailing, controller.dsh),
            (Icons.terminal, controller.zcode),
            (Icons.auto_awesome, controller.antigravity),
          ];
          return Column(
            children: [
              for (final (icon, adapter) in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Icon(icon, size: 16, color: theme.platformAccent(adapter.platform)),
                      const SizedBox(width: 8),
                      Text(platformName(adapter.platform),
                          style: theme.textTheme.titleSmall),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          adapter.status.value.detail ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall,
                        ),
                      ),
                      StatusPill(state: _stateOf(adapter.status.value)),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: '重连/刷新',
                        icon: Icon(
                          _stateOf(adapter.status.value) == 'disconnected'
                              ? Icons.refresh
                              : Icons.circle_outlined,
                          size: 16,
                          color: theme.oceanInkSub,
                        ),
                        onPressed: () async {
                          switch (adapter.platform) {
                            case AgentPlatform.dsh:
                              await controller.dsh.restoreOnBoot();
                            case AgentPlatform.zcode:
                              await controller.zcode.restoreOnBoot();
                            case AgentPlatform.antigravity:
                              await controller.antigravity.probeInstance();
                          }
                          controller.refreshSessions();
                        },
                      ),
                    ],
                  ),
                ),
              // VCP 桥在线行（legacy 守听的可视化）
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Icon(Icons.sensor_occupied_outlined,
                        size: 16, color: theme.oceanAccent),
                    const SizedBox(width: 8),
                    Text('VCP 桥', style: theme.textTheme.titleSmall),
                    const SizedBox(width: 12),
                    Expanded(
                        child: Text('守听 ${controller.guard.bridgeOnline.value ? "在线" : "离线"}',
                            style: theme.textTheme.labelSmall)),
                    StatusPill(
                      state: controller.guard.bridgeOnline.value
                          ? 'connected'
                          : 'disconnected',
                      label: controller.guard.bridgeOnline.value ? '在线' : '离线',
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  String _stateOf(AdapterStatus s) {
    if (s.auth == AuthState.authenticated && s.link == LinkState.connected) {
      return 'connected';
    }
    if (s.link == LinkState.connecting || s.link == LinkState.reconnecting) {
      return 'connecting';
    }
    return 'disconnected';
  }
}
