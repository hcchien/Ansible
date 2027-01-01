import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/drafts_copy.dart';
import 'v3_discard_draft.dart';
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
  String? _owner;
  String? _error;
  String? _notice;
  bool _busy = false;
  bool _savedConfirmed = false;
  bool _replacing = false;
  bool _copied = false;
  bool _unlockHidden = false;
  bool _showLostCode = false;
  bool _localOnly = false;
  final _unlock = TextEditingController();

  @override
  void initState() {
    super.initState();
    _owner = widget.service.account?.did;
    widget.service.addListener(_changed);
    widget.controller?.addListener(_changed);
  }

  @override
  void didUpdateWidget(covariant V3DraftRecoveryPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      oldWidget.service.removeListener(_changed);
      widget.service.addListener(_changed);
      _clearSensitive();
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_changed);
      widget.controller?.addListener(_changed);
      _clearSensitive();
    }
  }

  void _clearSensitive() {
    _code = null;
    _savedConfirmed = false;
    _replacing = false;
    _copied = false;
    _error = null;
    _notice = null;
    _unlockHidden = false;
    _showLostCode = false;
    _localOnly = false;
    _unlock.clear();
  }

  void _changed() {
    if (!mounted) return;
    final owner = widget.service.account?.did;
    if (owner != _owner) {
      _owner = owner;
      _clearSensitive();
    }
    if (widget.service.draftRecoveryStatus != V3DraftRecoveryStatus.locked &&
        widget.controller?.state != V3DraftSyncState.locked &&
        widget.service.draftRecoveryStatus ==
            V3DraftRecoveryStatus.configured) {
      _localOnly = false;
    }
    setState(() {});
  }

  @override
  void dispose() {
    widget.service.removeListener(_changed);
    widget.controller?.removeListener(_changed);
    _unlock.dispose();
    super.dispose();
  }

  String t(String key) => context.draftsCopy(key);
  TextStyle? get style => Theme.of(context).textTheme.bodySmall;

  void _start({bool replace = false}) {
    if (_busy) return;
    setState(() {
      _code = widget.service.generateDraftRecoveryCode();
      _replacing = replace;
      _error = null;
      _notice = null;
      _savedConfirmed = false;
      _copied = false;
    });
  }

  Future<void> _copy() async {
    final code = _code;
    if (code == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: code));
      if (!mounted || _code != code) return;
      setState(() => _copied = true);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(t('drafts.recovery.copyFailed'))));
    }
  }

  Future<void> _save() async {
    final code = _code;
    if (code == null || _busy || !_savedConfirmed) return;
    final owner = widget.service.account?.did;
    final replacing = _replacing;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.saveDraftRecoveryCode(
        code,
        replaceExisting: replacing,
      );
      if (!mounted || widget.service.account?.did != owner) return;
      setState(() {
        _code = null;
        _savedConfirmed = false;
        _replacing = false;
        _copied = false;
        _notice = replacing
            ? 'drafts.recovery.regenerated'
            : 'drafts.recovery.done';
      });
    } catch (_) {
      if (!mounted || widget.service.account?.did != owner) return;
      setState(
        () => _error = replacing
            ? 'drafts.recovery.regenerateFailed'
            : 'drafts.recovery.saveFailed',
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _skip() {
    final replacing = _replacing;
    setState(() {
      _code = null;
      _error = null;
      _savedConfirmed = false;
      _replacing = false;
      _copied = false;
    });
    if (!replacing) unawaited(widget.service.skipDraftRecovery());
  }

  Future<void> _restore() async {
    if (_busy || _unlock.text.trim().isEmpty) return;
    final owner = widget.service.account?.did;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.unlockDraftsWithRecoveryCode(_unlock.text);
      if (!mounted || widget.service.account?.did != owner) return;
      _unlock.clear();
      setState(() {
        _localOnly = false;
        _notice = 'drafts.unlock.success';
      });
    } catch (error) {
      if (mounted && widget.service.account?.did == owner) {
        setState(
          () =>
              _error = draftUnlockFailureCopy(classifyDraftUnlockError(error)),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _panel(String key, List<Widget> children) => Padding(
    key: Key(key),
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );

  Widget _button(String key, String copy, VoidCallback? onPressed) =>
      TextButton(key: Key(key), onPressed: onPressed, child: Text(t(copy)));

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

    if (service.serverDraftsError != null && !service.isServerDraftsActive) {
      return _panel('v3_draft_sync_error', [
        Text(t('drafts.sync.unavailable'), style: style),
        _button(
          'v3_draft_sync_error_retry',
          'drafts.action.retry',
          _busy
              ? null
              : () async {
                  setState(() => _busy = true);
                  try {
                    await service.retryServerDraftSync();
                  } finally {
                    if (mounted) setState(() => _busy = false);
                  }
                },
        ),
      ]);
    }
    if (!service.isServerDraftsActive) return const SizedBox.shrink();

    final status = service.draftRecoveryStatus;
    final locked =
        status == V3DraftRecoveryStatus.locked ||
        controller?.state == V3DraftSyncState.locked;
    if (locked) {
      final unlock = _buildUnlock();
      return widget.settings
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [_settingsRow(status), unlock],
            )
          : unlock;
    }

    Widget content = const SizedBox.shrink();
    if (_code != null) {
      content = _buildCode();
    } else if (status == V3DraftRecoveryStatus.missing && !widget.settings) {
      content = _panel('v3_draft_recovery_prompt', [
        Text(
          t(
            service.draftRecoverySkipped
                ? 'drafts.recovery.skippedWarning'
                : 'drafts.recovery.prompt',
          ),
          key: const Key('v3_draft_recovery_message'),
          style: style,
        ),
        if (!service.draftRecoverySkipped)
          Text(
            t('drafts.recovery.skipExplanation'),
            key: const Key('v3_draft_recovery_skip_explanation'),
            style: style,
          ),
        Wrap(
          spacing: 8,
          children: [
            _button(
              'v3_draft_recovery_create',
              'drafts.recovery.create',
              _busy ? null : () => _start(),
            ),
            if (!service.draftRecoverySkipped)
              _button('v3_draft_recovery_skip', 'drafts.recovery.skip', _skip),
          ],
        ),
      ]);
    }

    final children = <Widget>[
      if (widget.settings) _settingsRow(status),
      content,
      if (_notice != null)
        Text(
          t(_notice!),
          key: const Key('v3_draft_recovery_notice'),
          style: style,
        ),
    ];
    if (!widget.settings && children.length == 1) return content;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
  }

  Widget _settingsRow(V3DraftRecoveryStatus status) {
    final configured = status == V3DraftRecoveryStatus.configured;
    final VoidCallback? action = _busy || _code != null
        ? null
        : status == V3DraftRecoveryStatus.missing
        ? () => _start()
        : configured
        ? () => _start(replace: true)
        : status == V3DraftRecoveryStatus.unknown
        ? () => unawaited(widget.service.refreshDraftRecovery())
        : null;
    return ListTile(
      key: const Key('v3_settings_recovery_code'),
      contentPadding: EdgeInsets.zero,
      title: Text(t('drafts.recovery.rowLabel')),
      subtitle: configured
          ? Text(t('drafts.recovery.regenerate'))
          : status == V3DraftRecoveryStatus.missing
          ? Text(t('drafts.recovery.skippedWarning'))
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (configured || status == V3DraftRecoveryStatus.missing)
            Text(
              t(
                configured
                    ? 'drafts.recovery.rowSet'
                    : 'drafts.recovery.rowNotSet',
              ),
            ),
          if (action != null) const Icon(Icons.chevron_right),
        ],
      ),
      onTap: action,
    );
  }

  Widget _buildCode() => _panel('v3_draft_recovery_code_panel', [
    Text(
      t(_replacing ? 'drafts.recovery.regenerate' : 'drafts.recovery.title'),
      style: Theme.of(context).textTheme.titleSmall,
    ),
    if (_replacing)
      Text(
        t('drafts.recovery.regenerateWarning'),
        key: const Key('v3_draft_recovery_replace_warning'),
        style: style,
      ),
    SelectableText(
      _code!,
      key: const Key('v3_draft_recovery_code'),
      style: const TextStyle(fontFamily: 'monospace'),
    ),
    TextButton.icon(
      key: const Key('v3_draft_recovery_copy'),
      onPressed: _copy,
      icon: const Icon(Icons.copy, size: 16),
      label: Text(
        t(_copied ? 'drafts.recovery.copied' : 'drafts.recovery.copy'),
      ),
    ),
    Text(t('drafts.recovery.showOnce'), style: style),
    Text(t('drafts.recovery.sameDeviceWarning'), style: style),
    if (!_replacing) Text(t('drafts.recovery.skipExplanation'), style: style),
    CheckboxListTile(
      key: const Key('v3_draft_recovery_confirm'),
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      value: _savedConfirmed,
      onChanged: _busy
          ? null
          : (v) => setState(() => _savedConfirmed = v ?? false),
      title: Text(t('drafts.recovery.savedConfirm')),
    ),
    if (_error != null)
      Text(t(_error!), key: const Key('v3_draft_recovery_error'), style: style),
    Wrap(
      spacing: 8,
      children: [
        _button(
          'v3_draft_recovery_save',
          _error != null ? 'drafts.action.retry' : 'drafts.recovery.finish',
          _busy || !_savedConfirmed ? null : _save,
        ),
        _button(
          'v3_draft_recovery_cancel',
          _replacing ? 'drafts.action.cancel' : 'drafts.recovery.skip',
          _busy ? null : _skip,
        ),
      ],
    ),
  ]);

  Widget _buildUnlock() {
    if (_localOnly) {
      return _panel('v3_draft_unlock_local', [
        Text(
          t(
            widget.service.draftRecoveryAvailable
                ? 'drafts.status.locked'
                : 'drafts.unlock.noCode',
          ),
          style: style,
        ),
        if (widget.service.draftRecoveryAvailable)
          _button(
            'v3_draft_unlock_show',
            'drafts.disable.unlockFirst',
            () => setState(() {
              _localOnly = false;
              _error = null;
            }),
          ),
      ]);
    }
    final available = widget.service.draftRecoveryAvailable;
    final continueLocal = _button(
      'v3_draft_unlock_continue_local',
      'drafts.unlock.continueLocal',
      _busy
          ? null
          : () => setState(() {
              _localOnly = true;
              _unlock.clear();
              _error = null;
            }),
    );
    if (!available) {
      final known =
          widget.service.draftRecoveryStatus != V3DraftRecoveryStatus.unknown;
      return _panel('v3_draft_unlock_panel', [
        Text(
          t(
            known
                ? 'drafts.unlock.noCode'
                : 'drafts.unlock.unavailableChecking',
          ),
          key: const Key('v3_draft_unlock_no_code'),
          style: style,
        ),
        Wrap(
          spacing: 8,
          children: [
            if (!known)
              _button(
                'v3_draft_unlock_refresh',
                'drafts.action.retry',
                () => unawaited(widget.service.refreshDraftRecovery()),
              ),
            continueLocal,
          ],
        ),
      ]);
    }
    return _panel('v3_draft_unlock_panel', [
      Text(t('drafts.unlock.prompt'), style: style),
      TextField(
        key: const Key('v3_draft_unlock_input'),
        controller: _unlock,
        autocorrect: false,
        enableSuggestions: false,
        obscureText: _unlockHidden,
        decoration: InputDecoration(
          labelText: t('drafts.recovery.codeLabel'),
          helperText: t('drafts.unlock.inputHint'),
          suffixIcon: IconButton(
            tooltip: t(
              _unlockHidden ? 'drafts.unlock.show' : 'drafts.unlock.hide',
            ),
            onPressed: () => setState(() => _unlockHidden = !_unlockHidden),
            icon: Icon(_unlockHidden ? Icons.visibility : Icons.visibility_off),
          ),
        ),
        onSubmitted: (_) => unawaited(_restore()),
      ),
      if (_error != null)
        Text(t(_error!), key: const Key('v3_draft_unlock_error'), style: style),
      Wrap(
        spacing: 8,
        children: [
          _button(
            'v3_draft_unlock_submit',
            'drafts.unlock.submit',
            _busy ? null : _restore,
          ),
          continueLocal,
        ],
      ),
      _button(
        'v3_draft_unlock_lost_code',
        'drafts.unlock.lostCodeTitle',
        () => setState(() => _showLostCode = !_showLostCode),
      ),
      if (_showLostCode) Text(t('drafts.unlock.lostCode'), style: style),
    ]);
  }
}

