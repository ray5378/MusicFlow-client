import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';

import '../logic/haos_strings.dart';
import '../logic/icon_wall.dart';
import '../models/haos_models.dart';
import '../state/haos_controller.dart';
import 'haos_inputs.dart';
import 'haos_ui.dart';
import 'icon_wall.dart';

/// 「移动到视图」弹窗：选择目标视图，确认后从当前视图移除并追加到目标视图最后一个分区。
Future<bool> showHaosMoveToViewDialog(
  BuildContext context, {
  required HaosStrings strings,
  required HaosCard card,
}) async {
  final result = await showDialog<bool>(
    context: context,
    useRootNavigator: true,
    builder: (dialogContext) => _MoveToViewDialog(strings: strings, card: card),
  );
  return result == true;
}

class _MoveToViewDialog extends ConsumerStatefulWidget {
  const _MoveToViewDialog({required this.strings, required this.card});

  final HaosStrings strings;
  final HaosCard card;

  @override
  ConsumerState<_MoveToViewDialog> createState() => _MoveToViewDialogState();
}

class _MoveToViewDialogState extends ConsumerState<_MoveToViewDialog> {
  String _targetId = '';

  HaosStrings get s => widget.strings;

  @override
  void initState() {
    super.initState();
    final state = ref.read(haosControllerProvider);
    final views = state.dashboard.views;
    final activeId = state.activeViewId;
    for (final v in views) {
      if (v.id != activeId) {
        _targetId = v.id;
        break;
      }
    }
  }

  void _confirm() {
    if (_targetId.isEmpty) return;
    final controller = ref.read(haosControllerProvider.notifier);
    final activeId = ref.read(haosControllerProvider).activeViewId;
    controller.updateDashboard((draft) {
      final from = draft.views.where((v) => v.id == activeId).firstOrNull;
      final to = draft.views.where((v) => v.id == _targetId).firstOrNull;
      if (from == null || to == null) return;
      for (final sec in from.sections) {
        sec.cards.removeWhere((c) => c.id == widget.card.id);
      }
      if (to.sections.isEmpty) to.sections.add(createSection());
      to.sections.last.cards.add(widget.card.copy());
    });
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(haosControllerProvider);
    final views = state.dashboard.views;
    return HaosDialogFrame(
      title: s.t('haos.wall.moveToView'),
      maxWidth: 360,
      closeLabel: s.t('haos.editor.cancel'),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: <Widget>[
          MusicFlowButton.ghost(
            label: s.t('haos.editor.cancel'),
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 8),
          MusicFlowButton(
            label: s.t('haos.editor.save'),
            onPressed: _targetId.isEmpty ? null : _confirm,
          ),
        ],
      ),
      child: Padding(
        padding: EdgeInsets.all(context.musicFlowSpacing.sm),
        child: HaosSelect<String>(
          value: _targetId,
          options: <HaosSelectOption<String>>[
            for (final v in views)
              HaosSelectOption(
                v.id,
                v.title.isEmpty ? s.t('haos.toolbar.untitledView') : v.title,
              ),
          ],
          onChanged: (v) => setState(() => _targetId = v ?? ''),
        ),
      ),
    );
  }
}

/// 视图设置弹窗：改名 / 列数（实时预览）/ 视图左移右移 / 删除视图。
Future<void> showHaosViewSettingsDialog(
  BuildContext context, {
  required HaosStrings strings,
}) {
  return showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (dialogContext) => _ViewSettingsDialog(strings: strings),
  );
}

class _ViewSettingsDialog extends ConsumerStatefulWidget {
  const _ViewSettingsDialog({required this.strings});

  final HaosStrings strings;

  @override
  ConsumerState<_ViewSettingsDialog> createState() =>
      _ViewSettingsDialogState();
}

