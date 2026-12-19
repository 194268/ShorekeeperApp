import 'package:flutter/material.dart';

import '../../theme/ocean_tokens.dart';
import '../../vcp/vcp_bridge_client.dart';

/// GLM 油表 —— 5h/周窗口用量条 + 月度配对额度（legacy 桥 /api/usage 投影）。
///
/// 视觉：海浪主题内的横向液位条；剩余量越低颜色越向琥珀/珊瑚偏移。
class GlmGauge extends StatelessWidget {
  const GlmGauge({super.key, required this.usage, this.compact = false});

  final GlmUsage usage;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.local_gas_station_outlined,
                size: compact ? 14 : 16, color: theme.oceanAccent),
            const SizedBox(width: 6),
            Text('GLM 油表',
                style: (compact ? theme.textTheme.labelSmall : theme.textTheme.titleSmall)
                    ?.copyWith(fontWeight: FontWeight.w600)),
            const Spacer(),
            if (usage.level.isNotEmpty)
              Text('plan ${usage.level}', style: theme.textTheme.labelSmall),
          ],
        ),
        const SizedBox(height: 6),
        for (final w in usage.windows) ...[
          _WindowBar(
            label: w.label,
            percentage: w.percentage,
            compact: compact,
            reset: w.nextResetTime,
          ),
          SizedBox(height: compact ? 4 : 6),
        ],
        if (usage.monthly != null)
          Text(
            '月度 ${usage.monthly!.used} / ${usage.monthly!.limit} 次',
            style: theme.textTheme.labelSmall,
          ),
      ],
    );
  }
}

class _WindowBar extends StatelessWidget {
  const _WindowBar({
    required this.label,
    required this.percentage,
    required this.compact,
    required this.reset,
  });

  final String label;
  final double percentage;
  final bool compact;
  final DateTime reset;

  Color _color(BuildContext context) {
    final theme = Theme.of(context);
    if (percentage >= 90) return OceanTokens.stateBroken;
    if (percentage >= 70) return OceanTokens.stateConnecting;
    return theme.oceanAccent;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = _color(context);
    return Row(
      children: [
        SizedBox(
          width: compact ? 52 : 64,
          child: Text(label,
              style: theme.textTheme.labelSmall?.copyWith(fontSize: 11)),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: Stack(
              children: [
                Container(
                  height: compact ? 6 : 8,
                  color: theme.oceanInkSub.withValues(alpha: 0.14),
                ),
                FractionallySizedBox(
                  widthFactor: (percentage / 100).clamp(0.02, 1.0),
                  child: Container(
                    height: compact ? 6 : 8,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [color.withValues(alpha: 0.65), color],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 38,
          child: Text('${percentage.toStringAsFixed(0)}%',
              textAlign: TextAlign.right,
              style: theme.textTheme.labelSmall?.copyWith(color: color)),
        ),
      ],
    );
  }
}
