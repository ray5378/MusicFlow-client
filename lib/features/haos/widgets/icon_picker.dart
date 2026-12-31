import 'package:flutter/material.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';

import '../logic/haos_strings.dart';
import '../logic/icon_search.dart';
import '../logic/mdi_registry.dart';
import '../models/haos_models.dart';
import 'haos_icon.dart';
import 'haos_inputs.dart';
import 'haos_ui.dart';

/// 图标选择结果：[icon] 为 null 表示恢复 HA 默认图标。
class HaosIconPickerResult {
  const HaosIconPickerResult(this.icon);

  final String? icon;
}

/// 打开 MDI 图标选择器：取消返回 null。
Future<HaosIconPickerResult?> showHaosIconPicker(
  BuildContext context, {
  required HaosStrings strings,
  String current = '',
  String domain = '',
  HaEntity? entity,
}) {
  return showDialog<HaosIconPickerResult>(
    context: context,
    useRootNavigator: true,
    builder: (dialogContext) => _IconPickerDialog(
      strings: strings,
      current: current,
      domain: domain,
      entity: entity,
    ),
  );
}

class _IconPickerDialog extends StatefulWidget {
  const _IconPickerDialog({
    required this.strings,
    required this.current,
    required this.domain,
    required this.entity,
  });

  final HaosStrings strings;
  final String current;
  final String domain;
  final HaEntity? entity;

  @override
  State<_IconPickerDialog> createState() => _IconPickerDialogState();
}

class _IconPickerDialogState extends State<_IconPickerDialog> {
  final TextEditingController _queryCtrl = TextEditingController();
  String _query = '';
  bool _loading = true;
  bool _error = false;
  List<String> _recent = const <String>[];

  HaosStrings get s => widget.strings;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    await MdiRegistry.ensureLoaded();
    final recent = await MdiRegistry.getRecentIcons();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = MdiRegistry.error.isNotEmpty && !MdiRegistry.isLoaded;
      _recent = recent
          .where((icon) => MdiRegistry.hasIcon(icon))
          .take(20)
          .toList();
    });
  }

  String _shortName(String icon) {
    return icon.startsWith('mdi:') ? icon.substring(4) : icon;
  }

  void _choose(String icon) {
    final full = icon.startsWith('mdi:') ? icon : 'mdi:$icon';
    MdiRegistry.pushRecentIcon(full);
    Navigator.of(context).pop(HaosIconPickerResult(full));
  }

  void _restoreDefault() {
    Navigator.of(context).pop(const HaosIconPickerResult(null));
  }

  List<String> _recommended() {
    return recommendIconsFor(
      entity: widget.entity,
      domain: widget.domain,
    ).where((icon) => MdiRegistry.hasIcon(icon)).toList();
  }

  String _fallbackIcon() {
    final rec = recommendIconsFor(entity: widget.entity, domain: widget.domain);
    return rec.isNotEmpty ? rec.first : 'mdi:home';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    final q = _query.trim();
    return HaosDialogFrame(
      title: s.t('haos.icon.title'),
      maxWidth: 640,
      closeLabel: s.t('haos.editor.cancel'),
      footer: _buildFooter(context),
      child: Padding(
        padding: EdgeInsets.all(context.musicFlowSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            HaosTextInput(
              controller: _queryCtrl,
              hintText: s.t('haos.icon.searchPlaceholder'),
              prefixIcon: 'mdi:magnify',
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 10),
            if (_loading)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      s.t('haos.icon.loading'),
                      style: context.musicFlowTypography.metadata.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              )
            else if (_error)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Text(
                  s.t('haos.icon.loadFailed'),
                  textAlign: TextAlign.center,
                  style: context.musicFlowTypography.metadata.copyWith(
                    color: colors.muted,
                  ),
                ),
              )
            else ...<Widget>[
              if (q.isEmpty) ...<Widget>[
                if (_recommended().isNotEmpty) ...<Widget>[
                  HaosFieldLabel(s.t('haos.icon.recommended')),
                  const SizedBox(height: 6),
                  _grid(context, _recommended()),
                  const SizedBox(height: 12),
                ],
                if (_recent.isNotEmpty) ...<Widget>[
                  HaosFieldLabel(s.t('haos.icon.recent')),
                  const SizedBox(height: 6),
                  _grid(context, _recent),
                  const SizedBox(height: 12),
                ],
              ] else ...<Widget>[
                HaosFieldLabel(s.t('haos.icon.results')),
                const SizedBox(height: 6),
                Builder(
                  builder: (context) {
                    final results = searchIconNames(
                      MdiRegistry.allNames,
                      q,
                      limit: 180,
                    ).map((n) => n.startsWith('mdi:') ? n : 'mdi:$n').toList();
                    if (results.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Text(
                          s.t('haos.icon.empty'),
                          textAlign: TextAlign.center,
                          style: context.musicFlowTypography.metadata.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      );
                    }
                    return _grid(context, results);
                  },
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _grid(BuildContext context, List<String> icons) {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: <Widget>[
        for (final icon in icons)
          _IconCell(
            key: ValueKey<String>('haos-icon-cell-$icon'),
            icon: icon,
            label: _shortName(icon),
            selected: widget.current == icon,
            onTap: () => _choose(icon),
          ),
      ],
    );
  }

  Widget _buildFooter(BuildContext context) {
    final colors = context.musicFlowColors;
    final current = widget.current.isNotEmpty
        ? widget.current
        : _fallbackIcon();
    return Row(
      children: <Widget>[
        HaosFieldLabel(s.t('haos.icon.current')),
        const SizedBox(width: 8),
        HaosIcon(current, size: 20, color: colors.ink),
        const Spacer(),
        MusicFlowButton.ghost(
          label: s.t('haos.icon.restoreDefault'),
          onPressed: _restoreDefault,
        ),
        const SizedBox(width: 8),
        MusicFlowButton.ghost(
          label: s.t('haos.picker.cancel'),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }
}

class _IconCell extends StatelessWidget {
  const _IconCell({
    super.key,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    return Tooltip(
      message: label,
      child: MusicFlowPressable(
        onPressed: onTap,
        borderRadius: context.musicFlowRadii.control,
        minimumSize: const Size(72, 52),
        semanticLabel: label,
        child: Container(
          width: 84,
          height: 54,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          decoration: BoxDecoration(
            color: selected
                ? colors.accent.withValues(alpha: 0.14)
                : Colors.transparent,
            borderRadius: context.musicFlowRadii.control,
            border: Border.all(
              color: selected
                  ? colors.accent.withValues(alpha: 0.55)
                  : Colors.transparent,
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              HaosIcon(icon, size: 22, color: colors.ink),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: context.musicFlowTypography.metadata.copyWith(
                  color: colors.muted,
                  fontSize: 10,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
