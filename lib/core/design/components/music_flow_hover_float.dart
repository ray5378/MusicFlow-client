import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:musicflow_client/core/design/music_flow_context.dart';

/// Web 端歌单/专辑/艺人/歌曲卡片的鼠标悬停规格:
/// 上浮 5px + 阴影 0 14px 34px rgba(0,0,0,.42) + 封面放大 1.06 + 扫光 + 标题转主题色。
/// 这些常量集中定义，避免各组件各写一套数值。
const double kMusicFlowHoverLift = 5;
const double kMusicFlowHoverCoverScale = 1.06;
const Duration kMusicFlowHoverDuration = Duration(milliseconds: 220);
const Duration kMusicFlowHoverSheenDuration = Duration(milliseconds: 550);
const Duration kMusicFlowHoverCoverDuration = Duration(milliseconds: 450);
const Duration kMusicFlowHoverTitleDuration = Duration(milliseconds: 180);

/// 卡片常态阴影：底部紧贴阴影 + 柔和扩散阴影，让卡片像立在页面上。
List<BoxShadow> musicFlowCardRestShadows(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return dark
      ? const <BoxShadow>[
          BoxShadow(
            color: Color(0x47000000), // 底部接触阴影
            offset: Offset(0, 2),
            blurRadius: 6,
          ),
          BoxShadow(
            color: Color(0x66000000), // 弥散阴影
            offset: Offset(0, 5),
            blurRadius: 16,
          ),
        ]
      : const <BoxShadow>[
          BoxShadow(
            color: Color(0x2E000000), // 底部接触阴影
            offset: Offset(0, 2),
            blurRadius: 5,
          ),
          BoxShadow(
            color: Color(0x40000000), // 弥散阴影
            offset: Offset(0, 4),
            blurRadius: 16,
          ),
        ];
}

/// 卡片悬停浮起阴影：底部紧贴阴影 + Web 同款扩散阴影（0 14 34 rgba(0,0,0,.42)），
/// 强化底部的立体托举感；暗色主题加强透明度避免阴影被深色背景吞掉。
List<BoxShadow> musicFlowCardHoverShadows(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return dark
      ? const <BoxShadow>[
          BoxShadow(
            color: Color(0x73000000), // 底部紧贴阴影
            offset: Offset(0, 7),
            blurRadius: 12,
          ),
          BoxShadow(
            color: Color(0x9E000000), // 扩散阴影
            offset: Offset(0, 15),
            blurRadius: 34,
          ),
        ]
      : const <BoxShadow>[
          BoxShadow(
            color: Color(0x52000000), // 底部紧贴阴影
            offset: Offset(0, 6),
            blurRadius: 12,
          ),
          BoxShadow(
            color: Color(0x6B000000), // 扩散阴影
            offset: Offset(0, 14),
            blurRadius: 34,
          ),
        ];
}

/// 悬停浮起后卡片底部额外需要的绘制净空（上浮 + 底部阴影），
/// 供横向轨道/网格预留空间，避免底部阴影被视口硬切。
const double kMusicFlowHoverShadowBottomHeadroom = 22;

/// 封面底部信息遮罩高度（覆盖封面下沿，形成封面→信息条一体化过渡）。
const double kMusicFlowCoverInfoScrimHeight = 40;

/// 封面底部 → 信息条的过渡渐变（透明 → 信息条起始底色）。
/// 暗色皮肤为深色遮罩，浅色皮肤为白色渐变（对齐 Web 端 --mf-cover-info-bg）。
LinearGradient musicFlowCoverScrimGradient(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: dark
        ? const <Color>[Color(0x00000000), Color(0x5E000000)]
        : const <Color>[Color(0x00FFFFFF), Color(0xD9FFFFFF)],
  );
}

/// 封面信息条底色渐变（衔接封面底部遮罩的同色系延伸）。
LinearGradient musicFlowCoverInfoGradient(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: dark
        ? const <Color>[Color(0x5E000000), Color(0x8C000000)]
        : const <Color>[Color(0xD9FFFFFF), Color(0xF5FFFFFF)],
  );
}

