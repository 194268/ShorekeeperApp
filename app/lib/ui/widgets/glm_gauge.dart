import 'package:flutter/material.dart';

import '../../theme/ocean_tokens.dart';
import '../../vcp/vcp_bridge_client.dart';

/// GLM 油表 —— 5h/周窗口用量条 + 月度配对额度（legacy 桥 /api/usage 投影）。
///
/// 复测补回的三件事：
/// - 「到什么时间刷新数据」= 每窗口的重置时间（nextResetTime）+ 数据抓取时间；
/// - 收起后不占空间（整条只剩一行胶囊），展开显示完整用量条；
/// - 手动刷新按钮（onRefresh 回调 → 桥 /api/usage?refresh=1）。
class GlmGauge extends StatefulWidget {
  const GlmGauge({
    super.key,
    required this.usage,
    this.compact = false,
    this.onRefresh,
    this.initiallyExpanded = true,
  });

  final GlmUsage usage;
  final bool compact;

  /// 手动刷新（null = 不显示按钮）。
  final VoidCallback? onRefresh;

  final bool initiallyExpanded;

  @override
  State<GlmGauge> createState() => _GlmGaugeState();
}

class _GlmGaugeState extends State<GlmGauge> {
  late bool _expanded = widget.initiallyExpanded;

  /// 「到什么时间刷新数据」：下一窗口重置时刻的本地倒计时文案。
  String _resetLabel(DateTime next) {
    final d = next.difference(DateTime.now());
    if (d.isNegative) return '已过期';
    if (d.inHours >= 24) return '${d.inDays} 天后（${_hm(next)}）';
    if (d.inHours >= 1) return '${d.inHours} 小时 ${d.inMinutes % 60} 分后';
    return '${d.inMinutes} 分钟后';
  }

  String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  /// 数据抓取时刻（刷新时间显示）。
  String _fetchedLabel(DateTime at) {
    final d = DateTime.now().difference(at);
    if (d.inSeconds < 90) return '刚刚更新';
    if (d.inMinutes < 60) return '${d.inMinutes} 分钟前更新';
    if (d.inHours < 24) return '${d.inHours} 小时前更新';
    return '${at.month}/${at.day} 更新';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.oceanAccent;

    if (!_expanded) {
      // 收起态：不占空间 —— 单行胶囊（油量 + 最近窗口% + 下次刷新）
      final w = widget.usage.windows.isEmpty ? null : widget.usage.windows.first;
      return InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => setState(() => _expanded = true),
        child: Row(
          children: [
            Icon(Icons.local_gas_station_outlined, size: 14, color: accent),
            const SizedBox(width: 6),
            Text('GLM 油表',
                style: (widget.compact
                        ? theme.textTheme.labelSmall
                        : theme.textTheme.titleSmall)
                    ?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(width: 8),
            if (w != null)
              Text('${w.label} ${w.percentage.toStringAsFixed(0)}%',
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: accent, fontWeight: FontWeight.w600)),
            const Spacer(),
            if (w != null)
              Text('刷新 ${_resetLabel(w.nextResetTime)}',
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: theme.oceanInkSub)),
            const SizedBox(width: 6),
            Icon(Icons.expand_more, size: 14, color: theme.oceanInkSub),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.local_gas_station_outlined,
                size: widget.compact ? 14 : 16, color: accent),
            const SizedBox(width: 6),
            Text('GLM 油表',
                style: (widget.compact
                        ? theme.textTheme.labelSmall
                        : theme.textTheme.titleSmall)
                    ?.copyWith(fontWeight: FontWeight.w600)),
            const SizedBox(width: 8),
            Text('数据 ${_fetchedLabel(widget.usage.fetchedAt)}',
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.oceanInkSub)),
            const Spacer(),
            // 手动刷新按钮（复测补回）
            if (widget.onRefresh != null)
              _GaugeIconButton(
                tooltip: '刷新油表数据',
                icon: Icons.refresh_rounded,
                onTap: widget.onRefresh!,
              ),
            if (widget.usage.level.isNotEmpty)
              Text('plan ${widget.usage.level}', style: theme.textTheme.labelSmall),
            const SizedBox(width: 6),
            _GaugeIconButton(
              tooltip: '收起',
              icon: Icons.expand_less_rounded,
              onTap: () => setState(() => _expanded = false),
            ),
          ],
        ),
        const SizedBox(height: 6),
        for (final w in widget.usage.windows) ...[
          _WindowBar(
            label: w.label,
            percentage: w.percentage,
            compact: widget.compact,
            reset: w.nextResetTime,
            resetLabel: _resetLabel(w.nextResetTime),
          ),
          SizedBox(height: widget.compact ? 4 : 6),
        ],
        if (widget.usage.monthly != null)
          Text(
            '月度 ${widget.usage.monthly!.used} / ${widget.usage.monthly!.limit} 次',
            style: theme.textTheme.labelSmall,
          ),
      ],
    );
  }
}

class _GaugeIconButton extends StatelessWidget {
  const _GaugeIconButton(
      {required this.tooltip, required this.icon, required this.onTap});

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Icon(icon, size: 15, color: Theme.of(context).oceanInkSub),
        ),
      ),
    );
  }
}

class _WindowBar extends StatelessWidget {
  const _WindowBar({
    required this.label,
    required this.percentage,
    required this.compact,
    required this.reset,
    this.resetLabel,
  });

  final String label;
  final double percentage;
  final bool compact;
  final DateTime reset;

  /// 「到什么时间刷新」文案（复测补回）。
  final String? resetLabel;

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
        if (resetLabel != null) ...[
          const SizedBox(width: 8),
          Text('刷新 $resetLabel',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: theme.oceanInkSub, fontSize: 10)),
        ],
      ],
    );
  }
}
