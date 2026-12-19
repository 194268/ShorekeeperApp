import 'package:flutter/material.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import '../../state/app_controller.dart';
import '../../theme/glass.dart';
import '../../theme/wave_backdrop.dart';
import 'chat_page.dart';
import 'settings_page.dart';
import 'vcp_page.dart';

/// 主页 —— 连接状态面板 + 统一会话列表（三平台合并，来源角标）。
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

  @override
  void initState() {
    super.initState();
    widget.controller.refreshSessions();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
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
    final sessions = _filter == null
        ? all
        : all.where((s) => s.platform == _filter).toList();
    return WaveBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          title: Text('守岸人', style: theme.textTheme.titleLarge),
          leading: _TailscaleButton(controller: controller),
          actions: [
            // 守岸人本体交流（legacy WebView 海岸的 Flutter 化入口）
            IconButton(
              tooltip: '守岸人交流',
              icon: const Icon(Icons.forum_outlined),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => VcpPage(controller: controller),
              )),
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: controller.refreshSessions,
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
          child: Column(
            children: [
              _ConnectionPanel(controller: controller),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                child: TextField(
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
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: Row(
                  children: [
                    _filterChip(context, null, '全部'),
                    const SizedBox(width: 8),
                    _filterChip(context, AgentPlatform.dsh, 'DSH'),
                    const SizedBox(width: 8),
                    _filterChip(context, AgentPlatform.zcode, 'ZCode'),
                    const SizedBox(width: 8),
                    _filterChip(context, AgentPlatform.antigravity, 'AG'),
                  ],
                ),
              ),
              Expanded(
                child: controller.loadingSessions && sessions.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : sessions.isEmpty
                        ? _empty(context)
                        : RefreshIndicator(
                            onRefresh: controller.refreshSessions,
                            child: ListView.separated(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                              itemCount: sessions.length,
                              separatorBuilder: (_, _) => const SizedBox(height: 10),
                              itemBuilder: (context, i) => _sessionTile(context, sessions[i]),
                            ),
                          ),
              ),
            ],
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
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.inbox_outlined, size: 48, color: theme.oceanInkSub),
          const SizedBox(height: 12),
          Text('暂无会话 —— 从 PC 端发起一次对话试试',
              style: theme.textTheme.bodyMedium),
        ],
      ),
    );
  }

  Widget _sessionTile(BuildContext context, AgentSessionSummary s) {
    final theme = Theme.of(context);
    return GlassCard(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ChatPage(
          controller: widget.controller,
          session: s,
        ),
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
                  _relative(s.lastActiveAt),
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (s.running)
            StatusPill(state: 'connecting', label: '运行中')
          else if (s.status == SessionStatus.waitingApproval)
            StatusPill(state: 'reconnecting', label: '待审批')
          else if (s.status == SessionStatus.completed)
            Text('完成', style: theme.textTheme.labelSmall?.copyWith(color: theme.oceanInkSub))
          else if (s.status == SessionStatus.error)
            Text('出错', style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.error))
          else
            Text('›', style: theme.textTheme.titleLarge?.copyWith(color: theme.oceanInkSub)),
        ],
      ),
    );
  }

  Widget _platformBadge(BuildContext context, AgentPlatform p) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.primary;
    final icon = switch (p) {
      AgentPlatform.dsh => Icons.sailing,
      AgentPlatform.zcode => Icons.terminal,
      AgentPlatform.antigravity => Icons.auto_awesome,
    };
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color.withValues(alpha: 0.14),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Icon(icon, color: color, size: 22),
    );
  }

  String _relative(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return '刚刚';
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟前';
    if (d.inHours < 24) return '${d.inHours} 小时前';
    return '${d.inDays} 天前';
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
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: GlassCard(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: AnimatedBuilder(
          animation: Listenable.merge([
            controller.dsh,
            controller.zcode,
            controller.antigravity,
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
                        Icon(icon, size: 16, color: theme.oceanAccent),
                        const SizedBox(width: 8),
                        Text(
                          switch (adapter.platform) {
                            AgentPlatform.dsh => 'DSH',
                            AgentPlatform.zcode => 'ZCode',
                            AgentPlatform.antigravity => 'AG',
                          },
                          style: theme.textTheme.titleSmall,
                        ),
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
                        // 断线行可点 → 立即重连/重试
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          tooltip: _stateOf(adapter.status.value) == 'disconnected'
                              ? '重连'
                              : '刷新',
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
                                await controller.antigravity.restoreOnBoot();
                            }
                            controller.refreshSessions();
                          },
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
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
