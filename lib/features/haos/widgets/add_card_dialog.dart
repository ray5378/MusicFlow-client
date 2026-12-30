import 'package:flutter/material.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';

import '../logic/haos_strings.dart';
import 'entity_picker.dart';
import 'haos_icon.dart';
import 'haos_ui.dart';

/// 添加卡片对话框的选择结果：[type] 卡片类型，[entities] 初始实体列表（按卡片 tab 选择时为空）。
typedef HaosAddCardPick = ({String type, List<String> entities});

const List<String> _singleTypes = <String>[
  'tile',
  'button',
  'entities',
  'camera',
];

const List<String> _cardTypes = <String>[
  'grid',
  'tile',
  'button',
  'entities',
  'heading',
  'camera',
];

const Map<String, String> _cardIcons = <String, String>{
  'grid': 'mdi:view-grid-plus-outline',
  'tile': 'mdi:view-grid-outline',
  'button': 'mdi:gesture-tap-button',
  'entities': 'mdi:format-list-bulleted',
  'heading': 'mdi:format-header-1',
  'camera': 'mdi:video-outline',
};

/// HA 式添加卡片弹窗（按实体 / 按卡片）：镜像 Web 端 AddCardDialog.vue。
Future<HaosAddCardPick?> showHaosAddCardDialog(
  BuildContext context, {
  required HaosStrings strings,
}) {
  return showDialog<HaosAddCardPick>(
    context: context,
    useRootNavigator: true,
    builder: (dialogContext) => _AddCardDialog(strings: strings),
  );
}

class _AddCardDialog extends StatefulWidget {
  const _AddCardDialog({required this.strings});

  final HaosStrings strings;

  @override
  State<_AddCardDialog> createState() => _AddCardDialogState();
}

class _AddCardDialogState extends State<_AddCardDialog> {
  String _tab = 'entity';
  String _pickType = 'tile';

  HaosStrings get s => widget.strings;

  Future<void> _pickEntities() async {
    final ids = await showHaosEntityPicker(
      context,
      strings: s,
      multiple: _pickType == 'entities',
    );
    if (!mounted || ids == null || ids.isEmpty) return;
    Navigator.of(context).pop((type: _pickType, entities: ids));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    return HaosDialogFrame(
      title: s.t('haos.wall.pickCardTitle'),
      maxWidth: 720,
      closeLabel: s.t('haos.editor.cancel'),
      headerTabs: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          HaosChipButton(
            dense: true,
            label: s.t('haos.wall.byEntity'),
            selected: _tab == 'entity',
            onPressed: () => setState(() => _tab = 'entity'),
          ),
          const SizedBox(width: 4),
          HaosChipButton(
            dense: true,
            label: s.t('haos.wall.byCard'),
            selected: _tab == 'card',
            onPressed: () => setState(() => _tab = 'card'),
          ),
        ],
      ),
      footer: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: <Widget>[
          MusicFlowButton.ghost(
            label: s.t('haos.editor.cancel'),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
      child: Padding(
        padding: EdgeInsets.all(context.musicFlowSpacing.sm),
        child: _tab == 'entity'
            ? _buildByEntity(context)
            : _buildByCard(context, colors),
      ),
    );
  }

  Widget _buildByEntity(BuildContext context) {
    final colors = context.musicFlowColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          s.t('haos.wall.tapAuto'),
          style: context.musicFlowTypography.metadata.copyWith(
            color: colors.muted,
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: <Widget>[
            for (final ct in _singleTypes)
              HaosChipButton(
                dense: true,
                label: s.t('haos.cards.$ct'),
                selected: _pickType == ct,
                onPressed: () => setState(() => _pickType = ct),
              ),
          ],
        ),
        const SizedBox(height: 14),
        MusicFlowButton(
          label: s.t('haos.editor.pickEntity'),
          leadingIcon: AppIcons.add,
          onPressed: _pickEntities,
        ),
      ],
    );
  }

  Widget _buildByCard(BuildContext context, MusicFlowColors colors) {
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: <Widget>[
        for (final ct in _cardTypes)
          MusicFlowPressable(
            key: ValueKey<String>('haos-addcard-$ct'),
            onPressed: () => Navigator.of(
              context,
            ).pop((type: ct, entities: const <String>[])),
            borderRadius: context.musicFlowRadii.surface,
            minimumSize: const Size(150, 84),
            semanticLabel: s.t('haos.cards.$ct'),
            child: Container(
              width: 158,
              height: 86,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: colors.raised,
                borderRadius: context.musicFlowRadii.surface,
                border: Border.all(color: colors.divider),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  HaosIcon(_cardIcons[ct]!, size: 26, color: colors.ink),
                  const SizedBox(height: 6),
                  Text(
                    s.t('haos.cards.$ct'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.musicFlowTypography.label.copyWith(
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
