import 'package:flutter/material.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/features/haos/widgets/haos_entry_hover_float.dart';
import 'package:musicflow_client/l10n/generated/app_localizations.dart';

class MusicFlowSettingsSection extends StatelessWidget {
  const MusicFlowSettingsSection({
    super.key,
    required this.title,
    required this.children,
    this.description,
  });

  final String title;
  final String? description;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        MusicFlowSectionHeader(title: title, description: description),
        SizedBox(height: context.musicFlowSpacing.xs),
        ...children,
      ],
    );
  }
}

class MusicFlowSettingRow extends StatelessWidget {
  const MusicFlowSettingRow({
    super.key,
    required this.icon,
    required this.title,
    this.description,
    this.value,
    this.trailing,
    this.onPressed,
    this.selected = false,
    this.destructive = false,
    this.semanticLabel,
    this.iconWidget,
  });

  final IconData icon;
  final String title;
  final String? description;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onPressed;
  final bool selected;
  final bool destructive;
  final String? semanticLabel;

  /// 可选的 Widget 图标：非空时用它替代 [icon]（供 HAOS 官方品牌 logo 等
  /// 无法用 IconData 承载的矢量图标使用）。
  final Widget? iconWidget;

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    final loc = AppLocalizations.of(context);
    final accent = destructive ? colors.error : colors.accent;
    final label =
        semanticLabel ??
        <String>[
          title,
          if (value != null) value!,
          if (description != null) description!,
          if (selected) loc.settings_selected,
        ].join('，');

