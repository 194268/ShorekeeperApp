import 'package:flutter/material.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import '../../adapters/dsh_adapter.dart';
import '../../design/effects.dart';
import '../../design/tech_background.dart';
import '../../design/tech_theme.dart';
import '../../state/app_controller.dart';
import '../portal_button.dart';

/// 全局设置 Shell —— 暗色科技蓝底；卡片式（凭据 / DSH 地址 / 守听桥 / 关于）。
class SettingsShell extends StatelessWidget {
  const SettingsShell({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return TechBackground(
      intensity: 0.3,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Container(
            decoration: const BoxDecoration(
              color: Color(0xB8030A18),
              border: Border(bottom: BorderSide(color: Color(0x26FFFFFF), width: 0.6)),
            ),
            child: SafeArea(
              bottom: false,
              child: SizedBox(
                height: 52,
                child: Row(
                  children: [
                    SizedBox(width: 12),
                    PortalButton(color: Tech.cyan),
                    SizedBox(width: 12),
                    Text('设置', style: glowTextXT(Tech.cyan, 16)),
                  ],
                ),
              ),
            ),
          ),
        ),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _CredentialsCard(controller: controller),
              const SizedBox(height: 14),
              _DshEndpointCard(controller: controller),
              const SizedBox(height: 14),
              _GuardCard(controller: controller),
              const SizedBox(height: 14),
              const GlassPanel(
                padding: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('关于', style: TextStyle(color: Tech.ink, fontSize: 15, fontWeight: FontWeight.w700)),
                    SizedBox(height: 6),
                    Text(
                      '守岸人 shorekeeper_app 0.4.0 —— 多 Agent 移动端统一平台\n'
                      'DSH（蓝色大肥鱼）/ ZCode（黑猫狐狸娘）/ Antigravity（哈基米）\n'
                      '「时空交汇处」是所有平台的入口；数据主权在桌面端，App 是统一控制视图。',
                      style: TextStyle(color: Tech.inkDim, fontSize: 12.5, height: 1.6),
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

TextStyle glowTextXT(Color c, double size) =>
    TextStyle(color: Tech.ink, fontSize: size, fontWeight: FontWeight.w800,
        shadows: [Shadow(color: c.withValues(alpha: 0.6), blurRadius: 10)]);

// ─────────────────────────────────────────────────────────────────────────────

class _CardHeader extends StatelessWidget {
  const _CardHeader({required this.icon, required this.title, this.trailing});

  final IconData icon;
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 16, color: Tech.cyan),
        const SizedBox(width: 8),
        Text(title, style: const TextStyle(color: Tech.ink, fontSize: 14.5, fontWeight: FontWeight.w700)),
        const Spacer(),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.ok, required this.label});

  final bool ok;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = ok ? Tech.ok : Tech.inkFaint;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: c.withValues(alpha: 0.12),
        border: Border.all(color: c.withValues(alpha: 0.45), width: 0.7),
      ),
      child: Text(label, style: TextStyle(color: c, fontSize: 10.5, fontWeight: FontWeight.w600)),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────

class _CredentialsCard extends StatelessWidget {
  const _CredentialsCard({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _CardHeader(icon: Icons.key_rounded, title: '凭据'),
          const SizedBox(height: 8),
          const Text(
            '各平台凭据以 Android Keystore（AES/GCM）加密存储，重启自动恢复。'
            '「忘记 DSH」删除 DSH 密文；「清除全部」删除所有平台。',
            style: TextStyle(color: Tech.inkDim, fontSize: 12, height: 1.5),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: GlowButton(
                  label: '忘记 DSH',
                  icon: Icons.logout_rounded,
                  color: Tech.inkDim,
                  outlined: true,
                  onPressed: () async {
                    await controller.forgetDsh();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('DSH 地址与凭据已清除')));
                    }
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GlowButton(
                  label: '清除全部凭据',
                  icon: Icons.delete_forever_rounded,
                  color: Tech.bad,
                  outlined: true,
                  onPressed: () async {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('清除全部凭据？'),
                        content: const Text('将删除所有平台的加密凭据，需要重新配对/登录。'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('取消')),
                          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('清除')),
                        ],
                      ),
                    );
                    if (ok == true) {
                      await controller.wipeAllCredentials();
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('已清除全部凭据')));
                      }
                    }
                  },
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DshEndpointCard extends StatefulWidget {
  const _DshEndpointCard({required this.controller});

  final AppController controller;

  @override
  State<_DshEndpointCard> createState() => _DshEndpointCardState();
}