class _ViewSettingsDialogState extends ConsumerState<_ViewSettingsDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  int _columns = 0;

  HaosStrings get s => widget.strings;

  @override
  void initState() {
    super.initState();
    final view = ref.read(haosControllerProvider).activeView;
    _nameCtrl.text = view?.title ?? '';
    _columns = view?.columns ?? 0;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  void _save() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      haosToast(context, s.t('haos.views.emptyName'));
      return;
    }
    final viewId = ref.read(haosControllerProvider).activeViewId;
    final columns = _columns == 0 ? null : _columns;
    ref.read(haosControllerProvider.notifier).updateDashboard((draft) {
      final view = draft.views.where((v) => v.id == viewId).firstOrNull;
      if (view == null) return;
      view.title = name;
      view.columns = columns;
    });
    Navigator.of(context).pop();
  }

  void _move(int dir) {
    final viewId = ref.read(haosControllerProvider).activeViewId;
    ref.read(haosControllerProvider.notifier).updateDashboard((draft) {
      final idx = draft.views.indexWhere((v) => v.id == viewId);
      final target = idx + dir;
      if (idx < 0 || target < 0 || target >= draft.views.length) return;
      final tmp = draft.views[idx];
      draft.views[idx] = draft.views[target];
      draft.views[target] = tmp;
    });
  }

  Future<void> _delete() async {
    final state = ref.read(haosControllerProvider);
    final views = state.dashboard.views;
    if (views.length <= 1) {
      haosToast(context, s.t('haos.views.lastViewCannotDelete'));
      return;
    }
    final current = state.activeView;
    final name = (current?.title ?? '').isEmpty
        ? s.t('haos.toolbar.untitledView')
        : current!.title;
    final ok = await haosConfirm(
      context,
      title: s.t('haos.views.deleteTitle'),
      message: s.t('haos.views.deleteConfirm', <String, String>{'name': name}),
      confirmLabel: s.t('haos.views.delete'),
      cancelLabel: s.t('haos.editor.cancel'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    final viewId = ref.read(haosControllerProvider).activeViewId;
    ref.read(haosControllerProvider.notifier).updateDashboard((draft) {
      draft.views.removeWhere((v) => v.id == viewId);
    });
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(haosControllerProvider);
    final view = state.activeView;
    final views = state.dashboard.views;
    final idx = views.indexWhere((v) => v.id == view?.id);
    final colors = context.musicFlowColors;
    final previewView = view?.copy();
    if (previewView != null) {
      previewView.columns = _columns == 0 ? null : _columns;
    }
    return HaosDialogFrame(
      title: s.t('haos.views.settings'),
      maxWidth: 860,
      closeLabel: s.t('haos.editor.cancel'),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: <Widget>[
          MusicFlowButton.ghost(
            label: s.t('haos.editor.cancel'),
            onPressed: () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 8),
          MusicFlowButton(
            label: s.t('haos.editor.save'),
            onPressed: _save,
          ),
        ],
      ),
      child: Padding(
        padding: EdgeInsets.all(context.musicFlowSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            HaosFieldLabel(s.t('haos.views.name')),
            const SizedBox(height: 6),
            HaosTextInput(
              controller: _nameCtrl,
              maxLength: 100,
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 12),
            HaosFieldLabel(s.t('haos.wall.columns')),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: HaosSelect<int>(
                width: 200,
                value: _columns,
                options: <HaosSelectOption<int>>[
                  HaosSelectOption<int>(0, s.t('haos.wall.auto')),
                  for (var n = 1; n <= 12; n++)
                    HaosSelectOption<int>(n, '$n'),
                ],
                onChanged: (v) => setState(() => _columns = v ?? 0),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: colors.canvas,
                borderRadius: context.musicFlowRadii.surface,
                border: Border.all(color: colors.divider),
              ),
              child: previewView == null
                  ? const SizedBox.shrink()
                  : IconWall(view: previewView, strings: s, preview: true),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                HaosChipButton(
                  dense: true,
                  label: s.t('haos.views.moveLeft'),
                  onPressed: idx <= 0 ? null : () => _move(-1),
                ),
                HaosChipButton(
                  dense: true,
                  label: s.t('haos.views.moveRight'),
                  onPressed: idx < 0 || idx >= views.length - 1
                      ? null
                      : () => _move(1),
                ),
                HaosChipButton(
                  dense: true,
                  destructive: true,
                  label: s.t('haos.views.delete'),
                  onPressed: views.length <= 1 ? null : _delete,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
