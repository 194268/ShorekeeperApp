import 'package:flutter/material.dart';
import 'package:shorekeeper_core/shorekeeper_core.dart';

import '../../theme/ocean_tokens.dart';

/// 统一审批卡片 —— 海浪纹理顶部装饰条 + 风险等级色带 + 允许/拒绝。
/// 三平台同一套样式（docs/phase0/06-ui-theme.md §3）。
class ApprovalCard extends StatelessWidget {
  const ApprovalCard({super.key, required this.request, required this.onDecide});

  final ApprovalRequestEvent request;
  final Future<void> Function(ApprovalOption) onDecide;

  Color _riskColor(ApprovalRisk risk) => switch (risk) {
        ApprovalRisk.low => OceanTokens.accentLight,
        ApprovalRisk.medium => OceanTokens.accent2Light,
        ApprovalRisk.high => const Color(0xFF312E81), // 深靛
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final riskColor = _riskColor(request.risk);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(
            alpha: theme.brightness == Brightness.light ? 0.72 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: riskColor.withValues(alpha: 0.5),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.10),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 海浪纹理装饰条
            SizedBox(
              height: 10,
              child: CustomPaint(painter: _WaveStripePainter(color: riskColor)),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.shield_outlined, size: 16, color: riskColor),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          request.title,
                          style: theme.textTheme.titleMedium
                              ?.copyWith(color: theme.oceanInk),
                        ),
                      ),
                      Text(
                        switch (request.risk) {
                          ApprovalRisk.low => '低风险',
                          ApprovalRisk.medium => '中风险',
                          ApprovalRisk.high => '高风险',
                        },
                        style: theme.textTheme.labelSmall?.copyWith(color: riskColor),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: theme.oceanInkSub.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Text(
                        request.body,
                        style: theme.textTheme.labelSmall
                            ?.copyWith(fontFamily: 'monospace'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      for (final (i, opt) in request.options.indexed) ...[
                        if (i > 0) const SizedBox(width: 8),
                        Expanded(
                          child: opt.kind == ApprovalKind.deny
                              ? OutlinedButton(
                                  onPressed: () => onDecide(opt),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: theme.colorScheme.error,
                                    side: BorderSide(
                                        color: theme.colorScheme.error.withValues(alpha: 0.6)),
                                  ),
                                  child: Text(opt.label),
                                )
                              : (opt.kind == ApprovalKind.allowOnce
                                  ? FilledButton(
                                      onPressed: () => onDecide(opt),
                                      child: Text(opt.label),
                                    )
                                  : OutlinedButton(
                                      onPressed: () => onDecide(opt),
                                      child: Text(opt.label),
                                    )),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// sin 波形装饰条（海浪纹理，一次性绘制无动画）。
class _WaveStripePainter extends CustomPainter {
  _WaveStripePainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..shader = LinearGradient(
        colors: [color.withValues(alpha: 0.85), color.withValues(alpha: 0.45)],
      ).createShader(Offset.zero & size)
      ..style = PaintingStyle.fill;
    final path = Path()..moveTo(0, size.height);
    path.lineTo(0, size.height * 0.5);
    const steps = 24;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = size.width * t;
      final y = size.height * 0.5 + t * 0;
      path.lineTo(x, y + size.height * 0.25 * (1 + (t * 6.28 % 1)));
    }
    path.lineTo(size.width, size.height);
    path.close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_WaveStripePainter old) => old.color != color;
}
