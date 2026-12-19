import 'package:flutter/material.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import '../../state/app_controller.dart';
import '../../theme/glass.dart';
import '../../theme/ocean_tokens.dart';
import '../../theme/wave_backdrop.dart';

/// 设置页 —— 守听服务（legacy 迁移）/ 登出 / 清除凭据。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return WaveBackdrop(
      animating: false,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          flexibleSpace: const GlassChrome(),
          backgroundColor: Colors.transparent,
          title: Text('设置', style: theme.textTheme.titleMedium),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              GlassCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('凭据', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Text(
                      'DSH 凭据以 Android Keystore（AES/GCM）加密存储，重启自动恢复。'
                      '登出会彻底删除本平台密文；清除全部凭据会删除所有平台。',
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.logout),
                            label: const Text('登出 DSH'),
                            onPressed: () async {
                              await controller.logoutDsh();
                              if (context.mounted) {
                                Navigator.of(context).popUntil((r) => r.isFirst);
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: Icon(Icons.delete_forever,
                                color: theme.colorScheme.error),
                            label: Text('清除全部凭据',
                                style: TextStyle(color: theme.colorScheme.error)),
                            onPressed: () async {
                              final ok = await showDialog<bool>(
                                context: context,
                                builder: (ctx) => AlertDialog(
                                  title: const Text('清除全部凭据？'),
                                  content: const Text(
                                      '将删除所有平台的加密凭据，需要重新扫码/粘贴 URL 登录。'),
                                  actions: [
                                    TextButton(
                                        onPressed: () => Navigator.pop(ctx, false),
                                        child: const Text('取消')),
                                    FilledButton(
                                        onPressed: () => Navigator.pop(ctx, true),
                                        child: const Text('清除')),
                                  ],
                                ),
                              );
                              if (ok == true) {
                                await controller.wipeAllCredentials();
                                if (context.mounted) {
                                  Navigator.of(context).popUntil((r) => r.isFirst);
                                }
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _DshLongTermCard(controller: controller),
              const SizedBox(height: 16),
              _GuardCard(controller: controller),
              const SizedBox(height: 16),
  GlassCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('关于', style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(
          '守岸人 shorekeeper_app 0.4.0 · Phase 1\n'
          'DSH 远程连接已就绪；ZCode（Phase 2）与 Antigravity（Phase 3）接入中。\n'
          '数据主权在 PC：App 是统一控制视图。',
          style: theme.textTheme.bodyMedium,
        ),
      ],
    ),
  ),
            ],
          ),
        ),
      ),
    );
  }
}

/// DSH 长期 URL 卡 —— Tailscale 直连形态持久化：填一次，重启自动恢复。
class _DshLongTermCard extends StatefulWidget {
  const _DshLongTermCard({required this.controller});

  final AppController controller;

  @override
  State<_DshLongTermCard> createState() => _DshLongTermCardState();
}

