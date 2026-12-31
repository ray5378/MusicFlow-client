import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';

import '../logic/entity_filter.dart';
import '../logic/haos_format.dart';
import '../logic/haos_strings.dart';
import '../logic/icon_map.dart';
import '../models/haos_models.dart';
import '../state/haos_controller.dart';
import 'haos_icon.dart';
import 'haos_inputs.dart';
import 'haos_ui.dart';

/// 打开实体选择器：返回选中的 entity_id 列表；取消返回 null。
///
/// 镜像 Web 端 EntityPicker.vue：搜索 / 域筛选 / 区域筛选 / 显示隐藏禁用；
/// [multiple] 多选（[lockedIds] 已锁定不可取消），单选覆盖为最后点击项。
Future<List<String>?> showHaosEntityPicker(
  BuildContext context, {
  required HaosStrings strings,
  bool multiple = false,
  List<String> selected = const <String>[],
  List<String> lockedIds = const <String>[],
}) {
  return showDialog<List<String>>(
    context: context,
    useRootNavigator: true,
    builder: (dialogContext) => _EntityPickerDialog(
      strings: strings,
      multiple: multiple,
      selected: selected,
      lockedIds: lockedIds,
    ),
  );
}

class _EntityPickerDialog extends ConsumerStatefulWidget {
  const _EntityPickerDialog({
    required this.strings,
    required this.multiple,
    required this.selected,
    required this.lockedIds,
  });

  final HaosStrings strings;
  final bool multiple;
  final List<String> selected;
  final List<String> lockedIds;

  @override
  ConsumerState<_EntityPickerDialog> createState() =>
      _EntityPickerDialogState();
}

class _EntityPickerDialogState extends ConsumerState<_EntityPickerDialog> {
  final TextEditingController _queryCtrl = TextEditingController();
  String _query = '';
  String _domain = '';
  String _area = '';
  bool _showHiddenDisabled = false;
  final Set<String> _picked = <String>{};

  HaosStrings get s => widget.strings;

