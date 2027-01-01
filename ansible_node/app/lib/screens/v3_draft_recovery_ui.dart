import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/v3_draft_recovery.dart';
import '../services/v3_draft_sync_controller.dart';
import '../services/v3_thin_client_service.dart';

/// Non-modal recovery prompt. Composing and local saving remain available.
class V3DraftRecoveryPanel extends StatefulWidget {
  const V3DraftRecoveryPanel({
    super.key,
    required this.service,
    this.controller,
    this.settings = false,
  });

  final V3ThinClientService service;
  final V3DraftSyncController? controller;
  final bool settings;

  @override
  State<V3DraftRecoveryPanel> createState() => _V3DraftRecoveryPanelState();
}

class _V3DraftRecoveryPanelState extends State<V3DraftRecoveryPanel> {
  String? _code;
  String? _codeOwner;
  String? _error;
  bool _busy = false;
  bool _savedConfirmed = false;
  final _unlock = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.service.addListener(_changed);
  }

  @override
  void didUpdateWidget(covariant V3DraftRecoveryPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      oldWidget.service.removeListener(_changed);
      widget.service.addListener(_changed);
    }
  }

  void _changed() {
    if (!mounted) return;
    if (_code != null && widget.service.account?.did != _codeOwner) {
      _code = null;
      _codeOwner = null;
      _savedConfirmed = false;
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.service.removeListener(_changed);
    _unlock.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final code = _code;
    if (code == null || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.saveDraftRecoveryCode(code);
      if (!mounted) return;
      setState(() {
        _code = null;
        _savedConfirmed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(
        () => _error = context.uiCopy(
          zh: '無法設定 Recovery Code，請重試。草稿仍會保存在這台裝置。',
          en: 'Could not set up the Recovery Code. Try again. Your draft is still saved on this device.',
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    if (_busy || _unlock.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.unlockDraftsWithRecoveryCode(_unlock.text);
      _unlock.clear();
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = context.uiCopy(
            zh: '無法解鎖草稿，請確認 Recovery Code。',
            en: 'Could not unlock drafts. Check your Recovery Code.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    final controller = widget.controller;
    if (!service.isServerDraftsFlagEnabled || !service.isAuthenticated) {
      return const SizedBox.shrink();
    }
    if (controller != null &&
        (controller.isGuest ||
            controller.ownerDid != service.account?.did ||
            controller.isPrivateDraft)) {
      return const SizedBox.shrink();
    }
    final style = Theme.of(context).textTheme.bodySmall;

    if (service.serverDraftsError != null && !service.isServerDraftsActive) {
      return Padding(
        key: const Key('v3_draft_sync_error'),
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.uiCopy(
                zh: '草稿同步暫時無法使用。草稿仍加密保存在這台裝置。',
                en: 'Draft sync is unavailable. Drafts remain encrypted on this device.',
              ),
              style: style,
            ),
            TextButton(
              key: const Key('v3_draft_sync_error_retry'),
              onPressed: () => unawaited(service.retryServerDraftSync()),
              child: Text(context.uiCopy(zh: '重試', en: 'Retry')),
            ),
          ],
        ),
      );
    }
    if (!service.isServerDraftsActive) return const SizedBox.shrink();

    final status = service.draftRecoveryStatus;
    if (status == V3DraftRecoveryStatus.locked ||
        controller?.state == V3DraftSyncState.locked) {
      return Padding(
        key: const Key('v3_draft_unlock_panel'),
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.uiCopy(
                zh: '其他裝置上的加密草稿需要 Recovery Code 才能解鎖。',
                en: 'Enter your Recovery Code to unlock encrypted drafts from another device.',
              ),
              style: style,
            ),
            TextField(
              key: const Key('v3_draft_unlock_input'),
              controller: _unlock,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: context.uiCopy(
                  zh: 'Recovery Code',
                  en: 'Recovery Code',
                ),
              ),
            ),
            if (_error != null) Text(_error!, style: style),
            TextButton(
              key: const Key('v3_draft_unlock_submit'),
              onPressed: _busy ? null : _restore,
              child: Text(context.uiCopy(zh: '解鎖', en: 'Unlock')),
            ),
          ],
        ),
      );
    }
    if (status != V3DraftRecoveryStatus.missing && _code == null) {
      return const SizedBox.shrink();
    }

    if (_code != null) {
      return Padding(
        key: const Key('v3_draft_recovery_code_panel'),
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.uiCopy(
                zh: '請將這組 Recovery Code 存放在安全的地方。關閉此提示後不會再顯示。',
                en: 'Store this Recovery Code somewhere safe. It will not be shown again.',
              ),
              style: style,
            ),
            SelectableText(_code!, key: const Key('v3_draft_recovery_code')),
            CheckboxListTile(
              key: const Key('v3_draft_recovery_confirm'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _savedConfirmed,
              onChanged: _busy
                  ? null
                  : (v) => setState(() => _savedConfirmed = v ?? false),
              title: Text(
                context.uiCopy(
                  zh: '我已保存 Recovery Code',
                  en: 'I saved the Recovery Code',
                ),
              ),
            ),
            if (_error != null) Text(_error!, style: style),
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _busy || !_savedConfirmed ? null : _save,
                  key: const Key('v3_draft_recovery_save'),
                  child: Text(context.uiCopy(zh: '完成設定', en: 'Finish setup')),
                ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () {
                          setState(() {
                            _code = null;
                            _error = null;
                            _savedConfirmed = false;
                          });
                          unawaited(service.skipDraftRecovery());
                        },
                  child: Text(context.uiCopy(zh: '稍後設定', en: 'Later')),
                ),
              ],
            ),
          ],
        ),
      );
    }

    return Padding(
      key: const Key('v3_draft_recovery_prompt'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            service.draftRecoverySkipped
                ? context.uiCopy(
                    zh: '尚未設定 Recovery Code。此裝置遺失後伺服器草稿無法還原。',
                    en: 'Recovery Code not set. If this device is lost, drafts on the server cannot be restored.',
                  )
                : context.uiCopy(
                    zh: '建立 Recovery Code，以便在其他裝置或遺失此裝置後還原加密草稿。',
                    en: 'Create a Recovery Code to restore encrypted drafts on another device or if this device is lost.',
                  ),
            key: const Key('v3_draft_recovery_message'),
            style: style,
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                key: const Key('v3_draft_recovery_create'),
                onPressed: () => setState(() {
                  _code = service.generateDraftRecoveryCode();
                  _codeOwner = service.account?.did;
                  _error = null;
                  _savedConfirmed = false;
                }),
                child: Text(
                  context.uiCopy(
                    zh: '建立 Recovery Code',
                    en: 'Create Recovery Code',
                  ),
                ),
              ),
              if (!service.draftRecoverySkipped && !widget.settings)
                TextButton(
                  key: const Key('v3_draft_recovery_skip'),
                  onPressed: () => unawaited(service.skipDraftRecovery()),
                  child: Text(context.uiCopy(zh: '稍後設定', en: 'Later')),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Settings switch. Turning sync off requires confirmation and keeps local copies.
class V3DraftSyncSettingsSection extends StatefulWidget {
  const V3DraftSyncSettingsSection({super.key, required this.service});
  final V3ThinClientService service;

  @override
  State<V3DraftSyncSettingsSection> createState() =>
      _V3DraftSyncSettingsSectionState();
}

class _V3DraftSyncSettingsSectionState
    extends State<V3DraftSyncSettingsSection> {
  bool _busy = false;

  Future<bool> _confirm({bool undecryptable = false}) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.uiCopy(zh: '關閉草稿同步？', en: 'Turn off draft sync?')),
        content: Text(
          undecryptable
              ? context.uiCopy(
                  zh: '部分伺服器草稿無法在這台裝置解密。繼續關閉會永久刪除這些草稿。',
                  en: 'Some server drafts cannot be decrypted on this device. Continuing will permanently delete them.',
                )
              : context.uiCopy(
                  zh: '伺服器上的加密草稿與復原金鑰資料會被刪除。這台裝置上的加密副本會保留。',
                  en: 'Encrypted drafts and recovery key data on the server will be deleted. Encrypted copies on this device will be kept.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.uiCopy(zh: '取消', en: 'Cancel')),
          ),
          TextButton(
            key: const Key('v3_draft_sync_disable_confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              context.uiCopy(
                zh: '關閉並刪除伺服器副本',
                en: 'Turn off and delete server copies',
              ),
            ),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _change(bool value) async {
    if (_busy) return;
    final owner = widget.service.account?.did;
    setState(() => _busy = true);
    try {
      if (value) {
        await widget.service.setServerDraftsOptIn(true);
        return;
      }
      if (!await _confirm() || !mounted) return;
      if (widget.service.account?.did != owner) return;
      try {
        await widget.service.setServerDraftsOptIn(false, deleteEnvelopes: true);
      } on V3UndecryptableDraftsException {
        if (!mounted) return;
        if (await _confirm(undecryptable: true) && mounted) {
          if (widget.service.account?.did != owner) return;
          await widget.service.setServerDraftsOptIn(
            false,
            deleteEnvelopes: true,
            allowUndecryptableDeletion: true,
          );
        }
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.draftStatusSaveFailed)),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.service,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SwitchListTile(
          key: const Key('v3_server_drafts_opt_in'),
          title: Text(context.l10n.draftSyncSettingTitle),
          subtitle: Text(context.l10n.draftSyncSettingSubtitle),
          value: widget.service.serverDraftsOptedIn,
          onChanged: _busy || !widget.service.isAuthenticated ? null : _change,
        ),
        V3DraftRecoveryPanel(service: widget.service, settings: true),
      ],
    ),
  );
}

String v3DraftPrivacyCopy(
  BuildContext context, {
  required V3DraftSyncController controller,
  required V3ThinClientService service,
}) {
  if (controller.isGuest) {
    return context.uiCopy(
      zh: '尚未公開。登入後才能保留草稿。',
      en: 'Sign in to save this unpublished draft.',
    );
  }
  if (controller.isServerSyncActive) {
    return context.uiCopy(
      zh: '尚未公開。草稿預設以端對端加密儲存並同步，可在設定中關閉同步。',
      en: 'Not published. Drafts are stored and synced with end-to-end encryption by default. You can turn sync off in Settings.',
    );
  }
  if (service.isServerDraftsFlagEnabled) {
    return context.uiCopy(
      zh: '尚未公開。目前未同步，草稿會加密保存在這台裝置。',
      en: 'Not published. This draft is currently saved only on this device, encrypted.',
    );
  }
  return context.uiCopy(
    zh: '尚未公開。草稿會加密保存在這台裝置。',
    en: 'Unpublished drafts are encrypted on this device.',
  );
}