class _DshLongTermCardState extends State<_DshLongTermCard> {
  final _ctrl = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _ctrl.text = widget.controller.dshLongTermUrl ?? '';
  }

  AppController get _c => widget.controller;

  Future<void> _save() async {
    await _c.setDshLongTermUrl(_ctrl.text);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('长期 URL 已加密保存（重启自动恢复）')));
    }
  }

  Future<void> _connectNow() async {
    setState(() => _busy = true);
    await _c.setDshLongTermUrl(_ctrl.text);
    final r = await _c.connectDshLongTerm();
    if (mounted) {
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(r.ok ? 'DSH 已连接（长期 URL）' : '连接失败：${r.error}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final connected = _c.dsh.status.value.link == LinkState.connected;
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.sailing, size: 18, color: theme.oceanAccent),
              const SizedBox(width: 8),
              Text('DSH 长期 URL', style: theme.textTheme.titleMedium),
              const Spacer(),
              StatusPill(
                state: connected ? 'connected' : 'disconnected',
                label: connected ? '已连接' : '未连接',
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '填 Tailscale 直连地址即可长期使用（如 http://100.102.28.66:3081/?token=…）。'
            '整串含 token 加密存储；重启后 cookie 失效时自动用它重登，无需重复粘贴。',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _ctrl,
            keyboardType: TextInputType.url,
            maxLines: 2,
            minLines: 1,
            decoration: const InputDecoration(
              hintText: 'http://100.102.28.66:3081/?token=…',
              labelText: '长期 URL',
            ),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              FilledButton.icon(
                onPressed: _busy ? null : _connectNow,
                icon: _busy
                    ? const SizedBox(
                        width: 14, height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.sailing, size: 18),
                label: const Text('立即连接'),
              ),
              const SizedBox(width: 10),
              OutlinedButton(onPressed: _save, child: const Text('保存')),
              const Spacer(),
              TextButton(
                onPressed: () async {
                  await _c.setDshLongTermUrl(null);
                  if (mounted) _ctrl.clear();
                },
                child: const Text('清除'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 守听服务卡 —— legacy KeepAliveService 的用户面：桥 URL 覆盖、探针、Tailscale。
class _GuardCard extends StatefulWidget {
  const _GuardCard({required this.controller});

  final AppController controller;

  @override
  State<_GuardCard> createState() => _GuardCardState();
}

class _GuardCardState extends State<_GuardCard> {
  final _urlCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  bool? _probeOk;
  bool _probing = false;

  @override
  void initState() {
    super.initState();
    _urlCtrl.text = widget.controller.bridgeUrlOverride ?? '';
    _tokenCtrl.text = widget.controller.bridgeToken ?? '';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 只初始化一次文本框，避免重建覆盖输入
  }

  AppController get _controller => widget.controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bridgeOnline = _controller.guard.bridgeOnline.value;
    final host = Uri.tryParse(_controller.dsh.debugBaseUrl ?? '')?.host ?? '';
    return GlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.notifications_active_outlined,
                  size: 18, color: theme.oceanAccent),
              const SizedBox(width: 8),
              Text('守听服务', style: theme.textTheme.titleMedium),
              const Spacer(),
              StatusPill(
                state: bridgeOnline ? 'connected' : 'disconnected',
                label: bridgeOnline ? '桥在线' : '桥离线',
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '后台 SSE 守听（legacy 直迁）：回复完成/断线补课/跨话题通知。'
            '桥地址默认取 DSH 主机 :7777，可覆盖。',
            style: theme.textTheme.bodyMedium,
          ),
          if (host.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('DSH 主机：$host', style: theme.textTheme.labelSmall),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _urlCtrl,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              hintText: 'http://<DSH主机>:7777/api/events（留空 = 自动派生）',
              labelText: '桥 SSE URL 覆盖',
            ),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _tokenCtrl,
            obscureText: true,
            decoration: const InputDecoration(
              hintText: 'skweb.config.json token 非空时填写（加密存储）',
              labelText: '桥鉴权 token（可选）',
            ),
            onSubmitted: (_) => _save(),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              OutlinedButton.icon(
                icon: _probing
                    ? const SizedBox(
                        width: 14, height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.radar, size: 18),
                label: const Text('探测桥'),
                onPressed: _probing ? null : _probe,
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                icon: const Icon(Icons.open_in_new, size: 18),
                label: const Text('打开 Tailscale'),
                onPressed: () => _controller.guard.launchTailscale(),
              ),
              const Spacer(),
              if (_probeOk != null)
                Icon(
                  _probeOk! ? Icons.check_circle : Icons.cancel,
                  size: 18,
                  color: _probeOk! ? OceanTokens.stateConnected : theme.colorScheme.error,
                ),
            ],
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonal(onPressed: _save, child: const Text('保存桥地址')),
          ),
        ],
      ),
    );
  }

  Future<void> _save() async {
    await _controller.setBridgeUrlOverride(_urlCtrl.text);
    await _controller.setBridgeToken(_tokenCtrl.text);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('桥地址已保存，守听服务已重启')));
    }
  }

  Future<void> _probe() async {
    final host = Uri.tryParse(_controller.dsh.debugBaseUrl ?? '')?.host ??
        Uri.tryParse(_urlCtrl.text)?.host ??
        '';
    setState(() => _probing = true);
    final ok = await _controller.guard.probeBridge(host);
    if (mounted) setState(() { _probing = false; _probeOk = ok; });
  }
}
