// HAOS 页面（Flutter 版，镜像 Web 端 frontend/src/views/Haos/index.vue）：
// 页头状态 + 未配置/冲突横幅 + 视图页签与编辑工具栏 + 图标墙 + 全部编辑弹窗编排。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';

import '../logic/haos_strings.dart';
import '../logic/icon_wall.dart';
import '../logic/save_queue.dart';
import '../models/haos_models.dart';
import '../state/haos_controller.dart';
import '../widgets/add_card_dialog.dart';
import '../widgets/grid_card_dialog.dart';
import '../widgets/ha_card_dialog.dart';
import '../widgets/haos_connection_dialog.dart';
import '../widgets/haos_icon.dart';
import '../widgets/haos_ui.dart';
import '../widgets/icon_wall.dart';
import '../widgets/view_dialogs.dart';

const Color _haosGreen = Color(0xFF3FB950);
const Color _haosAmber = Color(0xFFD29922);

class HaosPage extends ConsumerStatefulWidget {
  const HaosPage({super.key});

  @override
  ConsumerState<HaosPage> createState() => _HaosPageState();
}

class _HaosPageState extends ConsumerState<HaosPage> {
  HaosStrings? _strings;
  String _lang = '';
  bool _entering = false;
  bool _finishing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_enterPage());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final lang = HaosStrings.normalizeLang(
      Localizations.maybeLocaleOf(context)?.languageCode,
    );
    if (_strings == null || lang != _lang) {
      _lang = lang;
      unawaited(
        HaosStrings.load(lang).then((value) {
          if (!mounted) return;
          setState(() => _strings = value);
        }),
      );
    }
  }

  @override
  void dispose() {
    try {
      ref.read(haosControllerProvider.notifier).disconnectSocket();
    } catch (_) {
      // provider 可能已随页面销毁：忽略。
    }
    super.dispose();
  }

  HaosController get _ctl => ref.read(haosControllerProvider.notifier);

  Future<void> _enterPage() async {
    if (_entering) return;
    _entering = true;
    try {
      final state = ref.read(haosControllerProvider);
      if (!state.loaded) {
        await _ctl.load();
        if (!mounted) return;
        final after = ref.read(haosControllerProvider);
        if (after.loadError.isNotEmpty) {
          haosToast(context, after.loadError, error: true);
        }
      } else {
        await _ctl.refreshStatus();
      }
      if (!mounted) return;
      final now = ref.read(haosControllerProvider);
      if (!now.disabled && now.loadError.isEmpty) {
        unawaited(_ctl.connectSocket());
      }
    } finally {
      _entering = false;
    }
  }

  Future<void> _reloadPage() async {
    await _ctl.load();
    if (!mounted) return;
    final state = ref.read(haosControllerProvider);
    if (!state.disabled && state.loadError.isEmpty) {
      unawaited(_ctl.connectSocket());
    }
  }

  Future<void> _toggleEditing() async {
    final editing = ref.read(haosControllerProvider).editing;
    if (!editing) {
      _ctl.setEditing(true);
      return;
    }
    setState(() => _finishing = true);
    try {
      _ctl.setEditing(false);
      await _ctl.flushSave();
    } finally {
      if (mounted) setState(() => _finishing = false);
    }
  }

  Future<void> _openConnDialog() async {
    final s = _strings;
    if (s == null) return;
    await showHaosConnectionDialog(context, strings: s);
  }

  Future<void> _onReloadDashboard() async {
    final s = _strings;
    if (s == null) return;
    final ok = await haosConfirm(
      context,
      title: s.t('haos.conflict.confirmTitle'),
      message: s.t('haos.conflict.reloadConfirm'),
      confirmLabel: s.t('haos.conflict.reload'),
      cancelLabel: s.t('haos.editor.cancel'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    final err = await _ctl.reloadDashboard();
    if (err != null && err.isNotEmpty && mounted) {
      haosToast(context, err, error: true);
    }
  }

  HaosView? _findView(HaosDashboard draft, String viewId) {
    for (final v in draft.views) {
      if (v.id == viewId) return v;
    }
    return draft.views.isEmpty ? null : draft.views.first;
  }

  // ---------- 视图与分区 ----------

  void _addView() {
    final s = _strings;
    if (s == null) return;
    final views = ref.read(haosControllerProvider).dashboard.views;
    final id = nextViewId(views);
    _ctl.updateDashboard((draft) {
      draft.views.add(
        HaosView(
          id: id,
          title: s.t('haos.views.defaultName', {
            'index': '${draft.views.length + 1}',
          }),
          sections: <HaosSection>[createSection()],
        ),
      );
    });
    _ctl.setActiveView(id);
  }

  void _addSection() {
    final viewId = ref.read(haosControllerProvider).activeViewId;
    _ctl.updateDashboard((draft) {
      final view = _findView(draft, viewId);
      if (view != null) view.sections.add(createSection());
    });
  }

  // ---------- 卡片增删改 ----------

  Future<void> _openAddCardDialog({String? sectionId}) async {
    final s = _strings;
    if (s == null) return;
    final pick = await showHaosAddCardDialog(context, strings: s);
    if (pick == null || !mounted) return;
    if (pick.type == 'grid') {
      final card = await showGridCardDialog(context, strings: s, edit: false);
      if (card == null || !mounted) return;
      _submitCard(card, isAdd: true, sectionId: sectionId);
      return;
    }
    final card = await showHaCardDialog(
      context,
      strings: s,
      edit: false,
      cardType: pick.type,
      initialEntities: pick.entities,
    );
    if (card == null || !mounted) return;
    _submitCard(card, isAdd: true, sectionId: sectionId);
  }

  Future<void> _openEditCard(HaosCard card) async {
    final s = _strings;
    if (s == null) return;
    if (card.type == 'grid') {
      final next = await showGridCardDialog(
        context,
        strings: s,
        edit: true,
        card: card.copy(),
      );
      if (next == null || !mounted) return;
      _submitCard(next, isAdd: false);
      return;
    }
    final next = await showHaCardDialog(
      context,
      strings: s,
      edit: true,
      cardType: card.type,
      card: card.copy(),
    );
    if (next == null || !mounted) return;
    _submitCard(next, isAdd: false);
  }

  void _insertCardIntoView(HaosView view, HaosCard card, String? sectionId) {
    if (view.sections.isEmpty) view.sections.add(createSection());
    HaosSection? target;
    if (sectionId != null) {
      for (final sec in view.sections) {
        if (sec.id == sectionId) {
          target = sec;
          break;
        }
      }
    }
    target ??= view.sections.last;
    target.cards.add(card);
  }

  void _replaceCardInView(HaosView view, HaosCard card) {
    for (final sec in view.sections) {
      final idx = sec.cards.indexWhere((c) => c.id == card.id);
      if (idx >= 0) {
        sec.cards[idx] = card;
        return;
      }
    }
  }

  void _submitCard(HaosCard card, {required bool isAdd, String? sectionId}) {
    final viewId = ref.read(haosControllerProvider).activeViewId;
    _ctl.updateDashboard((draft) {
      final view = _findView(draft, viewId);
      if (view == null) return;
      if (isAdd) {
        _insertCardIntoView(view, card, sectionId);
      } else {
        _replaceCardInView(view, card);
      }
    });
  }

  Future<void> _confirmDeleteCard(HaosCard card) async {
    final s = _strings;
    if (s == null) return;
    final ok = await haosConfirm(
      context,
      title: s.t('haos.editor.deleteCard'),
      message: s.t('haos.editor.deleteConfirm'),
      confirmLabel: s.t('haos.editor.delete'),
      cancelLabel: s.t('haos.editor.cancel'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    final viewId = ref.read(haosControllerProvider).activeViewId;
    _ctl.updateDashboard((draft) {
      final view = _findView(draft, viewId);
      if (view == null) return;
      for (final sec in view.sections) {
        sec.cards.removeWhere((c) => c.id == card.id);
      }
    });
  }

  void _duplicateCard(HaosCard card) {
    final viewId = ref.read(haosControllerProvider).activeViewId;
    _ctl.updateDashboard((draft) {
      final view = _findView(draft, viewId);
      if (view == null) return;
      for (final sec in view.sections) {
        final idx = sec.cards.indexWhere((c) => c.id == card.id);
        if (idx >= 0) {
          sec.cards.insert(idx + 1, cloneCardWithNewIds(card));
          return;
        }
      }
    });
  }

  Future<void> _onSectionCommand(String cmd, HaosSection section) async {
    final s = _strings;
    if (s == null) return;
    final viewId = ref.read(haosControllerProvider).activeViewId;
    if (cmd == 'moveLeft' || cmd == 'moveRight') {
      _ctl.updateDashboard((draft) {
        final view = _findView(draft, viewId);
        if (view == null) return;
        view.sections = moveSection(
          view.sections,
          section.id,
          cmd == 'moveLeft' ? -1 : 1,
        );
      });
      return;
    }
    if (cmd == 'clear' || cmd == 'delete') {
      final isClear = cmd == 'clear';
      final ok = await haosConfirm(
        context,
        title: s.t(
          isClear ? 'haos.wall.clearSection' : 'haos.wall.deleteSection',
        ),
        message: s.t(
          isClear
              ? 'haos.wall.clearSectionConfirm'
              : 'haos.wall.deleteSectionConfirm',
          <String, String>{'count': '${section.cards.length}'},
        ),
        confirmLabel: s.t('haos.editor.delete'),
        cancelLabel: s.t('haos.editor.cancel'),
        destructive: true,
      );
      if (!ok || !mounted) return;
      _ctl.updateDashboard((draft) {
        final view = _findView(draft, viewId);
        if (view == null) return;
        view.sections = isClear
            ? clearSection(view.sections, section.id)
            : deleteSection(view.sections, section.id);
      });
    }
  }

  void _onIconWallReorder(List<HaosSection> nextSections) {
    final viewId = ref.read(haosControllerProvider).activeViewId;
    _ctl.updateDashboard((draft) {
      final view = _findView(draft, viewId);
      if (view != null) view.sections = nextSections;
    });
  }

  Future<void> _loadSampleLayout() async {
    final s = _strings;
    if (s == null) return;
    final state = ref.read(haosControllerProvider);
    final hasUsable = state.entityList.any(
      (e) => !e.hidden && !e.disabled && e.state != 'unavailable',
    );
    if (!hasUsable) {
      haosToast(context, s.t('haos.wall.sampleEmpty'), error: true);
      return;
    }
    final ok = await haosConfirm(
      context,
      title: s.t('haos.wall.loadSample'),
      message: s.t('haos.wall.sampleConfirm'),
      confirmLabel: s.t('haos.wall.loadSample'),
      cancelLabel: s.t('haos.editor.cancel'),
    );
    if (!ok || !mounted) return;
    final sample = buildSampleIconWallView(
      state.entityList,
      state.status.toggleDomains,
      title: s.t('haos.wall.sampleTitle'),
    );
    final viewId = ref.read(haosControllerProvider).activeViewId;
    _ctl.updateDashboard((draft) {
      final view = _findView(draft, viewId);
      if (view == null) return;
      view.columns = null;
      view.sections = sample.sections;
    });
  }

  // ---------- 页头/状态 ----------

  String _statusText(HaosStrings s, HaosStatus st) {
    if (!st.configured) return s.t('haos.connection.unconfigured');
    if (st.connected) {
      return st.haVersion.isNotEmpty
          ? s.t('haos.connection.connectedVersion', {'version': st.haVersion})
          : s.t('haos.connection.connected');
    }
    if (st.state == 'connecting') return s.t('haos.connection.connecting');
    if (st.reconnectAttempt > 0) {
      return s.t('haos.connection.disconnectedAttempt', {
        'count': '${st.reconnectAttempt}',
      });
    }
    return s.t('haos.connection.disconnected');
  }

  Widget _buildHeader(HaosStrings s, HaosState state, HaosController ctl) {
    final colors = context.musicFlowColors;
    final st = state.status;
    final dotColor = !st.configured
        ? colors.muted
        : st.connected
        ? _haosGreen
        : st.state == 'connecting'
        ? _haosAmber
        : colors.error;
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: colors.raised,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: colors.divider),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
              ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 260),
                child: Text(
                  _statusText(s, st),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.musicFlowTypography.metadata.copyWith(
                    color: st.connected ? colors.ink : colors.muted,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (st.configured && !st.connected)
          HaosChipButton(
            label: state.reconnecting
                ? s.t('haos.connection.connecting')
                : s.t('haos.connection.retry'),
            icon: 'mdi:refresh',
            dense: true,
            onPressed: state.reconnecting
                ? null
                : () => unawaited(ctl.reconnect()),
          ),
        HaosChipButton(
          label: s.t('haos.connection.settings'),
          icon: 'mdi:cog-outline',
          dense: true,
          onPressed: _openConnDialog,
        ),
        if (state.loaded && !state.disabled)
          HaosChipButton(
            label: state.editing
                ? s.t('haos.header.done')
                : s.t('haos.header.edit'),
            icon: state.editing ? 'mdi:check' : 'mdi:pencil',
            dense: true,
            selected: state.editing,
            onPressed: _finishing ? null : () => unawaited(_toggleEditing()),
          ),
      ],
    );
  }

  Widget _buildBanner({
    required String icon,
    required String text,
    required Color border,
    required Color background,
    required Color foreground,
    Widget? action,
  }) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: background,
        borderRadius: context.musicFlowRadii.surface,
        border: Border.all(color: border),
      ),
      child: Row(
        children: <Widget>[
          HaosIcon(icon, size: 16, color: foreground),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: context.musicFlowTypography.body.copyWith(
                color: foreground,
                fontSize: 13,
              ),
            ),
          ),
          if (action != null) ...<Widget>[const SizedBox(width: 10), action],
        ],
      ),
    );
  }

  Widget _buildDisabled(HaosStrings s) {
    final colors = context.musicFlowColors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 64, horizontal: 16),
      child: Column(
        children: <Widget>[
          HaosIcon('mdi:shield-off-outline', size: 34, color: colors.muted),
          const SizedBox(height: 12),
          Text(
            s.t('haos.disabled'),
            textAlign: TextAlign.center,
            style: context.musicFlowTypography.title.copyWith(color: colors.ink),
          ),
          const SizedBox(height: 6),
          Text(
            s.t('haos.disabledHint'),
            textAlign: TextAlign.center,
            style: context.musicFlowTypography.metadata.copyWith(
              color: colors.muted,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 14),
          HaosChipButton(
            label: s.t('haos.retry'),
            icon: 'mdi:refresh',
            onPressed: () => unawaited(_reloadPage()),
          ),
        ],
      ),
    );
  }

  Widget _buildLoading(HaosStrings s) {
    final colors = context.musicFlowColors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 64),
      child: Column(
        children: <Widget>[
          const SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2.4),
          ),
          const SizedBox(height: 10),
          Text(
            s.t('haos.loading'),
            style: context.musicFlowTypography.metadata.copyWith(
              color: colors.muted,
              fontSize: 13,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoadError(HaosStrings s, String message) {
    final colors = context.musicFlowColors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 64, horizontal: 16),
      child: Column(
        children: <Widget>[
          HaosIcon('mdi:alert-outline', size: 28, color: colors.error),
          const SizedBox(height: 10),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: context.musicFlowTypography.body.copyWith(
                color: colors.error,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(height: 12),
          HaosChipButton(
            label: s.t('haos.retry'),
            icon: 'mdi:refresh',
            onPressed: () => unawaited(_reloadPage()),
          ),
        ],
      ),
    );
  }

  // ---------- 工具栏 ----------

  Widget _buildTab(
    HaosStrings s,
    HaosView view,
    bool active,
    VoidCallback onTap,
  ) {
    final colors = context.musicFlowColors;
    final title = view.title.isEmpty
        ? s.t('haos.toolbar.untitledView')
        : view.title;
    return MusicFlowPressable(
      onPressed: onTap,
      borderRadius: BorderRadius.circular(999),
      minimumSize: const Size(0, 34),
      semanticLabel: title,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        constraints: const BoxConstraints(maxWidth: 200),
        decoration: BoxDecoration(
          color: active
              ? colors.accent.withValues(alpha: 0.14)
              : colors.raised,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active
                ? colors.accent.withValues(alpha: 0.55)
                : colors.divider,
          ),
        ),
        child: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.musicFlowTypography.label.copyWith(
            color: active ? colors.ink : colors.muted,
            fontSize: 13,
            fontWeight: active ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildSaveChip(HaosStrings s, HaosState state, HaosController ctl) {
    final colors = context.musicFlowColors;
    final saving = state.saveState == SaveState.saving;
    final error = state.saveState == SaveState.error;
    final label = saving
        ? s.t('haos.save.saving')
        : error
        ? s.t('haos.save.error')
        : s.t('haos.save.saved');
    final color = error
        ? colors.error
        : state.saveState == SaveState.saved
        ? _haosGreen
        : colors.muted;
    final canTap = error && !state.conflict && !saving;
    return MusicFlowPressable(
      onPressed: canTap ? () => unawaited(ctl.retrySave()) : null,
      borderRadius: context.musicFlowRadii.control,
      minimumSize: const Size(0, 30),
      semanticLabel: label,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: error && !state.conflict
              ? colors.error.withValues(alpha: 0.10)
              : Colors.transparent,
          borderRadius: context.musicFlowRadii.control,
          border: Border.all(
            color: error && !state.conflict
                ? colors.error.withValues(alpha: 0.4)
                : Colors.transparent,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (saving)
              SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 1.8,
                  color: color,
                ),
              )
            else
              HaosIcon(
                error ? 'mdi:alert-outline' : 'mdi:check',
                size: 13,
                color: color,
              ),
            const SizedBox(width: 5),
            Text(
              label,
              style: context.musicFlowTypography.metadata.copyWith(
                color: color,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToolbar(
    HaosStrings s,
    HaosState state,
    HaosController ctl,
    HaosView? activeView,
  ) {
    final colors = context.musicFlowColors;
    final views = state.dashboard.views;
    final tabs = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (final v in views) ...<Widget>[
          _buildTab(
            s,
            v,
            v.id == activeView?.id,
            () => ctl.setActiveView(v.id),
          ),
          const SizedBox(width: 6),
        ],
        if (state.editing)
          HaosChipButton(
            label: s.t('haos.views.add'),
            icon: 'mdi:plus',
            dense: true,
            onPressed: _addView,
          ),
      ],
    );

    final actions = Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: <Widget>[
        if (state.saveState != SaveState.idle)
          _buildSaveChip(s, state, ctl),
        if (state.editing && activeView != null) ...<Widget>[
          HaosChipButton(
            label: s.t('haos.wall.addSection'),
            icon: 'mdi:plus',
            dense: true,
            onPressed: _addSection,
          ),
          HaosChipButton(
            label: s.t('haos.toolbar.viewSettings'),
            icon: 'mdi:cog-outline',
            dense: true,
            onPressed: () => unawaited(
              showHaosViewSettingsDialog(context, strings: s),
            ),
          ),
        ],
        if (state.editing)
          MusicFlowButton(
            label: s.t('haos.toolbar.addCard'),
            leadingIcon: AppIcons.add,
            height: 34,
            onPressed: () => unawaited(_openAddCardDialog()),
          ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 760;
        final tabStrip = SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: tabs,
        );
        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(child: tabStrip),
              const SizedBox(width: 12),
              actions,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            tabStrip,
            const SizedBox(height: 8),
            actions,
          ],
        );
      },
    ).withDivider(context, colors.divider);
  }

  Widget _buildEmptyState(HaosStrings s, HaosState state) {
    final colors = context.musicFlowColors;
    final canSample = state.status.connected;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 60),
      decoration: BoxDecoration(
        color: colors.raised,
        borderRadius: context.musicFlowRadii.scene,
        border: Border.all(color: colors.divider),
      ),
      child: Column(
        children: <Widget>[
          const HaosWallEmptyIcon(size: 42),
          const SizedBox(height: 12),
          Text(
            s.t('haos.wall.emptyHint'),
            textAlign: TextAlign.center,
            style: context.musicFlowTypography.body.copyWith(
              color: colors.muted,
              fontSize: 13,
            ),
          ),
          if (canSample) ...<Widget>[
            const SizedBox(height: 14),
            MusicFlowButton(
              label: s.t('haos.wall.loadSample'),
              onPressed: () => unawaited(_loadSampleLayout()),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _strings;
    if (s == null) {
      return const MusicFlowScaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    final state = ref.watch(haosControllerProvider);
    final ctl = ref.read(haosControllerProvider.notifier);
    final colors = context.musicFlowColors;
    final hPad = context.musicFlowPageHorizontalPadding;
    final activeView = state.activeView;
    final totalCards =
        activeView?.sections.fold<int>(
          0,
          (n, sec) => n + sec.cards.length,
        ) ??
        0;

    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) unawaited(ctl.flushSave());
      },
      child: MusicFlowScaffold(
        topBar: MusicFlowTopBar.back(
          context: context,
          title: s.t('haos.title'),
        ),
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1440),
            child: ListView(
              padding: EdgeInsets.fromLTRB(hPad, 8, hPad, 120),
              children: <Widget>[
                _buildHeader(s, state, ctl),
                if (state.loaded && !state.status.configured)
                  _buildBanner(
                    icon: 'mdi:information-outline',
                    text: s.t('haos.connection.notConfiguredHint'),
                    border: colors.accent.withValues(alpha: 0.35),
                    background: colors.accent.withValues(alpha: 0.10),
                    foreground: colors.ink,
                    action: MusicFlowButton(
                      label: s.t('haos.connection.setupNow'),
                      height: 34,
                      onPressed: () => unawaited(_openConnDialog()),
                    ),
                  ),
                if (state.conflict)
                  _buildBanner(
                    icon: 'mdi:alert-outline',
                    text: s.t('haos.conflict.message'),
                    border: colors.error.withValues(alpha: 0.45),
                    background: colors.error.withValues(alpha: 0.10),
                    foreground: colors.error,
                    action: HaosChipButton(
                      label: s.t('haos.conflict.reload'),
                      dense: true,
                      onPressed: () => unawaited(_onReloadDashboard()),
                    ),
                  ),
                const SizedBox(height: 14),
                if (state.disabled)
                  _buildDisabled(s)
                else if (state.loading && !state.loaded)
                  _buildLoading(s)
                else if (state.loadError.isNotEmpty && !state.loaded)
                  _buildLoadError(s, state.loadError)
                else ...<Widget>[
                  _buildToolbar(s, state, ctl, activeView),
                  const SizedBox(height: 14),
                  if (totalCards == 0 && !state.editing)
                    _buildEmptyState(s, state)
                  else if (activeView != null)
                    IconWall(
                      key: ValueKey<String>('haos-wall-${activeView.id}'),
                      view: activeView,
                      strings: s,
                      editing: state.editing,
                      onEditCard: (card) => unawaited(_openEditCard(card)),
                      onDeleteCard: (card) =>
                          unawaited(_confirmDeleteCard(card)),
                      onDuplicateCard: _duplicateCard,
                      onMoveToView: (card) => unawaited(
                        showHaosMoveToViewDialog(
                          context,
                          strings: s,
                          card: card,
                        ),
                      ),
                      onAddCard: (sectionId) =>
                          unawaited(_openAddCardDialog(sectionId: sectionId)),
                      onSectionCommand: (cmd, section) =>
                          unawaited(_onSectionCommand(cmd, section)),
                      onReorder: _onIconWallReorder,
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

extension on Widget {
  Widget withDivider(BuildContext context, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        this,
        SizedBox(height: context.musicFlowSpacing.sm),
        Divider(height: 1, color: color),
      ],
    );
  }
}
