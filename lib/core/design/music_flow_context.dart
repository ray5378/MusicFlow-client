import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

import 'package:musicflow_client/core/design/tokens/music_flow_breakpoints.dart';
import 'package:musicflow_client/core/design/tokens/music_flow_colors.dart';
import 'package:musicflow_client/core/design/tokens/music_flow_interaction.dart';
import 'package:musicflow_client/core/design/tokens/music_flow_motion.dart';
import 'package:musicflow_client/core/design/tokens/music_flow_radii.dart';
import 'package:musicflow_client/core/design/tokens/music_flow_spacing.dart';
import 'package:musicflow_client/core/design/tokens/music_flow_typography.dart';

/// Typed access to MusicFlow's semantic design vocabulary.
extension MusicFlowDesignContext on BuildContext {
  MusicFlowColors get musicFlowColors {
    final theme = Theme.of(this);
    return theme.extension<MusicFlowColors>() ??
        (theme.brightness == Brightness.dark
            ? MusicFlowColors.dark()
            : MusicFlowColors.light());
  }

  MusicFlowTypography get musicFlowTypography {
    return Theme.of(this).extension<MusicFlowTypography>() ??
        MusicFlowTypography.standard(musicFlowColors);
  }

  MusicFlowSpacing get musicFlowSpacing {
    return Theme.of(this).extension<MusicFlowSpacing>() ??
        MusicFlowSpacing.standard;
  }

  MusicFlowRadii get musicFlowRadii {
    return Theme.of(this).extension<MusicFlowRadii>() ??
        MusicFlowRadii.standard;
  }

  MusicFlowMotion get musicFlowMotion {
    return Theme.of(this).extension<MusicFlowMotion>() ??
        MusicFlowMotion.standard;
  }

  MusicFlowInteraction get musicFlowInteraction {
    return Theme.of(this).extension<MusicFlowInteraction>() ??
        MusicFlowInteraction.standard;
  }

  MusicFlowBreakpoints get musicFlowBreakpoints {
    return Theme.of(this).extension<MusicFlowBreakpoints>() ??
        MusicFlowBreakpoints.standard;
  }

  bool get musicFlowReduceMotion {
    final mediaQuery = MediaQuery.maybeOf(this);
    return mediaQuery?.disableAnimations ??
        WidgetsBinding
            .instance
            .platformDispatcher
            .accessibilityFeatures
            .disableAnimations;
  }

  /// 是否以触屏为主的移动端（Android / iOS）。
  ///
  /// 这些平台没有鼠标 hover：「悬停才浮出」的快捷操作在触屏上永远不可见、
  /// 也不该依赖 hover 触发，须按平台常驻显示（不能只看窗口宽度 —— 安卓
  /// 平板/横屏宽度 ≥ 600 时窗口类会变成 medium/expanded）。
  bool get musicFlowTouchPlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  MusicFlowWindowClass get musicFlowWindowClass {
    final width = MediaQuery.maybeSizeOf(this)?.width ?? 0;
    return musicFlowBreakpoints.classify(width);
  }

  double get musicFlowPageHorizontalPadding {
    return switch (musicFlowWindowClass) {
      MusicFlowWindowClass.compact => musicFlowSpacing.md,
      MusicFlowWindowClass.medium => musicFlowSpacing.lg,
      MusicFlowWindowClass.expanded => musicFlowSpacing.xl,
    };
  }
}
