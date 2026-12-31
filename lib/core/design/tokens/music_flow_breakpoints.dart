import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

enum MusicFlowWindowClass { compact, medium, expanded }

/// Structural breakpoints. Typography remains stable while navigation and
/// content composition change at these boundaries.
@immutable
class MusicFlowBreakpoints extends ThemeExtension<MusicFlowBreakpoints> {
  const MusicFlowBreakpoints({
    required this.medium,
    required this.expanded,
    required this.maxContentWidth,
    this.forceDrawer = false,
  });

  static const MusicFlowBreakpoints standard = MusicFlowBreakpoints(
    medium: 600,
    expanded: 840,
    maxContentWidth: 1200,
  );

  final double medium;
  final double expanded;
  final double maxContentWidth;

  /// 安卓端（手机 + 平板）一律使用抽拉式抽屉导航，与手机端保持一致。
  /// 由 AppTheme 依据运行平台注入；桌面/测试默认 false，沿用按宽度的分派。
  final bool forceDrawer;

  /// 把「按宽度分类」折算成真正用于导航结构的窗口类。
  /// forceDrawer 时任意宽度都视作 compact（抽屉），其余平台维持原分类。
  MusicFlowWindowClass navigationClass(double width) {
    if (forceDrawer) return MusicFlowWindowClass.compact;
    return classify(width);
  }

  MusicFlowWindowClass classify(double width) {
    if (width < medium) {
      return MusicFlowWindowClass.compact;
    }
    if (width < expanded) {
      return MusicFlowWindowClass.medium;
    }
    return MusicFlowWindowClass.expanded;
  }

  @override
  MusicFlowBreakpoints copyWith({
    double? medium,
    double? expanded,
    double? maxContentWidth,
    bool? forceDrawer,
  }) {
    return MusicFlowBreakpoints(
      medium: medium ?? this.medium,
      expanded: expanded ?? this.expanded,
      maxContentWidth: maxContentWidth ?? this.maxContentWidth,
      forceDrawer: forceDrawer ?? this.forceDrawer,
    );
  }

  @override
  MusicFlowBreakpoints lerp(covariant MusicFlowBreakpoints? other, double t) {
    if (other == null) {
      return this;
    }
    return MusicFlowBreakpoints(
      medium: lerpDouble(medium, other.medium, t)!,
      expanded: lerpDouble(expanded, other.expanded, t)!,
      maxContentWidth: lerpDouble(maxContentWidth, other.maxContentWidth, t)!,
      // forceDrawer 是离散平台开关，不做插值；动画期间沿用起点值。
      forceDrawer: forceDrawer || other.forceDrawer,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is MusicFlowBreakpoints &&
        other.medium == medium &&
        other.expanded == expanded &&
        other.maxContentWidth == maxContentWidth &&
        other.forceDrawer == forceDrawer;
  }

  @override
  int get hashCode => Object.hash(medium, expanded, maxContentWidth, forceDrawer);
}
