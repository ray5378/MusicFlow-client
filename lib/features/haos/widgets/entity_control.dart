import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';

import '../logic/entity_control.dart' as ec;
import '../logic/haos_format.dart';
import '../logic/haos_strings.dart';
import '../models/haos_models.dart';
import '../state/haos_controller.dart';
import 'haos_ui.dart';

/// HAOS 实体控件（镜像 Web 端 EntityControl.vue）：按域与 attributes 渲染开关/滑块/
/// 色板/温控/窗帘/媒体/门锁/场景按钮/数值/下拉/文本控件，并带乐观状态与 3s 超时回退。
class EntityControl extends ConsumerStatefulWidget {
  const EntityControl({super.key, required this.entity, required this.strings});

  final HaEntity entity;
  final HaosStrings strings;

  @override
  ConsumerState<EntityControl> createState() => _EntityControlState();
}

class _EntityControlState extends ConsumerState<EntityControl> {
  bool _busy = false;

  // 乐观状态（开关/静音/门锁）：等待 WS 回推前先切视觉，失败或 3s 超时回退。
  bool? _optimisticOn;
  bool? _mutedOptimistic;
  String? _lockOptimistic;
  Timer? _optimisticTimer;
  Timer? _mutedTimer;
  Timer? _lockTimer;

  // 本地拖动值（避免等待 WS 推送时滑块回弹）。
  double? _brightnessDraft;
  double? _colorTempDraft;
  double? _fanPctDraft;
  double? _coverPosDraft;
  double? _volumeDraft;
  double? _tempDraft;
  late TextEditingController _textController;

