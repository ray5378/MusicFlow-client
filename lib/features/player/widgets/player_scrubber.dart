import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';

typedef MusicFlowScrubberSemanticFormatter = String Function(double value);

/// 进度圆点命中半径(dp)：对齐 HA 卡片语义——只有按住圆点附近才进入拖动，
/// 点轨道任意位置不跳转、不 seek。静止圆点直径 6dp，14dp 半径留足触摸容差。
const double _kThumbHitRadius = 14.0;

/// A playback-specific scrubber that stays visually quiet until interaction.
///
/// The track and thumb grow only while the user is seeking. The full surface
/// remains a 48dp semantic target so the compact resting treatment does not
/// reduce accessibility.
class MusicFlowPlayerScrubber extends StatefulWidget {
  const MusicFlowPlayerScrubber({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.semanticLabel,
    this.semanticValue,
    this.secondaryValue,
    this.semanticStep,
    this.semanticValueFormatter,
    this.onChangeStart,
    this.onChangeEnd,
    this.onChangeCancel,
    this.activeColor,
    this.secondaryColor,
    this.inactiveColor,
    this.thumbColor,
  }) : assert(max > min),
       assert(semanticStep == null || semanticStep > 0);

  final double value;
  final double min;
  final double max;
  final ValueChanged<double>? onChanged;
  final String semanticLabel;
  final String? semanticValue;
  final double? secondaryValue;
  final double? semanticStep;
  final MusicFlowScrubberSemanticFormatter? semanticValueFormatter;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChangeEnd;
  final ValueChanged<double>? onChangeCancel;
  final Color? activeColor;
  final Color? secondaryColor;
  final Color? inactiveColor;
  final Color? thumbColor;

  @override
  State<MusicFlowPlayerScrubber> createState() =>
      _MusicFlowPlayerScrubberState();
}

class _MusicFlowPlayerScrubberState extends State<MusicFlowPlayerScrubber> {
  bool _interacting = false;
  bool _horizontalDragActive = false;
  double? _interactionValue;
  double? _sessionStartValue;
  int _sessionId = 0;

  bool get _enabled => widget.onChanged != null;

  double _progress(double candidate) {
    return ((candidate - widget.min) / (widget.max - widget.min))
        .clamp(0.0, 1.0)
        .toDouble();
  }

  double _valueFromDx(double dx, double width) {
    if (width <= 0) return widget.value;
    final direction = Directionality.of(context);
    final local = direction == TextDirection.rtl ? width - dx : dx;
    final progress = (local / width).clamp(0.0, 1.0).toDouble();
    return widget.min + (widget.max - widget.min) * progress;
  }

  /// 圆点中心的 leading 侧坐标（与 build 里 clamp 后的视觉位置一致）。
  double _thumbCenterFromLeading(double width, double progress) {
    const thumbSize = 6.0;
    final start = (width * progress - thumbSize / 2)
        .clamp(0.0, (width - thumbSize).clamp(0.0, width))
        .toDouble();
    return start + thumbSize / 2;
  }

  /// 只有按在圆点 ±14dp 内才起拖拽会话；点轨道任意位置一律不生效。
  bool _hitsThumb(double dx, double width) {
    if (width <= 0) return false;
    final direction = Directionality.of(context);
    final local = direction == TextDirection.rtl ? width - dx : dx;
    final center = _thumbCenterFromLeading(width, _progress(widget.value));
    return (local - center).abs() <= _kThumbHitRadius;
  }

  void _start(double dx, double width) {
    if (!_enabled || _interacting) return;
    // 对齐 HA 卡片：按住圆点才起会话，点轨道不跳转、不 seek。
    if (!_hitsThumb(dx, width)) return;
    HapticFeedback.selectionClick();
    widget.onChangeStart?.call(widget.value);
    setState(() {
      _sessionId += 1;
      _interacting = true;
      _horizontalDragActive = false;
      // 按下瞬间不改值：拖动才更新（对齐 HA pointerdown 语义）。
      _sessionStartValue = widget.value;
      _interactionValue = widget.value;
    });
  }

