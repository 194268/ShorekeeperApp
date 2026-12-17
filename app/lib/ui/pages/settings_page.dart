import 'package:flutter/material.dart';

import '../../state/app_controller.dart';
import '../../theme/glass.dart';
import '../../theme/wave_backdrop.dart';

/// 设置页 —— 登出/清除凭据/调试日志。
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
        appBar: AppBar(title: Text('设置', style: theme.textTheme.titleMedium)),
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
