import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/providers/ui/app_visibility_provider.dart';

/// 正在播放歌单封面的外沿流动光圈（单弧流光）。
///
/// 视觉规格：
/// - 环与封面之间留缝 2.5px，线宽 2.5px（按封面 160 基准等比，钳 2–3.5px）；
/// - 40° 实色亮弧 + 90° 渐隐尾巴，顺时针 2.8s/圈 linear；
/// - 同形状外扩 1px、blur 6px 的辉光随亮弧一起旋转，透明度 0.28↔0.45，
///   1.8s ease-in-out 呼吸；
/// - 颜色跟随主题强调色 `musicFlowColors.accent`；
/// - 系统「减少动效」或窗口不可见 → 停转，降级为 1.5px、accent 70% 的
///   静态描边环。
///
/// 性能门控与 [MusicFlowSkeleton] 一致：
/// - 单 [AnimationController] 驱动旋转与呼吸（25.2s 周期 =
///   2.8s × 9 圈 = 1.8s × 14 次呼吸，循环处无跳变）；
/// - 仅在 [isRenderingActiveProvider] 为真且未禁用动效时 `repeat()`；
/// - 外层 [RepaintBoundary] 隔离重绘，[IgnorePointer] 不拦截点击。
///
/// 组件不感知播放状态；带进出动效的统一挂载入口见 [NowPlayingRingOverlay]。
class NowPlayingRing extends ConsumerStatefulWidget {
  const NowPlayingRing({
    super.key,
    required this.size,
    required this.borderRadius,
    this.color,
  });

  /// 封面边长（逻辑像素）。
  final double size;

  /// 封面圆角半径（逻辑像素）；光圈圆角 = 封面圆角 + 留缝 + 线宽。
  final double borderRadius;

  /// 强调色；默认取主题 `musicFlowColors.accent`。
  final Color? color;

  /// 环与封面之间的留缝（逻辑像素）。
  static const double gap = 2.5;

  /// 辉光模糊半径（sigma）。
  static const double glowSigma = 6;

  /// 动画一个完整循环的时长：2.8s × 9 圈 = 1.8s × 14 次呼吸 = 25.2s。
  static const Duration cycle = Duration(milliseconds: 25200);

  /// 亮弧线宽：160 基准 2.5px，按封面等比缩放并钳制在 2–3.5px。
  static double strokeWidthFor(double coverSize) =>
      (2.5 * coverSize / 160).clamp(2.0, 3.5);

  /// 光圈外沿距封面边缘的距离（留缝 + 线宽）。
  static double outsetFor(double coverSize) => gap + strokeWidthFor(coverSize);

  /// 辉光溢出留白（约 2σ），保证模糊尾巴落在组件自身图层边界内。
  static double glowPaddingFor(double coverSize) =>
      glowSigma * (coverSize / 160).clamp(0.7, 1.4) * 2;

  /// 组件自身边长超出封面的单侧像素（光圈外扩 + 辉光留白）。
  static double framePaddingFor(double coverSize) =>
      outsetFor(coverSize) + glowPaddingFor(coverSize);

  @override
  ConsumerState<NowPlayingRing> createState() => _NowPlayingRingState();
}

class _NowPlayingRingState extends ConsumerState<NowPlayingRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: NowPlayingRing.cycle,
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 门控：系统减少动效 或 窗口不可见(失焦/最小化/切走) → 停止旋转/呼吸，
    // 降级为静态描边环。放在 build（同 MusicFlowSkeleton）：ref.watch 变化
    // 只触发 rebuild，不会触发 didChangeDependencies。
    final disabled = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final appVisible = ref.watch(isRenderingActiveProvider);
    final shouldAnimate = !disabled && appVisible;
    if (shouldAnimate) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller
        ..stop()
        ..value = 0;
    }

    final accent = widget.color ?? context.musicFlowColors.accent;
    final framePadding = NowPlayingRing.framePaddingFor(widget.size);
    final frameSide = widget.size + framePadding * 2;

    return IgnorePointer(
      child: RepaintBoundary(
        child: SizedBox.square(
          dimension: frameSide,
          child: CustomPaint(
            painter: NowPlayingRingPainter(
              coverSize: widget.size,
              borderRadius: widget.borderRadius,
              color: accent,
              staticMode: !shouldAnimate,
              progress: _controller,
            ),
          ),
        ),
      ),
    );
  }
}

/// 光圈绘制器：一次 drawRRect 画辉光 + 一次 drawRRect 画亮弧；
/// 静态降级只画一圈 1.5px 描边。
///
/// 定位契约：环恒以「画布几何中心」为中心绘制。宿主即使被紧约束钳位
/// （如 Positioned.fill / StackFit.expand 把画布压回封面原尺寸），环心
/// 仍与封面中心重合，不会偏移；外沿与辉光溢出画布的部分由宿主 Stack
/// 的 `clipBehavior: Clip.none` 放行。
class NowPlayingRingPainter extends CustomPainter {
  NowPlayingRingPainter({
    required this.coverSize,
    required this.borderRadius,
    required this.color,
    required this.staticMode,
    required this.progress,
  }) : super(repaint: progress);

  final double coverSize;
  final double borderRadius;
  final Color color;

  /// true = 系统减少动效或窗口不可见，显示静态描边环。
  final bool staticMode;

  final Animation<double>? progress;

  static const double _rotationSeconds = 2.8;
  static const double _breathSeconds = 1.8;
  static const double _cycleSeconds = 25.2;