  void _update(double dx, double width) {
    if (!_enabled || !_interacting) return;
    final next = _valueFromDx(dx, width);
    setState(() => _interactionValue = next);
    widget.onChanged!(next);
  }

  void _finish() {
    if (!_interacting) return;
    final value = _interactionValue ?? widget.value;
    final startValue = _sessionStartValue ?? value;
    final moved = (value - startValue).abs() > 0.5;
    setState(() {
      _interacting = false;
      _horizontalDragActive = false;
      _interactionValue = null;
      _sessionStartValue = null;
    });
    // 对齐 HA 卡片：只按了一下圆点、没有移动，不下发 seek。
    if (!moved) return;
    widget.onChangeEnd?.call(value);
  }

  void _cancel() {
    if (!_interacting) return;
    final value = _interactionValue ?? widget.value;
    setState(() {
      _interacting = false;
      _horizontalDragActive = false;
      _interactionValue = null;
      _sessionStartValue = null;
    });
    widget.onChangeCancel?.call(value);
  }

  void _scheduleTapCancel() {
    if (!_interacting) return;
    final canceledSessionId = _sessionId;
    scheduleMicrotask(() {
      if (!mounted ||
          !_interacting ||
          _sessionId != canceledSessionId ||
          _horizontalDragActive) {
        return;
      }
      // 点按输掉竞技场(如被父级滚动抢走):用户意图不是 seek,必须取消。
      // (曾试过按提交处理,但会导致滚动误触成跳播,既有单测
      // 'tap and canceled gestures close exactly one seek session' 锁定此语义。)
      // 真实点按走 onTapUp→_finish,不受影响;长按由 onHorizontalDragCancel 守卫覆盖。
      _cancel();
    });
  }

  void _recognizeHorizontalDrag(double dx, double width) {
    if (!_interacting) {
      if (!_hitsThumb(dx, width)) return;
      _start(dx, width);
    }
    // drag start 事件的位置已是移动后的首个点，作为首次预览更新。
    _horizontalDragActive = true;
    _update(dx, width);
  }

  void _adjust(double direction) {
    if (!_enabled) return;
    final step = widget.semanticStep ?? (widget.max - widget.min) / 20;
    final next = (widget.value + step * direction)
        .clamp(widget.min, widget.max)
        .toDouble();
    HapticFeedback.selectionClick();
    widget.onChangeStart?.call(widget.value);
    widget.onChanged!(next);
    widget.onChangeEnd?.call(next);
  }

  String _formatSemanticValue(double value) {
    return widget.semanticValueFormatter?.call(value) ??
        value.toStringAsFixed(0);
  }