class V3DraftServerMetadata extends StatelessWidget {
  const V3DraftServerMetadata({super.key});

  @override
  Widget build(BuildContext context) => ExpansionTile(
    key: const Key('v3_draft_server_metadata'),
    tilePadding: EdgeInsets.zero,
    childrenPadding: const EdgeInsets.only(bottom: 8),
    title: Text(context.draftsCopy('drafts.privacy.metadataTitle')),
    children: [
      Text(
        context.draftsCopy('drafts.privacy.metadata'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    ],
  );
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
  Future<bool> _confirm() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.draftsCopy('drafts.disable.title')),
        content: Text(context.draftsCopy('drafts.disable.body')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.draftsCopy('drafts.action.cancel')),
          ),
          TextButton(
            key: const Key('v3_draft_sync_disable_confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.draftsCopy('drafts.disable.confirm')),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<String?> _confirmUndecryptable(int count) {
    final canUnlock = widget.service.draftRecoveryAvailable;
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.draftsCopy('drafts.disable.title')),
        content: Text(
          count > 0
              ? context.draftsCopy('drafts.disable.undecryptable', n: count)
              : context.draftsCopy('drafts.disable.undecryptableNoCount'),
        ),
        actions: [
          if (canUnlock)
            TextButton(
              key: const Key('v3_draft_sync_disable_unlock'),
              onPressed: () => Navigator.pop(context, 'unlock'),
              child: Text(context.draftsCopy('drafts.disable.unlockFirst')),
            ),
          TextButton(
            onPressed: () => Navigator.pop(context, 'cancel'),
            child: Text(context.draftsCopy('drafts.action.cancel')),
          ),
          TextButton(
            key: const Key('v3_draft_sync_disable_force'),
            onPressed: () => Navigator.pop(context, 'force'),
            child: Text(context.draftsCopy('drafts.disable.forceConfirm')),
          ),
        ],
      ),
    );
  }

  Future<bool> _unlockBeforeDisable(String? owner) async {
    // The failed disable paused sync. Reload settings without changing the
    // server's enabled setting, then let the user unlock and cancel or retry.
    final active = await widget.service.retryServerDraftSync();
    if (!active || !mounted || widget.service.account?.did != owner) {
      return false;
    }
    final code = await showDialog<String>(
      context: context,
      builder: (context) => _DraftUnlockDialog(service: widget.service),
    );
    return code == 'unlocked';
  }

  void _message(String key) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.draftsCopy(key))));
  }

  Future<void> _change(bool value) async {
    if (_busy) return;
    final owner = widget.service.account?.did;
    setState(() => _busy = true);
    try {
      if (value) {
        await widget.service.setServerDraftsOptIn(true);
        if (mounted && widget.service.isServerDraftsActive) {
          _message('drafts.enable.done');
        }
        return;
      }
      if (!await _confirm() || !mounted) return;
      if (widget.service.account?.did != owner) return;
      try {
        await widget.service.setServerDraftsOptIn(false, deleteEnvelopes: true);
      } on V3UndecryptableDraftsException catch (e) {
        if (!mounted) return;
        final choice = await _confirmUndecryptable(e.count);
        if (!mounted || widget.service.account?.did != owner) return;
        if (choice == 'unlock') {
          final unlocked = await _unlockBeforeDisable(owner);
          if (!unlocked || !mounted || widget.service.account?.did != owner) {
            return;
          }
          try {
            await widget.service.setServerDraftsOptIn(
              false,
              deleteEnvelopes: true,
            );
          } on V3UndecryptableDraftsException catch (remaining) {
            if (!mounted) return;
            final force = await _confirmUndecryptable(remaining.count);
            if (force != 'force' ||
                !mounted ||
                widget.service.account?.did != owner) {
              return;
            }
            await widget.service.setServerDraftsOptIn(
              false,
              deleteEnvelopes: true,
              allowUndecryptableDeletion: true,
            );
          }
        } else if (choice == 'force') {
          await widget.service.setServerDraftsOptIn(
            false,
            deleteEnvelopes: true,
            allowUndecryptableDeletion: true,
          );
        } else {
          return;
        }
      }
      if (mounted &&
          !widget.service.isServerDraftsActive &&
          widget.service.serverDraftsError == null) {
        _message('drafts.disable.done');
      }
    } catch (_) {
      if (!mounted) return;
      _message('drafts.settings.changeFailed');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.service,
    builder: (context, _) {
      final service = widget.service;
      final status = service.serverDraftsError != null
          ? 'drafts.settings.statusUnknown'
          : service.isServerDraftsActive
          ? 'drafts.settings.statusOn'
          : 'drafts.settings.statusOff';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            key: const Key('v3_server_drafts_opt_in'),
            title: Text(context.draftsCopy('drafts.settings.title')),
            subtitle: Text(
              "${context.draftsCopy('drafts.settings.subtitle')}\n${context.draftsCopy(status)}",
            ),
            value: service.serverDraftsOptedIn,
            onChanged: _busy || !service.isAuthenticated ? null : _change,
          ),
          const V3DraftServerMetadata(),
          V3DraftRecoveryPanel(service: service, settings: true),
        ],
      );
    },
  );
}