    return Padding(
      padding: EdgeInsets.only(bottom: context.musicFlowSpacing.xs),
      // 设置页所有行统一悬停浮起（与侧边栏/抽屉同一套行形态规格）。
      child: HaosEntryHoverFloat(
        borderRadius: context.musicFlowRadii.control,
        selected: selected,
        child: MusicFlowPressable(
          semanticLabel: label,
          selected: selected,
          onPressed: onPressed,
          minimumSize: const Size(double.infinity, 72),
          child: AnimatedContainer(
            duration: context.musicFlowMotion.resolve(
              context,
              context.musicFlowMotion.state,
            ),
            curve: context.musicFlowMotion.easeOut,
            padding: EdgeInsets.symmetric(
              horizontal: context.musicFlowSpacing.sm,
              vertical: context.musicFlowSpacing.xs,
            ),
            decoration: BoxDecoration(
              color: selected
                  ? accent.withValues(alpha: 0.1)
                  : Colors.transparent,
              borderRadius: context.musicFlowRadii.control,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: <Widget>[
                SizedBox.square(
                  dimension: context.musicFlowInteraction.minimumTouchTarget,
                  // Widget 图标（HAOS 品牌logo）与 Icon 同色：经 IconTheme 下发。
                  child: IconTheme(
                    data: IconThemeData(color: accent, size: 22),
                    child: Center(
                      child:
                          iconWidget ??
                          Icon(icon, size: 22, color: accent),
                    ),
                  ),
                ),
                SizedBox(width: context.musicFlowSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        title,
                        style: context.musicFlowTypography.title.copyWith(
                          color: destructive ? colors.error : colors.ink,
                        ),
                      ),
                      if (description != null || value != null) ...<Widget>[
                        SizedBox(height: context.musicFlowSpacing.xxs),
                        Text(
                          <String>[
                            if (value != null) value!,
                            if (description != null) description!,
                          ].join(' · '),
                          style: context.musicFlowTypography.body.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(width: context.musicFlowSpacing.sm),
                trailing ??
                    Icon(AppIcons.chevronRight, size: 20, color: colors.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class MusicFlowToggleSettingRow extends StatelessWidget {
  const MusicFlowToggleSettingRow({
    super.key,
    required this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
    this.description,
    this.iconWidget,
  });

  final IconData icon;
  final String title;
  final String? description;
  final bool value;
  final ValueChanged<bool> onChanged;
  final Widget? iconWidget;

  @override
  Widget build(BuildContext context) {
    final loc = AppLocalizations.of(context);
    return MusicFlowSettingRow(
      icon: icon,
      iconWidget: iconWidget,
      title: title,
      description: description,
      selected: value,
      semanticLabel: description == null
          ? loc.settings_toggle_semantics_no_desc(
              title,
              value ? loc.settings_toggle_enabled : loc.settings_toggle_disabled,
            )
          : loc.settings_toggle_semantics(
              title,
              value ? loc.settings_toggle_enabled : loc.settings_toggle_disabled,
              description!,
            ),
      onPressed: () => onChanged(!value),
      trailing: _MusicFlowToggle(value: value),
    );
  }
}

class MusicFlowChoiceRow extends StatelessWidget {
  const MusicFlowChoiceRow({
    super.key,
    required this.title,
    required this.selected,
    required this.onPressed,
    this.description,
    this.icon = AppIcons.radio,
  });

  final String title;
  final String? description;
  final bool selected;
  final VoidCallback onPressed;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return MusicFlowSettingRow(
      icon: icon,
      title: title,
      description: description,
      selected: selected,
      onPressed: onPressed,
      trailing: Icon(
        selected ? AppIcons.radioSelected : AppIcons.radio,
        size: 22,
        color: selected ? context.musicFlowColors.accent : context.musicFlowColors.muted,
      ),
    );
  }
}

class MusicFlowProviderSettingRow extends StatelessWidget {
  const MusicFlowProviderSettingRow({
    super.key,
    required this.index,
    required this.title,
    required this.description,
    required this.enabled,
    required this.onChanged,
    this.onConfigure,
    this.configureLabel,
  });

  final int index;
  final String title;
  final String description;
  final bool enabled;
  final ValueChanged<bool> onChanged;
  final VoidCallback? onConfigure;
  final String? configureLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    final spacing = context.musicFlowSpacing;
    final loc = AppLocalizations.of(context);
    final configLabel = configureLabel ?? loc.settings_configure;

    return Padding(
      padding: EdgeInsets.only(bottom: spacing.xs),
      child: AnimatedContainer(
        duration: context.musicFlowMotion.resolve(context, context.musicFlowMotion.state),
        curve: context.musicFlowMotion.easeOut,
        padding: EdgeInsets.symmetric(
          horizontal: spacing.xs,
          vertical: spacing.xs,
        ),
        decoration: BoxDecoration(
          color: enabled
              ? colors.accent.withValues(alpha: 0.08)
              : Colors.transparent,
          borderRadius: context.musicFlowRadii.control,
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final dragHandle = ReorderableDragStartListener(
              index: index,
              child: Semantics(
                button: true,
                label: loc.settings_provider_drag_semantics(title),
                child: SizedBox.square(
                  dimension: context.musicFlowInteraction.minimumTouchTarget,
                  child: Center(
                    child: Icon(
                      AppIcons.dragHandle,
                      size: 22,
                      color: colors.muted,
                    ),
                  ),
                ),
              ),
            );
            final details = Padding(
              padding: EdgeInsets.symmetric(vertical: spacing.xxs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: context.musicFlowTypography.title),
                  SizedBox(height: spacing.xxs),
                  Text(
                    description,
                    style: context.musicFlowTypography.body.copyWith(
                      color: colors.muted,
                    ),
                  ),
                  SizedBox(height: spacing.xxs),
                  Text(
                    enabled ? loc.settings_status_enabled : loc.settings_status_disabled,
                    style: context.musicFlowTypography.metadata.copyWith(
                      color: enabled ? colors.accent : colors.muted,
                    ),
                  ),
                ],
              ),
            );
            final configureButton = onConfigure == null
                ? null
                : MusicFlowIconButton(
                    icon: AppIcons.settings,
                    label: '$configLabel$title',
                    onPressed: onConfigure,
                  );
            final toggle = MusicFlowPressable(
              semanticLabel: loc.settings_provider_toggle_semantics(
                enabled ? loc.settings_disable : loc.settings_enable,
                title,
              ),
              selected: enabled,
              onPressed: () => onChanged(!enabled),
              minimumSize: const Size(60, 48),
              borderRadius: context.musicFlowRadii.pill,
              child: Center(child: _MusicFlowToggle(value: enabled)),
            );
            final textScale = MediaQuery.textScalerOf(context).scale(1);
            final stackActions = constraints.maxWidth < 420 || textScale >= 1.4;

            if (stackActions) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      dragHandle,
                      SizedBox(width: spacing.xs),
                      Expanded(child: details),
                    ],
                  ),
                  SizedBox(height: spacing.xs),
                  Padding(
                    padding: EdgeInsetsDirectional.only(
                      start:
                          context.musicFlowInteraction.minimumTouchTarget +
                          spacing.xs,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        if (configureButton != null) ...<Widget>[
                          configureButton,
                          SizedBox(width: spacing.xs),
                        ],
                        toggle,
                      ],
                    ),
                  ),
                ],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                dragHandle,
                SizedBox(width: spacing.xs),
                Expanded(child: details),
                if (configureButton != null) ...<Widget>[
                  SizedBox(width: spacing.xs),
                  configureButton,
                ],
                SizedBox(width: spacing.xs),
                toggle,
              ],
            );
          },
        ),
      ),
    );
  }
}

