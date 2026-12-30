import 'package:flutter/material.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';

import 'haos_icon.dart';

/// 紧凑文本输入框（弹窗表单/搜索筛选统一风格）。
class HaosTextInput extends StatelessWidget {
  const HaosTextInput({
    super.key,
    required this.controller,
    this.hintText,
    this.maxLength,
    this.obscureText = false,
    this.keyboardType,
    this.onChanged,
    this.onSubmitted,
    this.prefixIcon,
    this.suffix,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String? hintText;
  final int? maxLength;
  final bool obscureText;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final String? prefixIcon;
  final Widget? suffix;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    final border = OutlineInputBorder(
      borderRadius: context.musicFlowRadii.control,
      borderSide: BorderSide(color: colors.controlBoundary),
    );
    final focused = OutlineInputBorder(
      borderRadius: context.musicFlowRadii.control,
      borderSide: BorderSide(color: colors.accent, width: 1.5),
    );
    return TextField(
      controller: controller,
      obscureText: obscureText,
      keyboardType: keyboardType,
      maxLength: maxLength,
      autofocus: autofocus,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      style: context.musicFlowTypography.body.copyWith(
        color: colors.ink,
        fontSize: 13,
      ),
      decoration: InputDecoration(
        isDense: true,
        counterText: '',
        hintText: hintText,
        hintStyle: context.musicFlowTypography.metadata.copyWith(
          color: colors.muted,
          fontSize: 13,
        ),
        filled: true,
        fillColor: colors.raised,
        prefixIcon: prefixIcon == null
            ? null
            : Padding(
                padding: const EdgeInsets.only(left: 10, right: 6),
                child: HaosIcon(prefixIcon!, size: 16, color: colors.muted),
              ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 32,
          minHeight: 32,
        ),
        suffixIcon: suffix,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 10,
        ),
        enabledBorder: border,
        focusedBorder: focused,
        errorBorder: border,
        border: border,
      ),
    );
  }
}

class HaosSelectOption<T> {
  const HaosSelectOption(this.value, this.label);

  final T value;
  final String label;
}

/// 紧凑下拉选择（对齐弹窗里的 el-select 尺寸）。
class HaosSelect<T> extends StatelessWidget {
  const HaosSelect({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.enabled = true,
    this.width,
  });

  final T value;
  final List<HaosSelectOption<T>> options;
  final ValueChanged<T?>? onChanged;
  final bool enabled;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    final hasValue = options.any((o) => o.value == value);
    final child = Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: context.musicFlowRadii.control,
        border: Border.all(color: colors.controlBoundary),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: hasValue ? value : null,
          isExpanded: true,
          isDense: true,
          hint: Text(
            '',
            style: context.musicFlowTypography.metadata,
          ),
          icon: HaosIcon('mdi:chevron-down', size: 18, color: colors.muted),
          dropdownColor: colors.surface,
          borderRadius: context.musicFlowRadii.surface,
          style: context.musicFlowTypography.body.copyWith(
            color: colors.ink,
            fontSize: 13,
          ),
          items: <DropdownMenuItem<T>>[
            for (final o in options)
              DropdownMenuItem<T>(
                value: o.value,
                child: Text(
                  o.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: enabled ? onChanged : null,
        ),
      ),
    );
    if (width != null) return SizedBox(width: width, child: child);
    return child;
  }
}

/// 紧凑开关行（标签 + Switch，弹窗内使用）。
class HaosSwitchRow extends StatelessWidget {
  const HaosSwitchRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    final enabled = onChanged != null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Flexible(
          child: Text(
            label,
            style: context.musicFlowTypography.metadata.copyWith(
              color: enabled ? colors.ink : colors.muted,
              fontSize: 13,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Switch(
          value: value,
          onChanged: onChanged,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ],
    );
  }
}