  HaEntity get _entity => widget.entity;
  HaosStrings get _s => widget.strings;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(text: _textValue());
  }

  String _textValue() {
    final attrs = _entity.attributes;
    final domain = _entity.domain;
    final raw = domain == 'text' || domain == 'input_text'
        ? attrs['value']
        : _entity.state;
    return '${raw ?? ''}';
  }

  @override
  void didUpdateWidget(covariant EntityControl oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.entity;
    final cur = widget.entity;
    if (old.state != cur.state) {
      _clearOptimisticOn();
      _clearLockOptimistic();
    }
    if (old.attributes['is_volume_muted'] != cur.attributes['is_volume_muted']) {
      _clearMutedOptimistic();
    }
    if (old.state != cur.state ||
        old.attributes['brightness'] != cur.attributes['brightness'] ||
        old.attributes['color_temp_kelvin'] !=
            cur.attributes['color_temp_kelvin'] ||
        old.attributes['percentage'] != cur.attributes['percentage'] ||
        old.attributes['current_position'] !=
            cur.attributes['current_position'] ||
        old.attributes['volume_level'] != cur.attributes['volume_level'] ||
        old.attributes['temperature'] != cur.attributes['temperature']) {
      _brightnessDraft = null;
      _colorTempDraft = null;
      _fanPctDraft = null;
      _coverPosDraft = null;
      _volumeDraft = null;
      _tempDraft = null;
    }
    if (old.entityId != cur.entityId ||
        old.attributes['value'] != cur.attributes['value']) {
      _textController.text = _textValue();
    }
  }

  @override
  void dispose() {
    _optimisticTimer?.cancel();
    _mutedTimer?.cancel();
    _lockTimer?.cancel();
    _textController.dispose();
    super.dispose();
  }

  void _clearOptimisticOn() {
    _optimisticTimer?.cancel();
    _optimisticTimer = null;
    _optimisticOn = null;
  }

  void _clearMutedOptimistic() {
    _mutedTimer?.cancel();
    _mutedTimer = null;
    _mutedOptimistic = null;
  }

  void _clearLockOptimistic() {
    _lockTimer?.cancel();
    _lockTimer = null;
    _lockOptimistic = null;
  }

  Future<bool> _run(
    String action, [
    dynamic value,
    String kind = 'act',
  ]) async {
    if (!mounted) return false;
    setState(() => _busy = true);
    final err = await ref
        .read(haosControllerProvider.notifier)
        .runAction(
          _entity.entityId,
          action,
          value,
          _s.t('haos.control.actionFailed'),
        );
    if (!mounted) return false;
    setState(() => _busy = false);
    if (err != null) {
      haosToast(context, err, error: true);
      return false;
    }
    return true;
  }

  double _toNumber(dynamic v) {
    if (v is num) return v.toDouble();
    return double.tryParse('$v') ?? 0;
  }

  @override
  Widget build(BuildContext context) {
    final connected = ref.watch(
      haosControllerProvider.select((st) => st.status.connected),
    );
    final toggleDomains = ref.watch(
      haosControllerProvider.select((st) => st.status.toggleDomains),
    );
    final entity = _entity;
    final cap = ec.getEntityCapabilities(entity, toggleDomains);
    final unavailable = isEntityUnavailable(entity);
    final disabled = !connected || unavailable;
    final attrs = entity.attributes;
    final isLightOn = entity.domain == 'light' && entity.state == 'on';

    final showControls =
        cap.toggle ||
        cap.push ||
        cap.cover ||
        cap.media ||
        cap.lock ||
        cap.number ||
        cap.text ||
        cap.selectOptions.isNotEmpty ||
        cap.hvacModes.isNotEmpty ||
        cap.brightness ||
        cap.colorTemp ||
        cap.color ||
        cap.fanPercentage ||
        entity.domain == 'climate';
    if (!showControls) return const SizedBox.shrink();

    final rows = <Widget>[];

    if (cap.toggle) {
      final isOn = _optimisticOn ?? entity.state == 'on';
      rows.add(
        Row(
          children: <Widget>[
            Switch(
              value: isOn,
              onChanged: disabled || _busy
                  ? null
                  : (next) => _onToggle(next),
            ),
            if (disabled)
              Expanded(
                child: Text(
                  connected
                      ? _s.t('haos.control.entityUnavailable')
                      : _s.t('haos.control.notConnected'),
                  style: context.musicFlowTypography.metadata.copyWith(
                    color: context.musicFlowColors.muted,
                  ),
                ),
              ),
          ],
        ),
      );
    }

    if (cap.fanPercentage) {
      final pct = _fanPctDraft ?? _toNumber(attrs['percentage']).roundToDouble();
      rows.add(
        _SliderRow(
          value: pct.clamp(0, 100).toDouble(),
          min: 0,
          max: 100,
          label: '${pct.round()}%',
          enabled: !disabled && !_busy,
          onChanged: (v) => setState(() => _fanPctDraft = v),
          onChangeEnd: (v) {
            setState(() => _fanPctDraft = v);
            unawaited(_run('set_percentage', v.round(), 'fan'));
          },
        ),
      );
    }

    if (cap.brightness && isLightOn) {
      final b = _toNumber(attrs['brightness']);
      final pct =
          _brightnessDraft ??
          ((b / 255 * 100).round().clamp(0, 100)).toDouble();
      rows.add(
        _SliderRow(
          value: pct,
          min: 0,
          max: 100,
          label: '${pct.round()}%',
          enabled: !disabled && !_busy,
          onChanged: (v) => setState(() => _brightnessDraft = v),
          onChangeEnd: (v) {
            setState(() => _brightnessDraft = v);
            unawaited(_run('set_brightness', ((v / 100) * 255).round()));
          },
        ),
      );
    }

    if (cap.colorTemp && isLightOn) {
      final minK = _toNumber(attrs['min_color_temp_kelvin'] ?? 2000);
      final maxK = _toNumber(attrs['max_color_temp_kelvin'] ?? 6500);
      final cur =
          _colorTempDraft ??
          _toNumber(attrs['color_temp_kelvin'] ?? (minK + maxK) / 2);
      rows.add(
        _SliderRow(
          value: cur.clamp(minK, maxK).toDouble(),
          min: minK,
          max: maxK,
          stepDivisions: ((maxK - minK) / 50).round().clamp(1, 200),
          label: '${cur.round()}K',
          enabled: !disabled && !_busy,
          onChanged: (v) => setState(() => _colorTempDraft = v),
          onChangeEnd: (v) {
            setState(() => _colorTempDraft = v);
            unawaited(_run('set_color_temp', v.round()));
          },
        ),
      );
    }

    if (cap.color && isLightOn) {
      rows.add(
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            for (final preset in ec.rgbPresets)
              _Swatch(
                key: ValueKey<String>('haos-color-${preset.key}'),
                color: Color.fromARGB(
                  255,
                  preset.rgb[0],
                  preset.rgb[1],
                  preset.rgb[2],
                ),
                tooltip: preset.key,
                onTap: disabled || _busy
                    ? null
                    : () => _run('set_color', preset.rgb),
              ),
          ],
        ),
      );
    }

    if (entity.domain == 'climate') {
      final unit = attrs['unit_of_measurement'] is String
          ? attrs['unit_of_measurement'] as String
          : '°C';
      final range = cap.temperatureRange;
      final target =
          _tempDraft ?? _toNumber(attrs['temperature'] ?? attrs['current_temperature'] ?? 20);
      rows.add(
        Row(
          children: <Widget>[
            HaosChipButton(
              label: '−',
              dense: true,
              onPressed: disabled || _busy
                  ? null
                  : () => _onTargetTemp((target - range.step).clamp(range.min, range.max)),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '${target.toStringAsFixed(target == target.roundToDouble() ? 0 : 1)} $unit',
                textAlign: TextAlign.center,
                style: context.musicFlowTypography.label,
              ),
            ),
            const SizedBox(width: 6),
            HaosChipButton(
              label: '+',
              dense: true,
              onPressed: disabled || _busy
                  ? null
                  : () => _onTargetTemp((target + range.step).clamp(range.min, range.max)),
            ),
          ],
        ),
      );
      if (cap.hvacModes.isNotEmpty) {
        rows.add(
          _DropdownRow(
            value: entity.state,
            options: cap.hvacModes,
            enabled: !disabled && !_busy,
            onChanged: (v) => unawaited(_run('set_hvac_mode', v)),
          ),
        );
      }
      if (cap.fanModes.isNotEmpty) {
        rows.add(
          _DropdownRow(
            value: '${attrs['fan_mode'] ?? ''}',
            options: cap.fanModes,
            enabled: !disabled && !_busy,
            onChanged: (v) => unawaited(_run('set_fan_mode', v)),
          ),
        );
      }
      if (cap.presetModes.isNotEmpty) {
        rows.add(
          _DropdownRow(
            value: '${attrs['preset_mode'] ?? ''}',
            options: cap.presetModes,
            enabled: !disabled && !_busy,
            onChanged: (v) => unawaited(_run('set_preset_mode', v)),
          ),
        );
      }
    }

    if (cap.cover) {
      rows.add(
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            HaosChipButton(
              label: _s.t('haos.control.open'),
              dense: true,
              onPressed: disabled || _busy
                  ? null
                  : () => _run('open_cover'),
            ),
            HaosChipButton(
              label: _s.t('haos.control.stop'),
              dense: true,
              onPressed: disabled || _busy
                  ? null
                  : () => _run('stop_cover'),
            ),
            HaosChipButton(
              label: _s.t('haos.control.close'),
              dense: true,
              onPressed: disabled || _busy
                  ? null
                  : () => _run('close_cover'),
            ),
          ],
        ),
      );
      if (cap.coverPosition) {
        final pos =
            _coverPosDraft ??
            _toNumber(attrs['current_position']).roundToDouble();
        rows.add(
          _SliderRow(
            value: pos.clamp(0, 100).toDouble(),
            min: 0,
            max: 100,
            label: '${pos.round()}%',
            enabled: !disabled && !_busy,
            onChanged: (v) => setState(() => _coverPosDraft = v),
            onChangeEnd: (v) {
              setState(() => _coverPosDraft = v);
              unawaited(_run('set_position', v.round(), 'cover'));
            },
          ),
        );
      }
    }

    if (cap.media) {
      final playing = entity.state == 'playing';
      final muted =
          _mutedOptimistic ?? attrs['is_volume_muted'] == true;
      rows.add(
        Wrap(
          spacing: 4,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            HaosChipButton(
              label: _s.t('haos.control.prev'),
              icon: 'mdi:skip-previous',
              dense: true,
              onPressed: disabled || _busy
                  ? null
                  : () => _run('media_previous_track', null, 'media'),
            ),
            HaosChipButton(
              label: _s.t('haos.control.playPause'),
              icon: playing ? 'mdi:pause' : 'mdi:play',
              dense: true,
              onPressed: disabled || _busy
                  ? null
                  : () => _run('media_play_pause', null, 'media'),
            ),
            HaosChipButton(
              label: _s.t('haos.control.next'),
              icon: 'mdi:skip-next',
              dense: true,
              onPressed: disabled || _busy
                  ? null
                  : () => _run('media_next_track', null, 'media'),
            ),
            if (cap.mute)
              HaosChipButton(
                label: _s.t('haos.control.mute'),
                icon: muted ? 'mdi:volume-off' : 'mdi:volume-high',
                dense: true,
                onPressed: disabled || _busy ? null : _onToggleMute,
              ),
          ],
        ),
      );
      if (cap.mediaSources.isNotEmpty) {
        rows.add(
          _DropdownRow(
            value: '${attrs['source'] ?? ''}',
            options: cap.mediaSources,
            placeholder: _s.t('haos.control.source'),
            enabled: !disabled && !_busy,
            onChanged: (v) => unawaited(_run('select_source', v, 'source')),
          ),
        );
      }
      if (cap.volume) {
        final vol =
            _volumeDraft ?? (_toNumber(attrs['volume_level']) * 100);
        rows.add(
          _SliderRow(
            value: vol.clamp(0, 100).toDouble(),
            min: 0,
            max: 100,
            label: '${vol.round()}%',
            enabled: !disabled && !_busy,
            onChanged: (v) => setState(() => _volumeDraft = v),
            onChangeEnd: (v) {
              setState(() => _volumeDraft = v);
              unawaited(_run('volume_set', v.round() / 100, 'volume'));
            },
          ),
        );
      }
    }

    if (cap.lock) {
      final lockState = _lockOptimistic ?? entity.state;
      rows.add(
        Align(
          alignment: Alignment.centerLeft,
          child: HaosChipButton(
            label: lockState == 'locked'
                ? _s.t('haos.control.unlock')
                : _s.t('haos.control.lock'),
            dense: true,
            selected: lockState != 'locked',
            onPressed: disabled || _busy ? null : _onToggleLock,
          ),
        ),
      );
    }

    if (cap.push) {
      final isButton =
          entity.domain == 'button' || entity.domain == 'input_button';
      rows.add(
        Align(
          alignment: Alignment.centerLeft,
          child: HaosChipButton(
            label: isButton
                ? _s.t('haos.control.press')
                : _s.t('haos.control.activate'),
            dense: true,
            selected: true,
            onPressed: disabled || _busy
                ? null
                : () => _run(cap.pushAction),
          ),
        ),
      );
    }

    if (cap.number) {
      final value = double.tryParse(entity.state) ?? 0;
      final range = cap.numberRange;
      rows.add(
        Row(
          children: <Widget>[
            HaosChipButton(
              label: '−',
              dense: true,
              onPressed: disabled || _busy
                  ? null
                  : () => _run(
                      'set_value',
                      (value - range.step).clamp(range.min, range.max),
                      'number',
                    ),
            ),
            Expanded(
              child: Text(
                _numText(value),
                textAlign: TextAlign.center,
                style: context.musicFlowTypography.label,
              ),
            ),
            HaosChipButton(
              label: '+',
              dense: true,
              onPressed: disabled || _busy
                  ? null
                  : () => _run(
                      'set_value',
                      (value + range.step).clamp(range.min, range.max),
                      'number',
                    ),
            ),
          ],
        ),
      );
    }

    if (cap.selectOptions.isNotEmpty) {
      rows.add(
        _DropdownRow(
          value: entity.state,
          options: cap.selectOptions,
          enabled: !disabled && !_busy,
          onChanged: (v) => unawaited(_run('select_option', v, 'select')),
        ),
      );
    }

    if (cap.text) {
      rows.add(
        Row(
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: _textController,
                enabled: !disabled && !_busy,
                maxLength: cap.textMax.round(),
                style: context.musicFlowTypography.body,
                decoration: InputDecoration(
                  isDense: true,
                  counterText: '',
                  filled: true,
                  fillColor: context.musicFlowColors.raised,
                  border: OutlineInputBorder(
                    borderRadius: context.musicFlowRadii.control,
                    borderSide: BorderSide(
                      color: context.musicFlowColors.controlBoundary,
                    ),
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                ),
                onSubmitted: (_) => _onTextSubmit(),
              ),
            ),
            const SizedBox(width: 6),
            HaosChipButton(
              label: _s.t('haos.control.submit'),
              dense: true,
              onPressed: disabled || _busy ? null : _onTextSubmit,
            ),
          ],
        ),
      );
    }

    return Opacity(
      opacity: disabled ? 0.72 : 1,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (var i = 0; i < rows.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(height: 6),
            rows[i],
          ],
        ],
      ),
    );
  }

  String _numText(double v) {
    if (v == v.roundToDouble()) return v.round().toString();
    return v.toString();
  }

  Future<void> _onToggle(bool next) async {
    if (_busy) return;
    _optimisticTimer?.cancel();
    setState(() => _optimisticOn = next);
    _optimisticTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _optimisticOn != null) {
        setState(_clearOptimisticOn);
      }
    });
    final ok = await _run('toggle', null, 'toggle');
    if (!ok && mounted) setState(_clearOptimisticOn);
  }

  Future<void> _onToggleMute() async {
    if (_busy) return;
    final want = !(_mutedOptimistic ?? _entity.attributes['is_volume_muted'] == true);
    _mutedTimer?.cancel();
    setState(() => _mutedOptimistic = want);
    _mutedTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _mutedOptimistic != null) {
        setState(_clearMutedOptimistic);
      }
    });
    final ok = await _run('volume_mute', want, 'media');
    if (!ok && mounted) setState(_clearMutedOptimistic);
  }

  Future<void> _onToggleLock() async {
    if (_busy) return;
    final lockState = _lockOptimistic ?? _entity.state;
    final action = lockState == 'locked' ? 'unlock' : 'lock';
    _lockTimer?.cancel();
    setState(() => _lockOptimistic = action == 'unlock' ? 'unlocked' : 'locked');
    _lockTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _lockOptimistic != null) {
        setState(_clearLockOptimistic);
      }
    });
    final ok = await _run(action, null, 'lock');
    if (!ok && mounted) setState(_clearLockOptimistic);
  }

  void _onTargetTemp(double v) {
    setState(() => _tempDraft = v);
    unawaited(_run('set_temperature', v, 'temp'));
  }

  void _onTextSubmit() {
    unawaited(_run('set_value', _textController.text, 'text'));
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.value,
    required this.min,
    required this.max,
    required this.label,
    required this.enabled,
    required this.onChanged,
    required this.onChangeEnd,
    this.stepDivisions,
  });

  final double value;
  final double min;
  final double max;
  final String label;
  final bool enabled;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;
  final int? stepDivisions;

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    return Row(
      children: <Widget>[
        Expanded(
          child: SizedBox(
            height: 28,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              ),
              child: Slider(
                value: value.clamp(min, max).toDouble(),
                min: min,
                max: max,
                divisions: stepDivisions,
                activeColor: colors.accent,
                inactiveColor: colors.divider,
                onChanged: enabled ? onChanged : null,
                onChangeEnd: enabled ? onChangeEnd : null,
              ),
            ),
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(
            label,
            textAlign: TextAlign.right,
            style: context.musicFlowTypography.metadata.copyWith(
              color: colors.muted,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    super.key,
    required this.color,
    required this.tooltip,
    this.onTap,
  });

  final Color color;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: MusicFlowPressable(
        onPressed: onTap,
        borderRadius: BorderRadius.circular(12),
        minimumSize: const Size(28, 28),
        semanticLabel: tooltip,
        child: Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(
              color: context.musicFlowColors.controlBoundary,
            ),
          ),
        ),
      ),
    );
  }
}