class MusicFlowProviderListSkeleton extends StatelessWidget {
  const MusicFlowProviderListSkeleton({super.key, this.count = 4, this.padding});

  final int count;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding:
          padding ??
          EdgeInsets.fromLTRB(
            context.musicFlowSpacing.md,
            context.musicFlowSpacing.sm,
            context.musicFlowSpacing.md,
            context.musicFlowSpacing.xxl,
          ),
      itemCount: count + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: EdgeInsets.only(bottom: context.musicFlowSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const MusicFlowSkeleton.line(width: 120, height: 22),
                SizedBox(height: context.musicFlowSpacing.xs),
                const MusicFlowSkeleton.line(width: 260),
              ],
            ),
          );
        }

        return Padding(
          padding: EdgeInsets.only(bottom: context.musicFlowSpacing.md),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const MusicFlowSkeleton.circle(size: 48),
              SizedBox(width: context.musicFlowSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const MusicFlowSkeleton.line(height: 17),
                    SizedBox(height: context.musicFlowSpacing.xs),
                    const MusicFlowSkeleton.line(),
                    SizedBox(height: context.musicFlowSpacing.xs),
                    const MusicFlowSkeleton.line(width: 72, height: 10),
                  ],
                ),
              ),
              SizedBox(width: context.musicFlowSpacing.sm),
              const MusicFlowSkeleton(width: 60, height: 30),
            ],
          ),
        );
      },
    );
  }
}

class MusicFlowMetricBlock extends StatelessWidget {
  const MusicFlowMetricBlock({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.detail,
  });

  final IconData icon;
  final String label;
  final String value;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: <String>[label, value, if (detail != null) detail!].join('，'),
      child: ExcludeSemantics(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: context.musicFlowSpacing.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox.square(
                dimension: context.musicFlowInteraction.minimumTouchTarget,
                child: Center(
                  child: Icon(icon, size: 22, color: context.musicFlowColors.accent),
                ),
              ),
              SizedBox(width: context.musicFlowSpacing.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      value,
                      style: context.musicFlowTypography.headline.copyWith(
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    SizedBox(height: context.musicFlowSpacing.xxs),
                    Text(label, style: context.musicFlowTypography.label),
                    if (detail != null) ...<Widget>[
                      SizedBox(height: context.musicFlowSpacing.xxs),
                      Text(
                        detail!,
                        style: context.musicFlowTypography.metadata.copyWith(
                          color: context.musicFlowColors.muted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MusicFlowToggle extends StatelessWidget {
  const _MusicFlowToggle({required this.value});

  final bool value;

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    final motion = context.musicFlowMotion;

    return AnimatedContainer(
      duration: motion.resolve(context, motion.state),
      curve: motion.easeOut,
      width: 52,
      height: 30,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: value ? colors.accent : colors.raised,
        borderRadius: context.musicFlowRadii.pill,
        border: Border.all(
          color: value ? colors.accent : colors.controlBoundary,
        ),
      ),
      child: AnimatedAlign(
        duration: motion.resolve(context, motion.state),
        curve: motion.easeOut,
        alignment: value
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: value ? colors.onAccent : colors.muted,
            shape: BoxShape.circle,
          ),
          child: const SizedBox.square(dimension: 22),
        ),
      ),
    );
  }
}