  /// 亮弧实色段 40°。
  static const double _arcHeadFraction = 40 / 360;

  /// 亮弧之前 90° 的渐隐尾巴起点（270°）。
  static const double _arcTailStartFraction = 270 / 360;

  static const double _staticStrokeWidth = 1.5;
  static const double _staticAlpha = 0.7;
  static const double _glowMinAlpha = 0.28;
  static const double _glowMaxAlpha = 0.45;

  /// 亮弧线宽（随封面尺寸等比缩放并钳制）。
  double get strokeWidth => NowPlayingRing.strokeWidthFor(coverSize);

  /// 以亮弧线宽计算的同心圆角矩形（静态描边共用同一中心线）。
  /// 恒以画布中心为环心（见类文档「定位契约」）。
  RRect _ringRRect(Size size) {
    final stroke = strokeWidth;
    final outset = NowPlayingRing.gap + stroke;
    final rect = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: coverSize + outset * 2,
      height: coverSize + outset * 2,
    );
    return RRect.fromRectAndRadius(
      rect.deflate(stroke / 2),
      Radius.circular(borderRadius + NowPlayingRing.gap + stroke / 2),
    );
  }

  /// 流动亮弧的 sweep 渐变：
  /// 0°–40° 实色 → 40°–270° 透明（硬切边）→ 270°–360° 渐隐尾巴。
  Shader _arcShader(Rect bounds, double rotation, double alpha) {
    final solid = color.withValues(alpha: alpha);
    final clear = color.withValues(alpha: 0);
    return SweepGradient(
      transform: GradientRotation(rotation),
      colors: <Color>[solid, solid, clear, clear, solid],
      stops: const <double>[
        0,
        _arcHeadFraction,
        _arcHeadFraction + 0.001,
        _arcTailStartFraction,
        1,
      ],
    ).createShader(bounds);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = _ringRRect(size);

    if (staticMode) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = _staticStrokeWidth
          ..color = color.withValues(alpha: _staticAlpha)
          ..isAntiAlias = true,
      );
      return;
    }

    final t = progress?.value ?? 0;
    final rotation = t * _cycleSeconds / _rotationSeconds * 2 * math.pi;
    final breath =
        0.5 - 0.5 * math.cos(t * _cycleSeconds / _breathSeconds * 2 * math.pi);
    final glowAlpha = _glowMinAlpha + (_glowMaxAlpha - _glowMinAlpha) * breath;
    final blurSigma =
        NowPlayingRing.glowSigma * (coverSize / 160).clamp(0.7, 1.4);
    final bounds = Rect.fromLTWH(0, 0, size.width, size.height);

    // 辉光：同形状外扩 1px、blur 6px，随亮弧一起旋转，透明度呼吸。
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth + 2
        ..shader = _arcShader(bounds, rotation, glowAlpha)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, blurSigma)
        ..isAntiAlias = true,
    );

    // 亮弧：40° 实色 + 90° 渐隐尾巴，顺时针匀速旋转。
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..shader = _arcShader(bounds, rotation, 1)
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant NowPlayingRingPainter oldDelegate) =>
      oldDelegate.coverSize != coverSize ||
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.color != color ||
      oldDelegate.staticMode != staticMode ||
      oldDelegate.progress != progress;
}

/// 播放中光圈的统一挂载入口：[IgnorePointer] + [AnimatedSwitcher]
/// （进入 240ms 淡入 + 0.97→1.0 轻缩放，退出 200ms 淡出；[visible] 为
/// false 时只挂 [SizedBox.shrink]，不常驻任何 [AnimationController]）。
///
/// 挂载方式：放进封面 [Stack]（`Positioned.fill` + `Center` 或直接
/// `Center`），宿主 Stack 必须 `clipBehavior: Clip.none`，否则光圈外沿
/// 与辉光会被裁切。歌单卡片 / 专辑卡片 / 歌曲行 / 队列小封面共用。
class NowPlayingRingOverlay extends StatelessWidget {
  const NowPlayingRingOverlay({
    super.key,
    required this.size,
    required this.borderRadius,
    this.color,
    this.visible = true,
  });

  /// 封面边长（逻辑像素），与 [NowPlayingRing.size] 同义。
  final double size;

  /// 封面圆角半径；光圈圆角 = 封面圆角 + 留缝 + 线宽。
  final double borderRadius;

  /// 强调色；默认取主题 `musicFlowColors.accent`。
  final Color? color;

  /// 是否正在播放；false 时不渲染光圈。
  final bool visible;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 240),
        reverseDuration: const Duration(milliseconds: 200),
        layoutBuilder: (Widget? currentChild, List<Widget> previousChildren) {
          return Stack(
            alignment: Alignment.center,
            children: <Widget>[
              ...previousChildren,
              if (currentChild != null) currentChild,
            ],
          );
        },
        transitionBuilder: (Widget child, Animation<double> animation) {
          final scale = Tween<double>(begin: 0.97, end: 1.0).animate(
            CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
          );
          return FadeTransition(
            opacity: animation,
            child: ScaleTransition(scale: scale, child: child),
          );
        },
        child: visible
            ? NowPlayingRing(
                key: const ValueKey<String>('now-playing-ring'),
                size: size,
                borderRadius: borderRadius,
                color: color,
              )
            : const SizedBox.shrink(
                key: ValueKey<String>('no-now-playing-ring'),
              ),
      ),
    );
  }
}