/// 悬停浮起容器。
///
/// - 鼠标移入：整体上移 [lift]、阴影浮现、覆盖一层圆形裁切的扫光；
/// - 鼠标移出：回落；
/// - 通过 [builder] 把 `hovered` 交给卡片内部，用于封面缩放与标题变色；
/// - 用 [AnimatedScale] 包装封面缩放，避免重复造动画控制器（见 [MusicFlowHoverScale]）。
/// - 仅做绘制变换，不改变布局占位；外层滚动视口/容器需自行放开裁剪并预留净空。
class MusicFlowHoverFloat extends StatefulWidget {
  const MusicFlowHoverFloat({
    super.key,
    required this.builder,
    this.borderRadius,
    this.baseColor,
    this.hoverColor,
    this.baseGradient,
    this.hoverGradient,
    this.border,
    this.lift = kMusicFlowHoverLift,
    this.sheen = true,
    this.hoverEnabled = true,
    this.hoverShadows,
    this.baseShadows,
    this.shadowOutsideOnly = false,
  });

  final Widget Function(BuildContext context, bool hovered) builder;
  final BorderRadius? borderRadius;

  /// 常态底色；为 null 时常态透明（仅悬停时铺 [hoverColor]）。
  final Color? baseColor;

  /// 悬停底色；为 null 时不铺底色（仍保留阴影/扫光）。
  final Color? hoverColor;

  /// 常态渐变底色；设置后优先于 [baseColor]（如正在播放行的黄色渐变底）。
  final Gradient? baseGradient;

  /// 悬停渐变底色；为 null 时悬停沿用 [baseGradient]。
  final Gradient? hoverGradient;

  /// 可选描边；描边随整个卡片一起浮起（绘制在内容上层，不会被底色盖住）。
  final BoxBorder? border;

  final double lift;
  final bool sheen;

  /// 是否响应鼠标悬停（默认 true）。
  ///
  /// 置 false 时不追踪悬停：不上浮、不投影、不切换底色、不触发扫光，
  /// [builder] 的 `hovered` 恒为 false。用于本身已有常驻高亮的容器
  /// （如正在播放的歌曲行），避免鼠标移上去再次高亮导致内容看不清。
  final bool hoverEnabled;

  /// 悬停阴影；为 null 时用主题化的默认底部立体阴影
  /// （见 [musicFlowCardHoverShadows]）。
  final List<BoxShadow>? hoverShadows;

  /// 常态阴影；为 null 时常态不投阴影（悬停才出现）。
  final List<BoxShadow>? baseShadows;

  /// 是否把悬停阴影限制在卡片外侧（不铺到卡片内部）。
  ///
  /// 半透明底色（如正在播放行的黄色渐变底）用普通 `BoxDecoration` 阴影时，
  /// 深色阴影会垫在底色下面透出来把整行压暗。置 true 后改为单独一层只画
  /// 圆角卡片外侧的阴影（底部托举感不变），行内底色保持原样；上浮、底色、
  /// 扫光、描边等其余行为不变。
  final bool shadowOutsideOnly;

  @override
  State<MusicFlowHoverFloat> createState() => _MusicFlowHoverFloatState();
}

