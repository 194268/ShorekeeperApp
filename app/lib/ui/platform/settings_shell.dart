import 'package:flutter/material.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import '../../design/effects.dart';
import '../../design/tech_background.dart';
import '../../design/tech_theme.dart';
import '../../state/app_controller.dart';
import '../portal_button.dart';
import '../toast.dart';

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
              _ConnectionPanel(controller: controller),
              const SizedBox(height: 14),
              _ZcodeConfigCard(controller: controller),
              const SizedBox(height: 14),
              _CredentialsCard(controller: controller),
              const SizedBox(height: 14),
              _DshEndpointCard(controller: controller),
              const SizedBox(height: 14),
              _GuardCard(controller: controller),
              const SizedBox(height: 14),
              _ReplyNotifyCard(controller: controller),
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
                      SkToast.show(context,
                          platform: 'DSH', message: '地址与凭据已清除');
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
                        SkToast.show(context, message: '已清除全部凭据');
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
      SkToast.show(context,
          platform: 'DSH',
          message: r.ok ? '已连接（地址已记住）' : '连接失败：${r.error}',
          error: !r.ok);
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
      SkToast.show(context,
          platform: 'VCP', message: '桥地址已保存，守听服务已重启');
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

// ─────────────────────────────────────────────────────────────────────────────
// 回复完成提醒（复测 #12）：总开关——前台横幅+震动+提示音；后台系统通知
// （DSH/ZCode 走 reply_notify 通道；VCP 后台由原生守听负责）。
// ─────────────────────────────────────────────────────────────────────────────