  @override
  Widget build(BuildContext context) {
    final displayedValue = _interactionValue ?? widget.value;
    final progress = _progress(displayedValue);
    final secondaryProgress = widget.secondaryValue == null
        ? 0.0
        : _progress(widget.secondaryValue!);
    final colors = context.musicFlowColors;
    final active = widget.activeColor ?? colors.accent;
    final secondary = widget.secondaryColor ?? active.withValues(alpha: 0.42);
    final inactive = widget.inactiveColor ?? colors.controlBoundary;
    final thumb = widget.thumbColor ?? colors.ink;
    final semanticStep = widget.semanticStep ?? (widget.max - widget.min) / 20;
    final canIncrease = _enabled && displayedValue < widget.max;
    final canDecrease = _enabled && displayedValue > widget.min;
    final increasedValue = _formatSemanticValue(
      (displayedValue + semanticStep).clamp(widget.min, widget.max).toDouble(),
    );
    final decreasedValue = _formatSemanticValue(
      (displayedValue - semanticStep).clamp(widget.min, widget.max).toDouble(),
    );
    final duration = context.musicFlowMotion.resolve(
      context,
      context.musicFlowMotion.feedback,
    );

    return Semantics(
      container: true,
      slider: true,
      enabled: _enabled,
      label: widget.semanticLabel,
      value: widget.semanticValue ?? _formatSemanticValue(displayedValue),
      increasedValue: canIncrease ? increasedValue : null,
      decreasedValue: canDecrease ? decreasedValue : null,
      onIncrease: canIncrease ? () => _adjust(1) : null,
      onDecrease: canDecrease ? () => _adjust(-1) : null,
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: _enabled
                  ? (details) => _start(details.localPosition.dx, width)
                  : null,
              onTapUp: _enabled
                  ? (details) {
                      // 小移动(不足 touchSlop)走 tap 而非 drag：用松手位置补一次
                      // 预览，再按「是否真的移动」决定是否下发 seek（对齐 pointerup）。
                      _update(details.localPosition.dx, width);
                      _finish();
                    }
                  : null,
              onTapCancel: _enabled ? _scheduleTapCancel : null,
              onHorizontalDragStart: _enabled
                  ? (details) => _recognizeHorizontalDrag(
                      details.localPosition.dx,
                      width,
                    )
                  : null,
              onHorizontalDragUpdate: _enabled
                  ? (details) => _update(details.localPosition.dx, width)
                  : null,
              onHorizontalDragEnd: _enabled ? (_) => _finish() : null,
              onHorizontalDragCancel: _enabled
                  ? () {
                      // 关键:drag 识别器在竞技场中败给 tap(如按住 >= kPressTimeout
                      // 后 tap 依 deadline 判胜)时,Flutter 也会回调
                      // onHorizontalDragCancel——此时拖拽从未 start 过,属于 tap 的
                      // 正常流程,绝不能终止进行中的 tap 会话,否则 onChangeEnd 不
                      // 再触发、点击 seek 失效。只有拖拽真正开始过才需要取消。
                      if (_horizontalDragActive) _cancel();
                    }
                  : null,
              child: SizedBox(
                key: const ValueKey<String>('musicflow-player-scrubber'),
                height: context.musicFlowInteraction.minimumTouchTarget,
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(end: _interacting ? 1 : 0),
                  duration: duration,
                  curve: context.musicFlowMotion.easeOut,
                  builder: (context, emphasis, child) {
                    final trackHeight = 3 + emphasis * 2;
                    final thumbSize = 6 + emphasis * 8;
                    final thumbCenter = width * progress;
                    final thumbStart = (thumbCenter - thumbSize / 2)
                        .clamp(0.0, (width - thumbSize).clamp(0.0, width))
                        .toDouble();

                    return Stack(
                      alignment: AlignmentDirectional.centerStart,
                      children: <Widget>[
                        PositionedDirectional(
                          start: 0,
                          end: 0,
                          child: ClipRRect(
                            key: const ValueKey<String>(
                              'musicflow-player-scrubber-track',
                            ),
                            borderRadius: context.musicFlowRadii.pill,
                            child: SizedBox(
                              height: trackHeight,
                              child: Stack(
                                fit: StackFit.expand,
                                children: <Widget>[
                                  ColoredBox(color: inactive),
                                  Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: FractionallySizedBox(
                                      widthFactor: secondaryProgress,
                                      heightFactor: 1,
                                      child: ColoredBox(color: secondary),
                                    ),
                                  ),
                                  Align(
                                    alignment: AlignmentDirectional.centerStart,
                                    child: FractionallySizedBox(
                                      widthFactor: progress,
                                      heightFactor: 1,
                                      child: ColoredBox(color: active),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        PositionedDirectional(
                          start: thumbStart,
                          child: DecoratedBox(
                            key: const ValueKey<String>(
                              'musicflow-player-scrubber-thumb',
                            ),
                            decoration: BoxDecoration(
                              color: _enabled ? thumb : colors.onDisabled,
                              shape: BoxShape.circle,
                              boxShadow: emphasis <= 0
                                  ? const <BoxShadow>[]
                                  : <BoxShadow>[
                                      BoxShadow(
                                        color: colors.scrim.withValues(
                                          alpha: 0.2,
                                        ),
                                        blurRadius: 8,
                                        offset: const Offset(0, 2),
                                      ),
                                    ],
                            ),
                            child: SizedBox.square(dimension: thumbSize),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
