import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../design/tech_theme.dart';
import 'mascots.dart';

/// 平台动图吉祥物 —— 复测需求：全部改用 need/ 转换好的 **GIF**（本批替换
/// 上一批的 webp/webm）。Flutter 对 GIF 原生解码，无需 video_player。
///
/// - 洗牌袋随机轮播（不重复抽取）+ 每张停留 5.6~9.8s + 400ms 交叉淡入；
/// - 点击时切「点击回应」专属帧（若有）并停留 2.6s，无专属帧则手动切下一张；
/// - [onNavigate] 提供时（复测 #9）：点击=跳转对应平台（热区交给外层），
///   内部不再抢点击；未提供时维持「点一下切回应帧」的互动。
///
/// 复测 #1/#2（本轮）：**统一视觉尺寸**。素材原始画幅不一致（DSH 竖幅
/// 222×272，ZCode/AG 16:9 横幅，dsh_06 吹风扇也是横幅），旧实现轮播帧走
/// `BoxFit.contain`（横幅按宽度适配 → 人物只占方框一半高）而点击回应帧走
/// `BoxFit.cover`（撑满）→ 「点一下变大、再点变小、变大后只有一张 gif、
/// 轮播到吹风扇变小」。现在所有帧统一走「contain + 逐素材 zoom」管线：
/// zoom 按实测人物包围盒标定（帧中点取样、四角背景色阈值分割），使每个
/// 素材的人物高度都 ≈ DSH 竖幅基准（0.95×框高）——轮播切换与点击切换
/// 都不再改变人物大小。
///
/// 素材清单：assets/mascots/*.gif（见 [_sets]）。
class MascotMedia extends StatefulWidget {
  const MascotMedia({
    super.key,
    required this.mascot,
    this.size = 96,
    this.headOnly = false,
    this.circle = true,
    this.onNavigate,
  });

  final Mascot mascot;
  final double size;

  /// true = 圆形特写裁切（顶栏头像：取画面上部 —— Q 版半身像头部在上 1/3）。
  final bool headOnly;

  /// false = 保留圆角矩形原画幅（星球/登录页大图）。
  final bool circle;

  /// 复测 #9：点击热区 → 导航对应平台；null 时点击=切换回应帧。
  final VoidCallback? onNavigate;

  @override
  State<MascotMedia> createState() => _MascotMediaState();
}

/// 单个素材的取景配置。
///
/// [zoom] = contain 之后的额外放大倍数。标定方法：抽 6 帧取人物包围盒
/// （四角背景色 + 阈值分割），令 人物高度×contain缩放×zoom ≈ 0.95×框高
/// （DSH 竖幅基准实测 0.95~0.99）。所有素材人物中心都在 (0.50, 0.47~0.51)
/// → 居中缩放即可，无需偏移。
class _Gif {
  const _Gif(this.path, {this.zoom = 1.0});
  final String path;
  final double zoom;
}

/// 横幅 16:9 素材的 contain 缩放（高度只有框高 0.5625），按各素材实测
/// 人物占帧高度换算：AG 0.84→zoom 1.95；ZCode 0.88→zoom 1.92；
/// dsh_06 吹风扇 0.78→zoom 2.15。
class _MascotMediaState extends State<MascotMedia> {
  static const _sets = <Mascot, List<_Gif>>{
    Mascot.whale: [
      _Gif('assets/mascots/dsh_01.gif'), // 偷吃零食被抓住（竖幅）
      _Gif('assets/mascots/dsh_02.gif'), // 写代码（竖幅）
      _Gif('assets/mascots/dsh_03.gif'), // 可爱宅舞（竖幅）
      _Gif('assets/mascots/dsh_04.gif'), // 打瞌睡被惊醒（竖幅）
      _Gif('assets/mascots/dsh_05.gif'), // 得意炫耀转圈（竖幅）
      _Gif('assets/mascots/dsh_06.gif', zoom: 2.15), // 风扇前啊啊叫（横幅）
    ],
    Mascot.hachimi: [
      _Gif('assets/mascots/ag_01.gif', zoom: 1.95), // 待机呼吸休闲
      _Gif('assets/mascots/ag_02.gif', zoom: 1.95), // 哈欠连天
      _Gif('assets/mascots/ag_03.gif', zoom: 1.95), // 可爱宅舞
      _Gif('assets/mascots/ag_04.gif', zoom: 1.95), // 余额-分文不剩
      _Gif('assets/mascots/ag_05.gif', zoom: 1.95), // 点击回应-元气挥手
    ],
    Mascot.catfox: [
      _Gif('assets/mascots/zcode_01.gif', zoom: 1.92), // 吃白饭
      _Gif('assets/mascots/zcode_02.gif', zoom: 1.92), // 被吓一跳
      _Gif('assets/mascots/zcode_03.gif', zoom: 1.92), // 被鼠标拖拽悬空反馈
      _Gif('assets/mascots/zcode_04.gif', zoom: 1.92), // 超大伸懒腰
      _Gif('assets/mascots/zcode_05.gif', zoom: 1.92), // 点击回应-害羞惊讶
    ],
  };