class _DraftUnlockDialog extends StatefulWidget {
  const _DraftUnlockDialog({required this.service});
  final V3ThinClientService service;

  @override
  State<_DraftUnlockDialog> createState() => _DraftUnlockDialogState();
}

class _DraftUnlockDialogState extends State<_DraftUnlockDialog> {
  final _code = TextEditingController();
  bool _busy = false;
  bool _hidden = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _code.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.service.unlockDraftsWithRecoveryCode(_code.text);
      if (mounted) Navigator.pop(context, 'unlocked');
    } catch (e) {
      if (mounted) {
        setState(
          () => _error = draftUnlockFailureCopy(classifyDraftUnlockError(e)),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final available = widget.service.draftRecoveryAvailable;
    return AlertDialog(
      title: Text(context.draftsCopy('drafts.disable.unlockFirst')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (available)
            TextField(
              controller: _code,
              autocorrect: false,
              enableSuggestions: false,
              obscureText: _hidden,
              decoration: InputDecoration(
                labelText: context.draftsCopy('drafts.recovery.codeLabel'),
                helperText: context.draftsCopy('drafts.unlock.inputHint'),
                suffixIcon: IconButton(
                  tooltip: context.draftsCopy(
                    _hidden ? 'drafts.unlock.show' : 'drafts.unlock.hide',
                  ),
                  onPressed: () => setState(() => _hidden = !_hidden),
                  icon: Icon(_hidden ? Icons.visibility : Icons.visibility_off),
                ),
              ),
            )
          else
            Text(context.draftsCopy('drafts.unlock.noCode')),
          if (_error != null) Text(context.draftsCopy(_error!)),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(context.draftsCopy('drafts.action.cancel')),
        ),
        if (available)
          TextButton(
            onPressed: _busy ? null : _submit,
            child: Text(context.draftsCopy('drafts.unlock.submit')),
          ),
      ],
    );
  }
}

