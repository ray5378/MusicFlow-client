import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';

import '../logic/haos_strings.dart';
import 'haos_icon.dart';

/// 轻提示（右上角 Toast，与项目统一消息组件一致）。
void haosToast(BuildContext context, String message, {bool error = false}) {
  showMusicFlowMessage(
    context,
    message,
    kind: error ? MusicFlowMessageKind.error : MusicFlowMessageKind.info,
  );
}

/// 确认对话框：返回 true 表示确认。
Future<bool> haosConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  required String cancelLabel,
  bool destructive = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (dialogContext) {
      final colors = dialogContext.musicFlowColors;
      return AlertDialog(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: dialogContext.musicFlowRadii.scene,
        ),
        title: Text(title, style: dialogContext.musicFlowTypography.title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Text(
            message,
            style: dialogContext.musicFlowTypography.body.copyWith(
              color: colors.ink,
            ),
          ),
        ),
        actions: <Widget>[
          MusicFlowButton.ghost(
            label: cancelLabel,
            onPressed: () => Navigator.of(dialogContext).pop(false),
          ),
          MusicFlowButton(
            label: confirmLabel,
            variant: destructive
                ? MusicFlowButtonVariant.destructive
                : MusicFlowButtonVariant.primary,
            onPressed: () => Navigator.of(dialogContext).pop(true),
          ),
        ],
      );
    },
  );
  return result == true;
}

/// HAOS 弹窗外壳：标题栏 + 可滚动正文 + 底部操作区，宽度可配。
class HaosDialogFrame extends StatelessWidget {
  const HaosDialogFrame({
    super.key,
    required this.title,
    required this.child,
    this.headerTabs,
    this.footer,
    this.maxWidth = 720,
    this.onClose,
    this.closeLabel = '',
  });

  final String title;
  final Widget child;
  final Widget? headerTabs;
  final Widget? footer;
  final double maxWidth;
  final VoidCallback? onClose;

  /// 关闭按钮的无障碍标签（本地化文案由调用方传入，避免硬编码 CJK 触发守卫）。
  final String closeLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    final spacing = context.musicFlowSpacing;
    final size = MediaQuery.sizeOf(context);
    final width = math.min(maxWidth, size.width - 24);
    final height = size.height * 0.88;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(12),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width, maxHeight: height),
        child: Material(
          color: colors.surface,
          borderRadius: context.musicFlowRadii.scene,
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: EdgeInsets.fromLTRB(
                  spacing.md,
                  spacing.sm,
                  spacing.sm,
                  spacing.xs,
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        title,
                        style: context.musicFlowTypography.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (headerTabs != null) ...<Widget>[
                      headerTabs!,
                      SizedBox(width: spacing.xs),
                    ],
                    MusicFlowIconButton(
                      icon: AppIcons.close,
                      label: closeLabel,
                      onPressed:
                          onClose ?? () => Navigator.of(context).maybePop(),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: colors.divider),
              Flexible(child: SingleChildScrollView(child: child)),
              if (footer != null) ...<Widget>[
                Divider(height: 1, color: colors.divider),
                Padding(padding: EdgeInsets.all(spacing.sm), child: footer),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 表单字段标签。
class HaosFieldLabel extends StatelessWidget {
  const HaosFieldLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: context.musicFlowTypography.metadata.copyWith(
        color: context.musicFlowColors.muted,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

/// 小号胶囊按钮（弹窗/工具栏内的次要操作，统一交互反馈）。
class HaosChipButton extends StatelessWidget {
  const HaosChipButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.selected = false,
    this.destructive = false,
    this.dense = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final String? icon;
  final bool selected;
  final bool destructive;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    final disabled = onPressed == null;
    final fg = disabled
        ? colors.onDisabled
        : destructive
        ? colors.error
        : selected
        ? colors.accent
        : colors.ink;
    final bg = selected
        ? colors.accent.withValues(alpha: 0.14)
        : colors.raised;
    return MusicFlowPressable(
      onPressed: onPressed,
      borderRadius: context.musicFlowRadii.control,
      minimumSize: Size(0, dense ? 32 : 38),
      semanticLabel: label,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: dense ? 10 : 14,
          vertical: dense ? 6 : 8,
        ),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: context.musicFlowRadii.control,
          border: Border.all(
            color: selected
                ? colors.accent.withValues(alpha: 0.55)
                : colors.controlBoundary,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (icon != null) ...<Widget>[
              HaosIcon(icon!, size: dense ? 14 : 16, color: fg),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: context.musicFlowTypography.label.copyWith(
                color: fg,
                fontSize: dense ? 12 : 13,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 卡片颜色 token（对齐 Web 语义色板）。
const Map<String, Color> haosCardColorTokens = <String, Color>{
  'amber': Color(0xFFF2B63D),
  'red': Color(0xFFE5484D),
  'orange': Color(0xFFF76B15),
  'green': Color(0xFF46A758),
  'blue': Color(0xFF4D8DFF),
  'purple': Color(0xFFC934E1),
  'cyan': Color(0xFF22D3EE),
};

/// 解析卡片颜色：'state'/'none'/null 返回 null；语义色或 #RRGGBB 返回对应颜色。
Color? haosCardAccent(String? color) {
  if (color == null || color == 'state' || color == 'none') return null;
  final token = haosCardColorTokens[color];
  if (token != null) return token;
  if (RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(color)) {
    return Color(int.parse('FF${color.substring(1)}', radix: 16));
  }
  return haosCardColorTokens['amber'];
}

/// 域名的本地化名称（未收录则原样返回域名）。
String haosDomainLabel(HaosStrings s, String domain) {
  final key = 'haos.domain.$domain';
  return s.has(key) ? s.t(key) : domain;
}

/// 统一小圆角/描边面板装饰。
BoxDecoration haosPanelDecoration(BuildContext context, {Color? color}) {
  final colors = context.musicFlowColors;
  return BoxDecoration(
    color: color ?? colors.raised,
    borderRadius: context.musicFlowRadii.surface,
    border: Border.all(color: colors.divider),
  );
}
