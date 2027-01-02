// HAOS 页面（Flutter 版，镜像 Web 端 frontend/src/views/Haos/index.vue）：
// 页头状态 + 未配置/冲突横幅 + 视图页签与编辑工具栏 + 图标墙 + 全部编辑弹窗编排。
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';
import 'package:musicflow_client/core/utils/logger.dart';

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
    // 注意：HAOS WS 连接为登录后后台常驻（keep-alive 控制器），离开页面
    // 不断开，卡片状态在后台持续更新；连接生命周期由活跃库变化驱动。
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
        var after = ref.read(haosControllerProvider);
        // 兜底：load 在飞行中因 controller 被 autoDispose 销毁而静默夭折时，
        // 状态会被重建为全新空态（loaded=false、无错误、不在加载）。检测到该
        // 形态即补拉一次，避免页面停留在空仪表板且无任何提示。
        if (!after.loaded && after.loadError.isEmpty && !after.loading) {
          Logger.infoWithTag('haos.page', 'load silently aborted, refetching');
          await _ctl.load();
          if (!mounted) return;
          after = ref.read(haosControllerProvider);
        }
        if (after.loadError.isNotEmpty) {
          haosToast(context, after.loadError, error: true);
          // 自愈重试：启动早期服务端地址未就绪/瞬时网络问题时，延迟重拉一次
          // （覆盖「No host specified」等在途失败）；仍失败则保留错误态。
          await Future<void>.delayed(const Duration(milliseconds: 2500));
          if (!mounted) return;
          await _ctl.load();
          if (!mounted) return;
          after = ref.read(haosControllerProvider);
        }
      } else {
        await _ctl.refreshStatus();
        if (!mounted) return;
        final after = ref.read(haosControllerProvider);
        // 已有内容（含本地缓存首屏）：后台再刷新一次仪表板配置，不阻塞展示。
        if (!after.disabled) unawaited(_ctl.load());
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
    // 占位实体（缓存首屏、状态未刷新）不参与示例布局生成。
    final hasUsable = state.entityList.any(
      (e) =>
          e.state.isNotEmpty &&
          !e.hidden &&
          !e.disabled &&
          e.state != 'unavailable',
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
    // 冲突自愈：保存命中 409 时由 controller 自动重拉服务端最新并重放样例。
    await _ctl.applySampleLayout((draft) {
      final view = _findView(
        draft,
        ref.read(haosControllerProvider).activeViewId,
      );
      if (view != null) {
        view.columns = null;
        view.sections = sample.sections;
      }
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

  Color _statusDotColor(MusicFlowColors colors, HaosStatus st) {
    if (!st.configured) return colors.muted;
    if (st.connected) return _haosGreen;
    if (st.state == 'connecting') return _haosAmber;
    return colors.error;
  }

  /// 视图行右侧的「更多」按钮：连接状态信息（含断线重试）、HA 连接设置、
  /// 编辑开关统一收进此菜单（原页头三件套收编，页头不再常驻占用一行）。
  Widget _buildMoreMenu(HaosStrings s, HaosState state, HaosController ctl) {
    final colors = context.musicFlowColors;
    // 原 PopupMenuButton 的 child 是不透明 Container，会遮住内部 InkWell 的 hover
    // 叠色；改为 MusicFlowPressable 自绘前景 hover（与其余按钮统一）。
    return Builder(
      builder: (btnContext) => Tooltip(
        message: s.t('haos.header.more'),
        child: MusicFlowPressable(
          onPressed: () => unawaited(
            _openMoreMenu(btnContext, s, state, ctl),
          ),
          borderRadius: BorderRadius.circular(999),
          minimumSize: const Size(34, 34),
          semanticLabel: s.t('haos.header.more'),
          child: Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.raised,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: colors.divider),
            ),
            child: HaosIcon(
              'mdi:dots-horizontal',
              size: 18,
              color: colors.muted,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openMoreMenu(
    BuildContext buttonContext,
    HaosStrings s,
    HaosState state,
    HaosController ctl,
  ) async {
    final colors = context.musicFlowColors;
    final box = buttonContext.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(buttonContext).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final pos = box.localToGlobal(Offset.zero, ancestor: overlay);
    final right = overlay.size.width - pos.dx - box.size.width;
    final st = state.status;
    final editing = state.editing;
    final selected = await showMenu<String>(
      context: buttonContext,
      position: RelativeRect.fromLTRB(
        pos.dx,
        pos.dy + box.size.height + 4,
        right < 0 ? 0 : right,
        0,
      ),
      elevation: 8,
      color: colors.raised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: colors.divider),
      ),
      items: <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          enabled: false,
          child: Row(
            children: <Widget>[
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: state.statusKnown
                      ? _statusDotColor(colors, st)
                      : colors.muted,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  // 缓存首屏时连接状态尚未刷新：显示加载文案，不误报「未配置」。
                  state.statusKnown ? _statusText(s, st) : s.t('haos.loading'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.musicFlowTypography.metadata.copyWith(
                    color: st.connected ? colors.ink : colors.muted,
                    fontSize: 13,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (st.configured && !st.connected)
          PopupMenuItem<String>(
            value: 'reconnect',
            child: _menuRow(
              s,
              'mdi:lan-disconnect',
              s.t('haos.connection.retry'),
            ),
          ),
        PopupMenuItem<String>(
          value: 'settings',
          child: _menuRow(
            s,
            'mdi:cog-outline',
            s.t('haos.connection.settings'),
          ),
        ),
        // 编辑态的「完成」已提到工具栏与添加卡片同排显式展示，菜单里不再重复。
        if (!editing)
          PopupMenuItem<String>(
            value: 'edit',
            // 后台刷新（load）进行中禁用编辑：避免基于过期版本编辑后保存冲突。
            enabled: !_finishing && !state.loading,
            child: _menuRow(
              s,
              'mdi:pencil',
              s.t('haos.header.edit'),
            ),
          ),
      ],
    );
    if (selected == null || !mounted) return;
    switch (selected) {
      case 'reconnect':
        unawaited(ctl.reconnect());
      case 'settings':
        unawaited(_openConnDialog());
      case 'edit':
        unawaited(_toggleEditing());
    }
  }

  Widget _menuRow(HaosStrings s, String icon, String label) {
    final colors = context.musicFlowColors;
    return Row(
      children: <Widget>[
        HaosIcon(icon, size: 16, color: colors.ink),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            label,
            style: context.musicFlowTypography.body.copyWith(
              color: colors.ink,
              fontSize: 13,
            ),
          ),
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
            style: context.musicFlowTypography.title.copyWith(
              color: colors.ink,
            ),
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
          color: active ? colors.accent.withValues(alpha: 0.14) : colors.raised,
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

    // 轻操作组（保存状态 + 更多菜单）：体积小，窄屏也随视图页签同行放置，
    // 避免「更多」按钮总是掉到第二行（用户反馈的换行问题）。
    final lightActions = Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (state.saveState != SaveState.idle) ...<Widget>[
          _buildSaveChip(s, state, ctl),
          const SizedBox(width: 8),
        ],
        _buildMoreMenu(s, state, ctl),
      ],
    );

    // 编辑操作与页签同排一行（用户反馈：我的家/新建视图/添加分区/视图设置/
    // 添加卡片 应做成一行；且「完成」应直接放在添加卡片旁，不再藏进更多菜单）。
    final editChips = <Widget>[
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
          onPressed: () =>
              unawaited(showHaosViewSettingsDialog(context, strings: s)),
        ),
      ],
      if (state.editing) ...<Widget>[
        MusicFlowButton(
          label: s.t('haos.toolbar.addCard'),
          leadingIcon: AppIcons.add,
          height: 34,
          onPressed: () => unawaited(_openAddCardDialog()),
        ),
        MusicFlowButton(
          label: s.t('haos.header.done'),
          leadingIcon: AppIcons.check,
          height: 34,
          onPressed: _finishing ? null : () => unawaited(_toggleEditing()),
        ),
      ],
    ];

    // 整条工具栏单行排布：占不下时横向滚动，绝不再折成两行。
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                tabs,
                for (final chip in editChips) ...<Widget>[
                  const SizedBox(width: 8),
                  chip,
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: 12),
        lightActions,
      ],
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
    // 注意：ref.watch 必须先于任何 early-return。此前 watch 位于 i18n 加载态
    // 之后，首帧（_strings 未就绪）没有任何 listener，postFrame 里的
    // ref.read 创建 autoDispose controller 后立即被销毁，load 结果全部
    // 静默丢弃——表现为「从主页首次进 HAOS 100% 空白，再点两次才恢复」。
    final state = ref.watch(haosControllerProvider);
    final ctl = ref.read(haosControllerProvider.notifier);
    final s = _strings;
    if (s == null) {
      return const MusicFlowScaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    final colors = context.musicFlowColors;
    final hPad = context.musicFlowPageHorizontalPadding;
    final activeView = state.activeView;
    final totalCards =
        activeView?.sections.fold<int>(0, (n, sec) => n + sec.cards.length) ??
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
                if (state.loaded &&
                    state.statusKnown &&
                    !state.status.configured)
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
                // 已用本地缓存渲染首屏但本次后台刷新失败：保留缓存内容可看，
                // 顶部提示并提供重试（不退回整页错误态）。
                if (state.loaded && state.loadError.isNotEmpty)
                  _buildBanner(
                    icon: 'mdi:alert-outline',
                    text: s.t('haos.refreshFailed'),
                    border: colors.error.withValues(alpha: 0.45),
                    background: colors.error.withValues(alpha: 0.10),
                    foreground: colors.error,
                    action: HaosChipButton(
                      label: s.t('haos.retry'),
                      dense: true,
                      onPressed: () => unawaited(_reloadPage()),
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
