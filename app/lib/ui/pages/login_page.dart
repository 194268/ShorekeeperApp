import 'package:flutter/material.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import '../../state/app_controller.dart';
import '../../theme/glass.dart';
import '../../theme/wave_backdrop.dart';

/// 登录页 —— URL 认证路径（DSH：粘贴启动 URL；ZCode/AG：Phase 2/3 接入）。
class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _urlCtrl = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // DSH 入口默认使用长期 URL（设置页可改；无则留空提示粘贴）
    _urlCtrl.text = widget.controller.dshLongTermUrl ?? '';
  }

  Future<void> _login() async {
    final raw = _urlCtrl.text.trim();
    if (raw.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = await widget.controller.loginDsh(Uri.parse(raw));
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (!r.ok) _error = r.error ?? '登录失败';
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return WaveBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(Icons.waves,
                      size: 72,
                      color: theme.oceanAccent),
                  const SizedBox(height: 8),
                  Text(
                    '守岸人',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '多 Agent 统一平台 · 数据流 × 海浪',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 32),
                  GlassCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(Icons.link, size: 18, color: theme.oceanAccent),
                            const SizedBox(width: 8),
                            Text('连接 DSH', style: theme.textTheme.titleMedium),
                            const Spacer(),
                            StatusPill(state: _statusState(widget.controller.dsh.status.value)),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          '粘贴 DSH 启动 URL（引擎横幅的 dsh web: http://…?token=…）。'
                          '凭据将以 Android Keystore 加密存储，重启自动恢复。',
                          style: theme.textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _urlCtrl,
                          keyboardType: TextInputType.url,
                          maxLines: 2,
                          minLines: 1,
                          decoration: const InputDecoration(
                            hintText: 'http://100.102.28.66:3080/?token=…',
                          ),
                          onSubmitted: (_) => _login(),
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 8),
                          Text(_error!,
                              style: theme.textTheme.bodyMedium
                                  ?.copyWith(color: theme.colorScheme.error)),
                        ],
                        const SizedBox(height: 14),
                        FilledButton.icon(
                          onPressed: _busy ? null : _login,
                          icon: _busy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.sailing),
                          label: Text(_busy ? '正在连接海岸…' : '连接'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Expanded(
                        child: _platformCard(
                          context,
                          'ZCode',
                          _pairStatusLine(widget.controller.zcode.status.value, '粘贴配对 URL + JWT'),
                          enabled: true,
                          onTap: _showZcodeLogin,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: _platformCard(
                          context,
                          'Antigravity',
                          _pairStatusLine(widget.controller.antigravity.status.value,
                              '远控 URL（Chrome 登录）'),
                          enabled: true,
                          onTap: () => _showUrlDialog(
                            title: '连接 Antigravity',
                            hint: 'https://antigravity.google.com/r/<id>',
                            onLogin: (u) => widget.controller.loginAntigravity(u),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _statusState(AdapterStatus s) {
    if (s.link == LinkState.connected) return 'connected';
    if (s.link == LinkState.connecting || s.link == LinkState.reconnecting) {
      return 'connecting';
    }
    return 'disconnected';
  }

  String _pairStatusLine(AdapterStatus s, String fallback) {
    if (s.detail != null && s.detail!.isNotEmpty) return s.detail!;
    return fallback;
  }

  /// ZCode 登录：配对 URL（V2/V1）+ z.ai JWT（OAuth 人工步骤产物，粘贴注入；
  /// docs/phase0/09：redirect_uri 白名单官方持有，App 无法自动截获 code 之外的
  /// 浏览器内 JWT——「打开 z.ai 登录页」提供 Chrome 登录便利，JWT 手工粘贴兜底）。
  Future<void> _showZcodeLogin() async {
    final urlCtrl = TextEditingController();
    final jwtCtrl = TextEditingController();
    final r = await showDialog<AuthResult>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('连接 ZCode'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: urlCtrl,
                keyboardType: TextInputType.url,
                maxLines: 2,
                minLines: 1,
                decoration: const InputDecoration(
                  hintText: 'https://zcode.z.ai/remote/v4?sid=…&mid=…',
                  labelText: '配对 URL',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: jwtCtrl,
                maxLines: 3,
                minLines: 1,
                decoration: const InputDecoration(
                  hintText: '登录 z.ai 后取 localStorage 键 zcodejwttoken 粘贴',
                  labelText: 'z.ai JWT（加密存储）',
                ),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('打开 z.ai 登录页'),
                  onPressed: () => widget.controller.openZaiLogin(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, AuthResult(false)),
            child: const Text('仅配对'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, AuthResult(true)),
            child: const Text('连接'),
          ),
        ],
      ),
    );
    if (r == null) return; // 取消
    final raw = urlCtrl.text.trim();
    if (raw.isNotEmpty) {
      final u = Uri.tryParse(raw);
      if (u != null) await widget.controller.loginZcode(u);
    }
    final jwt = jwtCtrl.text.trim();
    if (jwt.isNotEmpty && mounted) {
      final r2 = await widget.controller.zcodeLoginJwt(jwt);
      if (mounted && !r2.ok) {
        setState(() => _error = r2.error ?? 'JWT 登录失败');
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _showUrlDialog({
    required String title,
    required String hint,
    required Future<AuthResult> Function(Uri) onLogin,
  }) async {
    final ctrl = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(hint, style: Theme.of(ctx).textTheme.bodySmall),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              keyboardType: TextInputType.url,
              maxLines: 3,
              minLines: 1,
              autofocus: true,
              decoration: const InputDecoration(hintText: '粘贴 URL…'),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('连接')),
        ],
      ),
    );
    if (raw == null || raw.isEmpty) return;
    final u = Uri.tryParse(raw);
    if (u == null) {
      setState(() => _error = 'URL 不可解析');
      return;
    }
    setState(() => _busy = true);
    final r = await onLogin(u);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = r.ok ? null : (r.error ?? '登录失败');
    });
  }

  Widget _platformCard(BuildContext context, String name, String note,
      {bool enabled = false, VoidCallback? onTap}) {
    final theme = Theme.of(context);
    return GlassCard(
      padding: const EdgeInsets.all(14),
      onTap: enabled ? onTap : null,
      child: Column(
        children: [
          Text(name, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            note,
            style: theme.textTheme.labelSmall,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}