class _MusicFlowHoverFloatState extends State<MusicFlowHoverFloat>
    with SingleTickerProviderStateMixin {
  // PF-7：扫光控制器按需创建 —— `sheen: false` 的调用方（如整表歌曲行，
  // 一屏 25+ 行）不再各自持有一个永不使用的 AnimationController；
  // sheen: true 的卡片在首次 build / 首次悬停时创建。
  AnimationController? _sheenController;
  bool _hovered = false;

  AnimationController _ensureSheenController() {
    return _sheenController ??= AnimationController(
      vsync: this,
      duration: kMusicFlowHoverSheenDuration,
    );
  }

  @override
  void dispose() {
    _sheenController?.dispose();
    super.dispose();
  }

  void _handleEnter(PointerEnterEvent event) {
    if (!widget.hoverEnabled || _hovered) return;
    setState(() => _hovered = true);
    if (widget.sheen && !context.musicFlowReduceMotion) {
      _ensureSheenController().forward(from: 0);
    }
  }

  void _handleExit(PointerExitEvent event) {
    if (!_hovered) return;
    setState(() => _hovered = false);
    _sheenController?.reset();
  }

  /// 解析两种状态下的底色/渐变，始终返回"非空且同构"的两份装饰，
  /// 避免 AnimatedContainer 在 decoration 与 null 之间插值：
  /// Flutter 的 BoxDecoration.scale/BoxShadow.scale 只缩偏移与模糊、不缩阴影颜色，
  /// 动画中途会留下一个边缘清晰、颜色不衰减的黑色实心块（鼠标移出时整行发黑）。
  ({Color? color, Gradient? gradient}) _resolveFill(bool hovered) {
    final hasGradient =
        widget.baseGradient != null || widget.hoverGradient != null;
    if (hasGradient) {
      final rest = widget.baseGradient ?? widget.hoverGradient!.scale(0.0);
      final hot = widget.hoverGradient ?? widget.baseGradient!;
      return (color: null, gradient: hovered ? hot : rest);
    }
    if (widget.baseColor == null && widget.hoverColor == null) {
      return (color: null, gradient: null);
    }
    final rest = widget.baseColor ?? widget.hoverColor!.withValues(alpha: 0.0);
    final hot = widget.hoverColor ?? widget.baseColor!;
    return (color: hovered ? hot : rest, gradient: null);
  }

  /// 常态阴影：未显式给出时，用与悬停阴影同数量、同几何但全透明的阴影占位，
  /// 让悬停阴影的透明度/模糊/偏移逐项插值，而不是从 null 缩放出来。
  List<BoxShadow> _resolveRestShadows(List<BoxShadow> hoverShadows) {
    final provided = widget.baseShadows;
    if (provided != null && provided.length == hoverShadows.length) {
      return provided;
    }
    return <BoxShadow>[
      for (var i = 0; i < hoverShadows.length; i++)
        if (provided != null && i < provided.length)
          provided[i]
        else
          // 零几何 + 全透明的同数量占位阴影：静止时不产生模糊绘制开销，
          // 悬停时再由插值逐项长出偏移、模糊与透明度。
          hoverShadows[i]
              .scale(0.0)
              .copyWith(color: hoverShadows[i].color.withValues(alpha: 0.0)),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final motion = context.musicFlowMotion;
    final radius = widget.borderRadius ?? BorderRadius.zero;
    final duration = motion.resolve(context, kMusicFlowHoverDuration);
    final hovered = widget.hoverEnabled && _hovered;
    final fill = _resolveFill(hovered);
    final hoverShadows =
        widget.hoverShadows ?? musicFlowCardHoverShadows(context);
    final restShadows = _resolveRestShadows(hoverShadows);

    final card = AnimatedContainer(
      duration: duration,
      curve: motion.easeOut,
      transform: Matrix4.translationValues(0, hovered ? -widget.lift : 0, 0),
      decoration: BoxDecoration(
        color: fill.color,
        gradient: fill.gradient,
        borderRadius: radius,
        // 半透明底色时阴影改由下层「只画外侧」的阴影层负责，避免透底压暗。
        boxShadow: widget.shadowOutsideOnly
            ? null
            : (hovered ? hoverShadows : restShadows),
      ),
      child: Stack(
        fit: StackFit.passthrough,
        clipBehavior: Clip.none,
        children: <Widget>[
          widget.builder(context, hovered),
          if (widget.sheen)
            Positioned.fill(
              child: IgnorePointer(
                child: ClipRRect(
                  borderRadius: radius,
                  child: AnimatedBuilder(
                    animation: _ensureSheenController(),
                    builder: (context, _) {
                      final controller = _ensureSheenController();
                      if (controller.value == 0 || controller.value == 1) {
                        return const SizedBox.shrink();
                      }
                      return CustomPaint(
                        painter: _HoverSheenPainter(
                          progress: controller.value,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          if (widget.border != null)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: radius,
                    border: widget.border,
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (!widget.shadowOutsideOnly) {
      return MouseRegion(
        onEnter: _handleEnter,
        onExit: _handleExit,
        child: card,
      );
    }

    // 阴影层垫在卡片下面、只画圆角矩形外侧；与卡片共用同一悬停进度，
    // 让阴影随上浮一起出现/收起，同时不会透进半透明底色把行内压暗。
    return MouseRegion(
      onEnter: _handleEnter,
      onExit: _handleExit,
      child: Stack(
        fit: StackFit.passthrough,
        clipBehavior: Clip.none,
        children: <Widget>[
          Positioned.fill(
            child: IgnorePointer(
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(end: hovered ? 1 : 0),
                duration: duration,
                curve: motion.easeOut,
                builder: (context, progress, _) => CustomPaint(
                  key: const Key('music-flow-hover-shadow-outside'),
                  painter: _OutsideHoverShadowPainter(
                    progress: progress,
                    restShadows: restShadows,
                    hoverShadows: hoverShadows,
                    radius: radius,
                    lift: widget.lift,
                  ),
                ),
              ),
            ),
          ),
          card,
        ],
      ),
    );
  }
}

/// 只画在圆角卡片外侧的悬停阴影：用 evenOdd 裁剪挖掉卡片内部，
/// 再把各层模糊阴影画到外侧（避免深色块透过半透明底色）。
class _OutsideHoverShadowPainter extends CustomPainter {
  const _OutsideHoverShadowPainter({
    required this.progress,
    required this.restShadows,
    required this.hoverShadows,
    required this.radius,
    required this.lift,
  });

  final double progress;
  final List<BoxShadow> restShadows;
  final List<BoxShadow> hoverShadows;
  final BorderRadius radius;
  final double lift;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || progress <= 0) return;
    final rect = Rect.fromLTWH(
      0,
      -lift * progress,
      size.width,
      size.height,
    );
    final cardRRect = radius.toRRect(rect);
    // 裁剪区域 = 很大的外框 − 卡片圆角矩形。
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(const Rect.fromLTRB(-4096, -4096, 4096, 4096))
      ..addRRect(cardRRect);
    canvas.save();
    canvas.clipPath(outside);
    for (var i = 0; i < hoverShadows.length; i++) {
      final rest = i < restShadows.length ? restShadows[i] : hoverShadows[i];
      final hover = hoverShadows[i];
      final color = Color.lerp(rest.color, hover.color, progress);
      if (color == null || color.a <= 0) continue;
      final offset =
          Offset.lerp(rest.offset, hover.offset, progress) ?? Offset.zero;
      final blur = (rest.blurRadius + (hover.blurRadius - rest.blurRadius) * progress);
      final spread =
          rest.spreadRadius + (hover.spreadRadius - rest.spreadRadius) * progress;
      final paint = Paint()..color = color;
      if (blur > 0) {
        // 与 BoxShadow.toPaint 相同的模糊半径换算（0.57735 * blur + 0.5）。
        paint.maskFilter = MaskFilter.blur(BlurStyle.normal, blur * 0.57735 + 0.5);
      }
      canvas.drawRRect(cardRRect.shift(offset).inflate(spread), paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _OutsideHoverShadowPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.restShadows != restShadows ||
        oldDelegate.hoverShadows != hoverShadows ||
        oldDelegate.radius != radius ||
        oldDelegate.lift != lift;
  }
}

/// 封面 hover 缩放封装：鼠标移入时从 1.0 缓动到 [scale]（默认 1.06），移出回落。
class MusicFlowHoverScale extends StatelessWidget {
  const MusicFlowHoverScale({
    super.key,
    required this.hovered,
    required this.child,
    this.scale = kMusicFlowHoverCoverScale,
  });

  final bool hovered;
  final Widget child;
  final double scale;

  @override
  Widget build(BuildContext context) {
    final motion = context.musicFlowMotion;
    return AnimatedScale(
      scale: hovered ? scale : 1,
      duration: motion.resolve(context, kMusicFlowHoverCoverDuration),
      curve: motion.easeOut,
      child: child,
    );
  }
}

/// 扫光绘制：一条斜向高光带按进度从左侧扫到右侧，由外层 ClipRRect 裁圆角。
class _HoverSheenPainter extends CustomPainter {
  const _HoverSheenPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bandWidth = size.width * 0.44;
    final left = -bandWidth + (size.width + bandWidth) * progress;
    final band = Rect.fromLTWH(
      left,
      -size.height * 0.2,
      bandWidth,
      size.height * 1.4,
    );
    final paint = Paint()
      ..shader = const LinearGradient(
        colors: <Color>[
          Color(0x00FFFFFF),
          Color(0x40FFFFFF),
          Color(0x2EFFFFFF),
          Color(0x00FFFFFF),
        ],
        stops: <double>[0, 0.42, 0.58, 1],
      ).createShader(band);
    canvas.drawRect(band, paint);
  }

  @override
  bool shouldRepaint(covariant _HoverSheenPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