class _DropdownRow extends StatelessWidget {
  const _DropdownRow({
    required this.value,
    required this.options,
    required this.enabled,
    required this.onChanged,
    this.placeholder,
  });

  final String value;
  final List<String> options;
  final bool enabled;
  final ValueChanged<String> onChanged;
  final String? placeholder;

  @override
  Widget build(BuildContext context) {
    final colors = context.musicFlowColors;
    final hasValue = options.contains(value);
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: context.musicFlowRadii.control,
        border: Border.all(color: colors.controlBoundary),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          isDense: true,
          value: hasValue ? value : null,
          hint: Text(
            placeholder ?? '—',
            style: context.musicFlowTypography.metadata.copyWith(
              color: colors.muted,
            ),
          ),
          dropdownColor: colors.surface,
          style: context.musicFlowTypography.label.copyWith(color: colors.ink),
          icon: Icon(AppIcons.chevronDown, size: 16, color: colors.muted),
          items: options
              .map(
                (opt) => DropdownMenuItem<String>(
                  value: opt,
                  child: Text(
                    opt,
                    overflow: TextOverflow.ellipsis,
                    style: context.musicFlowTypography.label.copyWith(
                      color: colors.ink,
                    ),
                  ),
                ),
              )
              .toList(),
          onChanged: enabled
              ? (v) {
                  if (v != null) onChanged(v);
                }
              : null,
        ),
      ),
    );
  }
}