class _DshEndpointCardState extends State<_DshEndpointCard> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.controller.dsh.currentEndpoint ?? '');
  bool _busy = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_ctrl.text.trim().isEmpty) return;
    setState(() => _busy = true);
    final r = await widget.controller.connectDsh(_ctrl.text.trim());
    if (mounted) {
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(r.ok ? 'DSH 已连接（地址已记住）' : '连接失败：${r.error}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final connected = widget.controller.dsh.status.value.link == LinkState.connected;
    return GlassPanel(
      tint: PlatformSkin.dsh.primary,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardHeader(
            icon: Icons.sailing_rounded,
            title: 'DSH 接入地址',
            trailing: _Pill(ok: connected, label: connected ? '已连接' : '未连接'),
          ),
          const SizedBox(height: 8),
          const Text(
            '只填 dshgo 地址（如 http://100.102.28.66:3081），无需 token —— '
            '网关自动完成鉴权；地址持久化，之后进入 DSH 自动连接。',
            style: TextStyle(color: Tech.inkDim, fontSize: 12, height: 1.5),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _ctrl,
            keyboardType: TextInputType.url,
            onSubmitted: (_) => _connect(),
          ),
          const SizedBox(height: 10),
          GlowButton(
            label: _busy ? '连接中…' : '连接',
            icon: Icons.anchor_rounded,
            color: PlatformSkin.dsh.primary,
            busy: _busy,
            onPressed: _connect,
          ),
        ],
      ),
    );
  }
}

class _GuardCard extends StatefulWidget {
  const _GuardCard({required this.controller});

  final AppController controller;

  @override
  State<_GuardCard> createState() => _GuardCardState();
}

class _GuardCardState extends State<_GuardCard> {
  late final TextEditingController _urlCtrl =
      TextEditingController(text: widget.controller.bridgeUrlOverride ?? '');
  late final TextEditingController _tokenCtrl =
      TextEditingController(text: widget.controller.bridgeToken ?? '');
  bool? _probeOk;
  bool _probing = false;

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await widget.controller.setBridgeUrlOverride(_urlCtrl.text);
    await widget.controller.setBridgeToken(_tokenCtrl.text);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('桥地址已保存，守听服务已重启')));
    }
  }

  Future<void> _probe() async {
    final host = Uri.tryParse(widget.controller.dsh.debugBaseUrl ?? '')?.host ??
        Uri.tryParse(_urlCtrl.text)?.host ??
        '';
    setState(() => _probing = true);
    final ok = await widget.controller.guard.probeBridge(host);
    if (mounted) setState(() {
      _probing = false;
      _probeOk = ok;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bridgeOnline = widget.controller.guard.bridgeOnline.value;
    return GlassPanel(
      tint: PlatformSkin.zcode.accent,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardHeader(
            icon: Icons.notifications_active_outlined,
            title: '守听服务（legacy 直迁）',
            trailing: _Pill(ok: bridgeOnline, label: bridgeOnline ? '桥在线' : '桥离线'),
          ),
          const SizedBox(height: 8),
          const Text(
            '后台 SSE 守听：回复完成通知 / 断线补课 / 跨话题通知。'
            '桥地址默认取 DSH 主机 :7777，可覆盖；桥收紧鉴权时填 token（加密存储）。',
            style: TextStyle(color: Tech.inkDim, fontSize: 12, height: 1.5),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _urlCtrl,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(hintText: 'http://<DSH主机>:7777/api/events（留空 = 自动派生）'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _tokenCtrl,
            obscureText: true,
            decoration: const InputDecoration(hintText: '桥鉴权 token（可选，skweb token 非空时填）'),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              GlowButton(
                label: _probing ? '探测中…' : '探测桥',
                icon: Icons.radar_rounded,
                color: Tech.cyan,
                outlined: true,
                busy: _probing,
                onPressed: _probe,
              ),
              const SizedBox(width: 10),
              GlowButton(
                label: '保存',
                icon: Icons.save_outlined,
                color: Tech.ok,
                onPressed: _save,
              ),
              const Spacer(),
              if (_probeOk != null)
                Icon(
                  _probeOk! ? Icons.check_circle_rounded : Icons.cancel_rounded,
                  size: 18,
                  color: _probeOk! ? Tech.ok : Tech.bad,
                ),
            ],
          ),
        ],
      ),
    );
  }
}
