import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:musicflow_client/core/design/music_flow_design.dart';

import '../api/haos_api.dart';
import '../logic/haos_strings.dart';
import '../state/haos_controller.dart';
import 'haos_icon.dart';
import 'haos_inputs.dart';
import 'haos_ui.dart';

/// HA 连接设置弹窗：镜像 Web 端 HaosConnectionDialog.vue。
///
/// 保存：PUT /haos/config → 应用状态、清空运行时实体、重载仪表板并重连 WS；
/// 断开（已配置时）：确认后 DELETE /haos/config → 应用状态并清空运行时实体。
Future<bool> showHaosConnectionDialog(
  BuildContext context, {
  required HaosStrings strings,
  String initialUrl = '',
  bool initialAllowSelfSigned = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    useRootNavigator: true,
    builder: (dialogContext) => _ConnectionDialog(
      strings: strings,
      initialUrl: initialUrl,
      initialAllowSelfSigned: initialAllowSelfSigned,
    ),
  );
  return result == true;
}

class _ConnectionDialog extends ConsumerStatefulWidget {
  const _ConnectionDialog({
    required this.strings,
    this.initialUrl = '',
    this.initialAllowSelfSigned = false,
  });

  final HaosStrings strings;
  final String initialUrl;
  final bool initialAllowSelfSigned;

  @override
  ConsumerState<_ConnectionDialog> createState() => _ConnectionDialogState();
}

class _ConnectionDialogState extends ConsumerState<_ConnectionDialog> {
  final TextEditingController _urlCtrl = TextEditingController();
  final TextEditingController _tokenCtrl = TextEditingController();
  bool _allowSelfSigned = false;
  bool _saving = false;
  bool _obscureToken = true;

  HaosStrings get s => widget.strings;

  @override
  void initState() {
    super.initState();
    _urlCtrl.text = widget.initialUrl;
    _allowSelfSigned = widget.initialAllowSelfSigned;
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  bool _validUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    if (!(scheme == 'http' ||
        scheme == 'https' ||
        scheme == 'ws' ||
        scheme == 'wss')) {
      return false;
    }
    return uri.host.isNotEmpty;
  }

  Future<void> _save() async {
    if (_saving) return;
    if (!_validUrl(_urlCtrl.text)) {
      haosToast(context, s.t('haos.connection.urlInvalid'));
      return;
    }
    final token = _tokenCtrl.text.trim();
    final configured = ref.read(haosControllerProvider).status.configured;
    if (!configured && token.isEmpty) {
      haosToast(context, s.t('haos.connection.tokenRequired'));
      return;
    }
    setState(() => _saving = true);
    try {
      final status = await ref
          .read(haosApiProvider)
          .saveUserConfig(
            haUrl: _urlCtrl.text.trim(),
            haToken: token.isEmpty ? null : token,
            allowSelfSigned: _allowSelfSigned,
          );
      if (!mounted) return;
      final ctl = ref.read(haosControllerProvider.notifier);
      ctl.applyStatus(status);
      ctl.clearRuntimeState();
      await ctl.reloadDashboard();
      await ctl.connectSocket();
      if (!mounted) return;
      haosToast(context, s.t('haos.connection.saved'));
      Navigator.of(context).pop(true);
    } on HaosApiException catch (e) {
      if (!mounted) return;
      haosToast(
        context,
        e.message.isNotEmpty ? e.message : s.t('haos.connection.saveFailed'),
        error: true,
      );
    } catch (e) {
      if (!mounted) return;
      haosToast(context, s.t('haos.connection.saveFailed'), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _disconnect() async {
    if (_saving) return;
    final ok = await haosConfirm(
      context,
      title: s.t('haos.connection.settings'),
      message: s.t('haos.connection.disconnectConfirm'),
      confirmLabel: s.t('haos.connection.disconnect'),
      cancelLabel: s.t('haos.editor.cancel'),
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _saving = true);
    try {
      final status = await ref.read(haosApiProvider).deleteUserConfig();
      if (!mounted) return;
      final ctl = ref.read(haosControllerProvider.notifier);
      ctl.applyStatus(status);
      ctl.clearRuntimeState();
      haosToast(context, s.t('haos.connection.disconnected'));
      Navigator.of(context).pop(true);
    } on HaosApiException catch (e) {
      if (!mounted) return;
      haosToast(
        context,
        e.message.isNotEmpty ? e.message : s.t('haos.connection.saveFailed'),
        error: true,
      );
    } catch (_) {
      if (!mounted) return;
      haosToast(context, s.t('haos.connection.saveFailed'), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(haosControllerProvider);
    final colors = context.musicFlowColors;
    final configured = state.status.configured;
    return HaosDialogFrame(
      title: s.t('haos.connection.settings'),
      maxWidth: 520,
      closeLabel: s.t('haos.editor.cancel'),
      footer: Row(
        children: <Widget>[
          if (configured)
            MusicFlowButton.destructive(
              label: s.t('haos.connection.disconnect'),
              onPressed: _saving ? null : _disconnect,
            ),
          const Spacer(),
          MusicFlowButton.ghost(
            label: s.t('haos.editor.cancel'),
            onPressed: _saving ? null : () => Navigator.of(context).pop(),
          ),
          const SizedBox(width: 8),
          MusicFlowButton(
            label: s.t('haos.connection.save'),
            onPressed: _saving ? null : _save,
          ),
        ],
      ),
      child: Padding(
        padding: EdgeInsets.all(context.musicFlowSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              s.t('haos.connection.hint'),
              style: context.musicFlowTypography.metadata.copyWith(
                color: colors.muted,
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 12),
            HaosFieldLabel(s.t('haos.connection.url')),
            const SizedBox(height: 6),
            HaosTextInput(
              controller: _urlCtrl,
              hintText: s.t('haos.connection.urlPlaceholder'),
              maxLength: 300,
              keyboardType: TextInputType.url,
              onSubmitted: (_) => _save(),
            ),
            const SizedBox(height: 12),
            HaosFieldLabel(s.t('haos.connection.token')),
            const SizedBox(height: 6),
            HaosTextInput(
              controller: _tokenCtrl,
              hintText: configured
                  ? s.t('haos.connection.tokenPlaceholderKeep')
                  : s.t('haos.connection.tokenPlaceholderNew'),
              maxLength: 4096,
              obscureText: _obscureToken,
              onSubmitted: (_) => _save(),
              suffix: MusicFlowPressable(
                onPressed: () => setState(() => _obscureToken = !_obscureToken),
                borderRadius: context.musicFlowRadii.control,
                minimumSize: const Size(32, 32),
                semanticLabel: s.t('haos.connection.token'),
                child: SizedBox(
                  width: 32,
                  height: 32,
                  child: Center(
                    child: HaosIcon(
                      _obscureToken ? 'mdi:eye' : 'mdi:eye-off',
                      size: 18,
                      color: colors.muted,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: HaosSwitchRow(
                label: s.t('haos.connection.selfSigned'),
                value: _allowSelfSigned,
                onChanged: (v) => setState(() => _allowSelfSigned = v),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