Future<void> confirmAndLogoutWithDrafts(
  BuildContext context,
  V3ThinClientService service,
) async {
  final owner = service.account?.did;
  await service.flushActiveDrafts();
  if (!context.mounted || service.account?.did != owner) return;
  final unsynced = await service.hasUnsyncedLocalDrafts();
  final hasKey = await service.hasLocalDraftKey();
  if (hasKey && service.isServerDraftsActive) {
    await service.refreshDraftRecovery();
  }
  if (!context.mounted || service.account?.did != owner) return;
  final recovery = switch (service.draftRecoveryStatus) {
    _ when !service.isServerDraftsActive => V3LogoutRecoveryState.unknown,
    V3DraftRecoveryStatus.configured => V3LogoutRecoveryState.configured,
    V3DraftRecoveryStatus.missing => V3LogoutRecoveryState.missing,
    V3DraftRecoveryStatus.locked =>
      service.draftRecoveryAvailable
          ? V3LogoutRecoveryState.configured
          : V3LogoutRecoveryState.missing,
    V3DraftRecoveryStatus.unknown => V3LogoutRecoveryState.unknown,
  };
  if (!unsynced) {
    if (hasKey) {
      final confirmed = await showV3LogoutWarning(context, recovery: recovery);
      if (!confirmed || service.account?.did != owner) return;
      // A draft may have changed while the dialog was open.
      final nowUnsynced = await service.hasUnsyncedLocalDrafts();
      if (!context.mounted || service.account?.did != owner) return;
      if (nowUnsynced) {
        final choice = await showV3LogoutDraftsDialog(
          context,
          recovery: recovery,
        );
        if (choice == null ||
            choice == V3LogoutDraftAction.cancel ||
            service.account?.did != owner) {
          return;
        }
        await service.logout(
          keepEncryptedDrafts: choice == V3LogoutDraftAction.keepEncrypted,
        );
        return;
      }
    }
    await service.logout();
    return;
  }
  final choice = await showV3LogoutDraftsDialog(
    context,
    recovery: hasKey || service.isServerDraftsFlagEnabled ? recovery : null,
  );
  if (choice == null ||
      choice == V3LogoutDraftAction.cancel ||
      service.account?.did != owner) {
    return;
  }
  await service.logout(
    keepEncryptedDrafts: choice == V3LogoutDraftAction.keepEncrypted,
  );
}