  /// 「点击回应」专属素材（无则轮播集兜底）。
  static const _tapResponse = <Mascot, String>{
    Mascot.hachimi: 'assets/mascots/ag_05.gif',
    Mascot.catfox: 'assets/mascots/zcode_05.gif',
  };

  final _rng = math.Random();
  late final List<_Gif> _bag;
  int _index = 0;
  DateTime _nextSwitchAt = DateTime.now();
  bool _showingTap = false;

  @override
  void initState() {
    super.initState();
    _bag = [...(_sets[widget.mascot] ?? const [])]..shuffle(_rng);
    _scheduleNext();
  }

  void _scheduleNext() {
    _nextSwitchAt =
        DateTime.now().add(Duration(milliseconds: 5600 + _rng.nextInt(4200)));
  }

  void _tap() {
    if (widget.onNavigate != null) return; // 复测 #9：导航热区在外层
    final resp = _tapResponse[widget.mascot];
    // 复测 #7：点击必须**每次有不同动作**（DSH 逻辑）。旧实现只要有「点击回应」
    // 专属帧就每次都放同一张 → 用户看到小人永远做同一个动作。
    // 现在：正在放回应帧（或无回应帧）→ 切下一张 gif；否则放回应帧。交替进行。
    if (resp != null && !_showingTap) {
      HapticFeedback.selectionClick();
      setState(() {
        _showingTap = true;
        _nextSwitchAt = DateTime.now().add(const Duration(milliseconds: 2600));
      });
    } else if (_bag.isNotEmpty) {
      HapticFeedback.selectionClick();
      setState(() {
        _showingTap = false;
        _advance();
        _scheduleNext();
      });
    }
  }

  void _advance() {
    if (_bag.isEmpty) return;
    _index = (_index + 1) % _bag.length;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = widget.size;
    final clip = widget.circle
        ? ClipOval(
            child: _body(theme),
          )
        : ClipRRect(
            borderRadius: BorderRadius.circular(size * 0.16),
            child: _body(theme),
          );
    // 复测 #9：onNavigate != null → 不再自带 GestureDetector（透传给外层热区）
    final interactive = widget.onNavigate != null
        ? clip
        : GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _tap,
            child: SizedBox.square(
              dimension: size,
              child: clip,
            ),
          );
    return widget.onNavigate != null
        ? SizedBox.square(dimension: size, child: interactive)
        : interactive;
  }

  Widget _body(ThemeData theme) {
    // 触点回应帧显示期
    if (_showingTap) {
      final resp = _gif(_tapResponse[widget.mascot]);
      if (resp != null) {
        return _fadeWrap(_frame(resp));
      }
    }
    if (_bag.isEmpty) return _fallback(theme);
    // 到点切换（惰性调度：不用 Timer，避免每帧重建时重复排程）
    if (!_showingTap && DateTime.now().isAfter(_nextSwitchAt)) {
      _advance();
      _scheduleNext();
    }
    // 复测 #8：GIF 原生解码循环播放；headOnly 取上部 → 头部特写（顶栏头像
    // 维持 cover 上部取景，不在本轮统一管线内）
    if (widget.headOnly) {
      return _fadeWrap(Image.asset(
        _bag[_index].path,
        fit: BoxFit.cover,
        alignment: Alignment.topCenter,
        gaplessPlayback: true,
      ));
    }
    // 复测 #1/#2：轮播帧与点击回应帧同一条管线（contain + 逐素材 zoom），
    // 任何切换都不再改变人物视觉大小。
    return _fadeWrap(_frame(_bag[_index]));
  }

  _Gif? _gif(String? path) {
    if (path == null) return null;
    for (final g in _bag) {
      if (g.path == path) return g;
    }
    return _Gif(path);
  }

  /// 统一取景管线：contain 放进方框 → 按素材 zoom 放大（paint 期变换），
  /// 溢出部分由外层 ClipOval/ClipRRect 裁掉。
  Widget _frame(_Gif gif) {
    final img = Image.asset(
      gif.path,
      fit: BoxFit.contain,
      alignment: Alignment.center,
      gaplessPlayback: true,
    );
    if (gif.zoom == 1.0) return img;
    return ClipRect(
      child: SizedBox.square(
        dimension: widget.size,
        child: Transform.scale(scale: gif.zoom, child: img),
      ),
    );
  }

  Widget _fadeWrap(Widget child) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOut,
        builder: (context, v, _) => Opacity(opacity: v, child: child),
      );

  Widget _fallback(ThemeData theme) => Container(
        color: theme.colorScheme.primary.withValues(alpha: 0.12),
        alignment: Alignment.center,
        child: Icon(Icons.auto_awesome, size: widget.size * 0.4, color: Tech.inkDim),
      );
}
