import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../design/tech_theme.dart';
import 'mascots.dart';

/// 平台动图吉祥物 —— 复测需求：弃用矢量重绘，改用 need/ 提供的官方动图素材。
///
/// - DSH（whale）与 AG（hachimi）= 一组 **animated WebP**，随机轮播：
///   洗牌袋（不重复抽取）+ 每张停留 7±2s + 400ms 交叉淡入；点击时切「点击回应」
///   专属帧（若有）并停留 2.6s。
/// - ZCode（catfox）= 一组 **webm**（GLM 娘）：`video_player` 循环静音播放，
///   失败（测试/无解码器）时降级为「点击切换」的静态帧序列。
///
/// 素材清单（assets/mascots，文件名为 ascii 重命名）：见 [_sets]。
class MascotMedia extends StatefulWidget {
  const MascotMedia({
    super.key,
    required this.mascot,
    this.size = 96,
    this.headOnly = false,
    this.circle = true,
  });

  final Mascot mascot;
  final double size;

  /// true = 圆形特写裁切（顶栏头像：取画面上部 —— Q 版半身像头部在上 1/3）。
  final bool headOnly;

  /// false = 保留圆角矩形原画幅（星球/登录页大图）。
  final bool circle;

  @override
  State<MascotMedia> createState() => _MascotMediaState();
}

class _MascotMediaState extends State<MascotMedia> {
  static const _sets = <Mascot, List<String>>{
    Mascot.whale: [
      'assets/mascots/dsh_01.webp',
      'assets/mascots/dsh_02.webp',
      'assets/mascots/dsh_03.webp',
      'assets/mascots/dsh_04.webp',
      'assets/mascots/dsh_05.webp',
      'assets/mascots/dsh_06.webp',
    ],
    Mascot.hachimi: [
      'assets/mascots/ag_01.webp',
      'assets/mascots/ag_02.webp',
      'assets/mascots/ag_03.webp',
      'assets/mascots/ag_04.webp',
      'assets/mascots/ag_05.webp', // 点击回应-元气挥手
    ],
    Mascot.catfox: [], // GLM 娘 = webm，见 [_videoSet]
  };

  static const _videoSet = <Mascot, List<String>>{
    Mascot.catfox: [
      'assets/mascots/zcode_01.webm', // 吃白饭
      'assets/mascots/zcode_02.webm', // 被吓一跳
      'assets/mascots/zcode_03.webm', // 被鼠标拖拽悬空反馈
      'assets/mascots/zcode_04.webm', // 超大伸懒腰
    ],
  };

  /// 「点击回应」专属素材（无则轮播集兜底）。
  static const _tapResponse = <Mascot, String>{
    Mascot.hachimi: 'assets/mascots/ag_05.webp',
  };

  final _rng = math.Random();
  late final List<String> _bag;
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
    final resp = _tapResponse[widget.mascot];
    if (resp != null) {
      setState(() {
        _showingTap = true;
        _nextSwitchAt = DateTime.now().add(const Duration(milliseconds: 2600));
      });
    } else if (_bag.isNotEmpty) {
      // 无专属回应帧：手动切下一张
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
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _tap,
      child: SizedBox.square(
        dimension: size,
        child: clip,
      ),
    );
  }

  Widget _body(ThemeData theme) {
    // 触点回应帧显示期
    if (_showingTap) {
      final resp = _tapResponse[widget.mascot];
      if (resp != null) {
        return _fadeWrap(Image.asset(resp, fit: BoxFit.cover, gaplessPlayback: true));
      }
    }
    // webm（GLM 娘）
    final videos = _videoSet[widget.mascot];
    if (videos != null && videos.isNotEmpty) {
      return _VideoLoop(
        sources: videos,
        size: widget.size,
        headOnly: widget.headOnly,
      );
    }
    // webp 随机轮播（洗牌袋 + 到点换帧；headOnly 取上部 → 头部特写）
    if (_bag.isEmpty) return _fallback(theme);
    // 到点切换（惰性调度：不用 Timer，避免每帧重建时重复排程）
    if (!_showingTap && DateTime.now().isAfter(_nextSwitchAt)) {
      _advance();
      _scheduleNext();
    }
    return _fadeWrap(Image.asset(
      _bag[_index],
      fit: widget.headOnly ? BoxFit.cover : BoxFit.contain,
      alignment: widget.headOnly ? Alignment.topCenter : Alignment.center,
      gaplessPlayback: true,
    ));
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

/// webm 循环播放（静音、无控件）；失败时降级为静态首帧占位。
class _VideoLoop extends StatefulWidget {
  const _VideoLoop({
    required this.sources,
    required this.size,
    required this.headOnly,
  });

  final List<String> sources;
  final double size;
  final bool headOnly;

  @override
  State<_VideoLoop> createState() => _VideoLoopState();
}

class _VideoLoopState extends State<_VideoLoop> {
  VideoPlayerController? _ctrl;
  bool _failed = false;
  int _srcIndex = 0;

  @override
  void initState() {
    super.initState();
    _load(_srcIndex);
  }

  Future<void> _load(int i) async {
    final ctrl = VideoPlayerController.asset(widget.sources[i]);
    try {
      await ctrl.initialize();
      await ctrl.setLooping(true);
      await ctrl.setVolume(0);
      await ctrl.play();
      if (!mounted) {
        await ctrl.dispose();
        return;
      }
      setState(() => _ctrl = ctrl);
    } catch (_) {
      await ctrl.dispose();
      if (!mounted) return;
      // 换下一个源；全部失败才降级静态
      if (i + 1 < widget.sources.length) {
        setState(() {
          _srcIndex = i + 1;
          _load(_srcIndex);
        });
      } else {
        setState(() => _failed = true);
      }
    }
  }

  @override
  void dispose() {
    _ctrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _ctrl;
    if (_failed || ctrl == null || !ctrl.value.isInitialized) {
      return Container(
        color: Colors.white.withValues(alpha: 0.05),
        alignment: Alignment.center,
        child: Icon(Icons.smart_display_outlined,
            size: widget.size * 0.34, color: Tech.inkFaint),
      );
    }
    return FittedBox(
      fit: BoxFit.contain,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: ctrl.value.size.width,
        height: ctrl.value.size.height,
        child: VideoPlayer(ctrl),
      ),
    );
  }
}