class _ReplyNotifyCard extends StatelessWidget {
  const _ReplyNotifyCard({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      tint: PlatformSkin.dsh.accent,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const _CardHeader(
                icon: Icons.notifications_rounded,
                title: '回复完成提醒',
              ),
              const Spacer(),
              AnimatedBuilder(
                animation: controller,
                builder: (context, _) => Switch(
                  value: controller.replyNotifyEnabled,
                  activeColor: Tech.cyan,
                  onChanged: (v) => controller.setReplyNotifyEnabled(v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'DSH / ZCode / VCP 会话生成完成时提醒：前台顶部横幅 + 震动 + 提示音，'
            '后台系统通知。AG 在网页面内完成，App 无回复流，不提醒。',
            style: TextStyle(color: Tech.inkDim, fontSize: 12, height: 1.5),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// ZCode 固定配置（复测需求）：配对 URL + z.ai JWT 像 DSH 长期 URL 一样
// 在设置里固定持久化（加密），重启自动恢复直连。
// ─────────────────────────────────────────────────────────────────────────────

class _ZcodeConfigCard extends StatefulWidget {
  const _ZcodeConfigCard({required this.controller});

  final AppController controller;

  @override
  State<_ZcodeConfigCard> createState() => _ZcodeConfigCardState();
}

class _ZcodeConfigCardState extends State<_ZcodeConfigCard> {
  final _url = TextEditingController();
  final _jwt = TextEditingController();
  bool _busy = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    _url.text = await widget.controller.zcode.storedPairUrl();
    _jwt.text = await widget.controller.zcode.storedJwt();
    if (mounted) setState(() => _loaded = true);
  }

  @override
  void dispose() {
    _url.dispose();
    _jwt.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    setState(() => _busy = true);
    await widget.controller.zcode.saveStoredPairUrl(_url.text);
    if (_jwt.text.trim().isNotEmpty) {
      await widget.controller.zcode.saveStoredJwt(_jwt.text);
    }
    final r = await widget.controller.zcode.connectFromStoredConfig();
    if (mounted) {
      setState(() => _busy = false);
      SkToast.show(context,
          platform: 'ZCode',
          message: r.ok ? '已连接（固定配置已记住）' : '连接失败：${r.error ?? '?'}',
          error: !r.ok);
    }
  }

  Future<void> _clear() async {
    await widget.controller.zcode.clearStoredConfig();
    if (mounted) {
      _url.clear();
      _jwt.clear();
      SkToast.show(context, platform: 'ZCode', message: '固定配置已清除');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    return GlassPanel(
      tint: PlatformSkin.zcode.accent,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _CardHeader(
              icon: Icons.dark_mode_outlined, title: 'ZCode 固定配置'),
          const SizedBox(height: 8),
          const Text(
            '配对 URL（/remote/v4?sid=…）与 z.ai JWT 一次配置、加密持久化，'
            'App 重启自动恢复直连 —— 与 DSH 长期地址同款体验。',
            style: TextStyle(color: Tech.inkDim, fontSize: 12, height: 1.5),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _url,
            keyboardType: TextInputType.url,
            style: const TextStyle(color: Tech.ink, fontSize: 12.5),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.qr_code_rounded, size: 18),
              hintText: '远控配对 URL（留空 = 只用 JWT）',
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _jwt,
            obscureText: true,
            style: const TextStyle(color: Tech.ink, fontSize: 12),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.key_rounded, size: 18),
              hintText: 'z.ai JWT（浏览器取 localStorage 键 zcodejwttoken）',
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              GlowButton(
                label: _busy ? '连接中…' : '保存并连接',
                icon: Icons.bolt_rounded,
                color: PlatformSkin.zcode.accent,
                busy: _busy,
                onPressed: _connect,
              ),
              const SizedBox(width: 10),
              GlowButton(
                label: '清除固定配置',
                icon: Icons.delete_outline_rounded,
                color: Tech.inkDim,
                outlined: true,
                onPressed: _clear,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// 连接面板（P2 遗留项收口）：三平台状态一行一个 + 重连按钮
// ─────────────────────────────────────────────────────────────────────────────

class _ConnectionPanel extends StatelessWidget {
  const _ConnectionPanel({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      tint: Tech.cyan,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const _CardHeader(icon: Icons.wifi_rounded, title: '连接面板'),
          const SizedBox(height: 8),
          AnimatedBuilder(
            animation: Listenable.merge([controller, controller.dsh, controller.zcode, controller.antigravity]),
            builder: (context, _) => Column(
              children: [
                _line(context, PlatformSkin.dsh, controller.dsh.status.value, () async {
                  final r = await controller.connectDshStored();
                  if (context.mounted) {
                    SkToast.show(context,
                        platform: 'DSH',
                        message: r.ok ? '已重连' : '重连失败：${r.error}',
                        error: !r.ok);
                  }
                }),
                _line(context, PlatformSkin.zcode, controller.zcode.status.value, () async {
                  final r = await controller.zcode.connectWithStoredJwt();
                  if (context.mounted) {
                    SkToast.show(context,
                        platform: 'ZCode',
                        message: r.ok ? '已重连（JWT）' : '重连失败：${r.error}',
                        error: !r.ok);
                  }
                }),
                _line(context, PlatformSkin.ag, controller.antigravity.status.value, () async {
                  // #17 项 4：AG 唯一路径 = 连接器——重连 = 凭存档自动重连。
                  await controller.antigravity.restoreOnBoot();
                  if (context.mounted) {
                    final c = controller.antigravity.connector;
                    SkToast.show(context,
                        platform: 'AG',
                        message: c.connected
                            ? '连接器已在线'
                            : (c.error ?? '连接器未连接——AG Shell 里填 URL/token'),
                        error: !c.connected);
                  }
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _line(BuildContext context, PlatformSkin skin, AdapterStatus status, VoidCallback onReconnect) {
    final (label, color) = switch (status.link) {
      LinkState.connected => ('已连接', Tech.ok),
      LinkState.connecting => ('连接中', Tech.warn),
      LinkState.reconnecting => ('重连中', Tech.warn),
      LinkState.disconnected => (
          status.auth == AuthState.unauthenticated ? '未配置' : '已断开',
          status.auth == AuthState.unauthenticated ? Tech.inkFaint : Tech.bad),
    };
    // 复测修复「重连按钮左右横跳」：详情固定为第二行、按钮占固定宽度槽位，
    // 任何状态/详情变化都不再挤压横向布局。
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 26,
            height: 26,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: skin.primary.withValues(alpha: 0.15),
              border: Border.all(color: skin.primary.withValues(alpha: 0.45), width: 0.8),
            ),
            child: Text(skin.title.isEmpty ? '?' : skin.title[0],
                style: TextStyle(color: skin.accent, fontSize: 11, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${skin.title} · $label',
                    style: TextStyle(color: color, fontSize: 12.5, fontWeight: FontWeight.w600)),
                if (status.detail != null && status.detail!.isNotEmpty)
                  Text(status.detail!,
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Tech.inkFaint, fontSize: 10.5)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 64,
            child: BouncyPress(
              scale: 0.92,
              onTap: onReconnect,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: skin.primary.withValues(alpha: 0.12),
                  border: Border.all(color: skin.primary.withValues(alpha: 0.5), width: 0.8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.refresh_rounded, size: 13, color: skin.accent),
                    const SizedBox(width: 4),
                    Text('重连', style: TextStyle(color: skin.accent, fontSize: 11.5, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