  @override
  void initState() {
    super.initState();
    if (!widget.multiple && widget.selected.isNotEmpty) {
      _picked.add(widget.selected.first);
    }
  }

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  void _toggle(String entityId) {
    if (widget.lockedIds.contains(entityId)) return;
    setState(() {
      if (widget.multiple) {
        if (!_picked.remove(entityId)) _picked.add(entityId);
      } else {
        _picked
          ..clear()
          ..add(entityId);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(haosControllerProvider);
    final colors = context.musicFlowColors;
    final entities = state.entityList;
    final areas = state.areas;
    final lockedSet = widget.lockedIds.toSet();
    final domains = listAvailableDomains(entities, _showHiddenDisabled);
    final areaOptions = listAvailableAreas(entities, areas);
    final filtered = filterEntities(
      entities,
      areas,
      HaosEntityFilterOptions(
        query: _query,
        domain: _domain,
        area: _area,
        showHiddenDisabled: _showHiddenDisabled,
      ),
    );
    filtered.sort((a, b) {
      final x = (a.areaName ?? '').compareTo(b.areaName ?? '');
      return x != 0 ? x : a.name.compareTo(b.name);
    });

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(12),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 720,
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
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
                  context.musicFlowSpacing.md,
                  context.musicFlowSpacing.sm,
                  context.musicFlowSpacing.sm,
                  context.musicFlowSpacing.xs,
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        s.t('haos.picker.entityTitle'),
                        style: context.musicFlowTypography.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    MusicFlowIconButton(
                      icon: AppIcons.close,
                      label: s.t('haos.editor.cancel'),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: colors.divider),
              // 必须用 Flexible 包裹中间区：外层 Column(mainAxisSize.min)
              // 给非 flex 子项传无限高度约束，中间区的内层 Column 里的
              // Flexible（实体列表）会与无限约束冲突直接布局炸裂，表现为
              // 弹窗内容渲染失败、只剩全屏 ModalBarrier 阴影（编辑流程卡死）。
              Flexible(
                child: Padding(
                  padding: EdgeInsets.all(context.musicFlowSpacing.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: <Widget>[
                          SizedBox(
                            width: 240,
                            child: HaosTextInput(
                              controller: _queryCtrl,
                              hintText: s.t('haos.picker.searchPlaceholder'),
                              prefixIcon: 'mdi:magnify',
                              onChanged: (v) => setState(() => _query = v),
                            ),
                          ),
                          HaosSelect<String>(
                            width: 160,
                            value: _domain,
                            options: <HaosSelectOption<String>>[
                              HaosSelectOption(
                                '',
                                s.t('haos.picker.allDomains'),
                              ),
                              for (final d in domains)
                                HaosSelectOption(d, haosDomainLabel(s, d)),
                            ],
                            onChanged: (v) => setState(() => _domain = v ?? ''),
                          ),
                          HaosSelect<String>(
                            width: 160,
                            value: _area,
                            options: <HaosSelectOption<String>>[
                              HaosSelectOption('', s.t('haos.picker.allAreas')),
                              for (final a in areaOptions)
                                HaosSelectOption(a.areaId, a.name),
                              HaosSelectOption(
                                unassignedArea,
                                s.t('haos.picker.unassigned'),
                              ),
                            ],
                            onChanged: (v) => setState(() => _area = v ?? ''),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: <Widget>[
                          HaosSwitchRow(
                            label: s.t('haos.picker.showHidden'),
                            value: _showHiddenDisabled,
                            onChanged: (v) =>
                                setState(() => _showHiddenDisabled = v),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              widget.multiple
                                  ? s.t(
                                      'haos.picker.entityMultiHint',
                                      <String, String>{
                                        'count': '${_picked.length}',
                                      },
                                    )
                                  : s.t('haos.picker.entitySingleHint'),
                              textAlign: TextAlign.end,
                              style: context.musicFlowTypography.metadata
                                  .copyWith(color: colors.muted, fontSize: 12),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Flexible(
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 120),
                          decoration: BoxDecoration(
                            borderRadius: context.musicFlowRadii.surface,
                            border: Border.all(color: colors.divider),
                          ),
                          padding: const EdgeInsets.all(4),
                          child: filtered.isEmpty
                              ? Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 24,
                                  ),
                                  child: Text(
                                    s.t('haos.picker.empty'),
                                    textAlign: TextAlign.center,
                                    style: context.musicFlowTypography.metadata
                                        .copyWith(color: colors.muted),
                                  ),
                                )
                              : SingleChildScrollView(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: <Widget>[
                                      for (final e in filtered)
                                        _row(context, e, lockedSet),
                                    ],
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: colors.divider),
              Padding(
                padding: EdgeInsets.all(context.musicFlowSpacing.sm),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    MusicFlowButton.ghost(
                      label: s.t('haos.picker.cancel'),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    const SizedBox(width: 8),
                    MusicFlowButton(
                      label: s.t('haos.picker.confirm'),
                      onPressed: _picked.isEmpty
                          ? null
                          : () => Navigator.of(
                              context,
                            ).pop(_picked.toList(growable: false)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, HaEntity e, Set<String> lockedSet) {
    final colors = context.musicFlowColors;
    final picked = _picked.contains(e.entityId);
    final locked = lockedSet.contains(e.entityId);
    final tone = stateTone(e);
    final toneColor = switch (tone) {
      'on' => colors.accent,
      'unavailable' => colors.muted,
      _ => colors.ink,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: MusicFlowPressable(
        key: ValueKey<String>('haos-picker-row-${e.entityId}'),
        onPressed: locked ? null : () => _toggle(e.entityId),
        borderRadius: context.musicFlowRadii.control,
        minimumSize: const Size(0, 44),
        semanticLabel: e.name,
        child: Opacity(
          opacity: locked ? 0.65 : 1,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
            decoration: BoxDecoration(
              color: picked
                  ? colors.accent.withValues(alpha: 0.12)
                  : Colors.transparent,
              borderRadius: context.musicFlowRadii.control,
              border: Border.all(
                color: picked
                    ? colors.accent.withValues(alpha: 0.5)
                    : Colors.transparent,
              ),
            ),
            child: Row(
              children: <Widget>[
                HaosIcon(resolveEntityIcon(e), size: 20, color: colors.muted),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        e.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.musicFlowTypography.label.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        e.entityId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.musicFlowTypography.metadata.copyWith(
                          color: colors.muted,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  flex: 0,
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 120),
                        child: Text(
                          formatStateText(e, s),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.musicFlowTypography.metadata.copyWith(
                            color: toneColor,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      if ((e.areaName ?? '').isNotEmpty)
                        Text(
                          e.areaName!,
                          style: context.musicFlowTypography.metadata.copyWith(
                            color: colors.muted,
                            fontSize: 11,
                          ),
                        ),
                      if (e.hidden) _tag(context, s.t('haos.picker.hidden')),
                      if (e.disabled)
                        _tag(context, s.t('haos.picker.disabled')),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 18,
                  child: picked || locked
                      ? HaosIcon('mdi:check', size: 16, color: colors.accent)
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tag(BuildContext context, String text) {
    final colors = context.musicFlowColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: context.musicFlowRadii.control,
        border: Border.all(color: colors.controlBoundary),
      ),
      child: Text(
        text,
        style: context.musicFlowTypography.metadata.copyWith(
          color: colors.muted,
          fontSize: 10,
        ),
      ),
    );
  }
}
