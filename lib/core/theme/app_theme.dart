import 'package:musicflow_client/core/design/tokens/music_flow_breakpoints.dart';
import 'package:musicflow_client/core/design/tokens/music_flow_interaction.dart';
import 'package:musicflow_client/core/design/tokens/music_flow_motion.dart';
import 'package:musicflow_client/core/design/tokens/music_flow_radii.dart';
import 'package:musicflow_client/core/design/tokens/music_flow_spacing.dart';
import 'package:musicflow_client/core/design/tokens/music_flow_typography.dart';
import 'package:musicflow_client/core/theme/color_scheme.dart';
import 'package:flutter/material.dart';

/// Flutter compatibility theme backed entirely by MusicFlow semantic tokens.
///
/// Visible component silhouettes belong to MusicFlow components, not this class.
abstract final class AppTheme {
  static ThemeData light({Color? seedColor, bool forceDrawer = false}) {
    return _build(Brightness.light, seedColor, forceDrawer: forceDrawer);
  }

  static ThemeData dark({Color? seedColor, bool forceDrawer = false}) {
    return _build(Brightness.dark, seedColor, forceDrawer: forceDrawer);
  }

  static ThemeData _build(Brightness brightness, Color? seedColor,
      {required bool forceDrawer}) {
    final colors = AppColorScheme.colorsFor(brightness, seedColor);
    final typography = MusicFlowTypography.standard(colors);
    final colorScheme = AppColorScheme.materialBridge(colors, brightness);
    final textTheme = TextTheme(
      displayLarge: typography.display,
      displayMedium: typography.display,
      displaySmall: typography.headline,
      headlineLarge: typography.headline,
      headlineMedium: typography.headline,
      headlineSmall: typography.title,
      titleLarge: typography.title,
      titleMedium: typography.title,
      titleSmall: typography.label,
      bodyLarge: typography.body,
      bodyMedium: typography.body,
      bodySmall: typography.metadata,
      labelLarge: typography.label,
      labelMedium: typography.label,
      labelSmall: typography.metadata,
    );

    return ThemeData(
      brightness: brightness,
      useMaterial3: true,
      // 全局默认字体（Material 组件、弹窗、悬浮提示等统一走 HarmonyOS Sans SC）。
      fontFamily: MusicFlowTypography.fontFamily,
      colorScheme: colorScheme,
      primaryColor: colors.accent,
      scaffoldBackgroundColor: colors.canvas,
      canvasColor: colors.canvas,
      disabledColor: colors.onDisabled,
      dividerColor: Colors.transparent,
      focusColor: colors.accent,
      hoverColor: Colors.transparent,
      highlightColor: Colors.transparent,
      splashColor: Colors.transparent,
      splashFactory: NoSplash.splashFactory,
      shadowColor: Colors.transparent,
      hintColor: colors.muted,
      unselectedWidgetColor: colors.muted,
      applyElevationOverlayColor: false,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
      textTheme: textTheme,
      primaryTextTheme: textTheme,
      extensions: <ThemeExtension<dynamic>>[
        colors,
        typography,
        MusicFlowSpacing.standard,
        MusicFlowRadii.standard,
        MusicFlowMotion.standard,
        MusicFlowInteraction.standard,
        MusicFlowBreakpoints.standard.copyWith(forceDrawer: forceDrawer),
      ],
    );
  }
}
