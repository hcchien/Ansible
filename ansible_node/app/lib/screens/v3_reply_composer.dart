import 'dart:async';

import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/v3_draft_payload_codec.dart';
import '../services/v3_draft_sync_controller.dart';
import '../services/v3_relay_client.dart';
import '../services/v3_thin_client_service.dart';
import 'v3_discard_draft.dart';
import 'v3_terms_gate.dart';

import '../l10n/trust_copy.dart';
import 'v3_board_requirements.dart';

/// V3 reply composer with encrypted local draft cache, optional opt-in E2EE
/// server sync, and idempotent publishing.
class V3ReplyComposer extends StatefulWidget {
  const V3ReplyComposer({
    super.key,
    required this.service,
    required this.target,
    this.inline = false,
    this.onPublished,
    this.focusNode,
    this.board,
    this.onVerify,
  });
  final V3ThinClientService service;
  final AppViewTimelineItem target;
  final Map<String, dynamic>? board;
  final Future<void> Function(int tier)? onVerify;
  final bool inline;
  final Future<void> Function()? onPublished;
  final FocusNode? focusNode;
  @override
  State<V3ReplyComposer> createState() => _V3ReplyComposerState();
}

class _V3ReplyComposerState extends State<V3ReplyComposer>
    with AutomaticKeepAliveClientMixin<V3ReplyComposer> {
  @override
  bool get wantKeepAlive => widget.inline;
  final _body = TextEditingController();
  late final String? _author;
  late final V3DraftSyncController _draft;
  bool _busy = false;
  bool _confirming = false;
  bool _hasText = false;
  bool _restoringText = false;
  String? _error;

  String get _threadId => widget.target.threadId ?? widget.target.entityId;
  String? get _parentPostId =>
      const ['post', 'comment'].contains(widget.target.entityType)
      ? widget.target.entityId
      : null;

  @override
  void initState() {
    super.initState();
    _author = widget.service.account?.did;
    widget.service.addListener(_checkAuthor);
    _draft = V3DraftSyncController(
      kind: V3DraftKind.reply,
      initialBoardId: widget.target.boardId,
      initialThreadId: _threadId,
      initialParentPostId: _parentPostId,
      accountDidProvider: () => widget.service.account?.did,
      sessionTokenProvider: () => widget.service.session?.sessionToken,
      serverSyncEnabledProvider: () => widget.service.isServerDraftsActive,
      draftsClient: widget.service.draftsClient,
      localStore: widget.service.localDraftStore,
      codec: widget.service.draftPayloadCodec,
      keyStore: widget.service.draftKeyStore,
    );
    widget.service.registerDraftController(_draft);
    _draft.addListener(_onDraftChanged);
    unawaited(_restoreDraft());
  }

  bool _verifying = false;

  int? get _blockedTier {
    final account = widget.service.account;
    final board = widget.board;
    if (account == null || board == null) return null;
    final requirements = V3BoardRequirements(board);
    if (requirements.moderatorsOnly) return null;
    final required = requirements.level;
    if (required == null || required <= 0) return null;
    return account.trustTier.level < required ? required : null;
  }

  V3BoardRequirements? get _combinedRequirements {
    final board = widget.board;
    if (board == null || widget.service.account == null) return null;
    final requirements = V3BoardRequirements(board);
    if (requirements.moderatorsOnly || requirements.level != 1) return null;
    if (!requirements.postNeedsCredential && requirements.attributes.isEmpty) {
      return null;
    }
    return requirements;
  }

  bool get _knownMissingCredential {
    final requirements = _combinedRequirements;
    final account = widget.service.account;
    if (requirements == null ||
        account == null ||
        !account.verifiedAttributesKnown) {
      return false;
    }
    return requirements.attributes.any((a) => !account.hasAttribute(a));
  }

  bool get _unknownCredential {
    final requirements = _combinedRequirements;
    final account = widget.service.account;
    if (requirements == null || account == null) return false;
    return requirements.postNeedsCredential ||
        (requirements.attributes.isNotEmpty &&
            !account.verifiedAttributesKnown);
  }

  bool get _blocked => _blockedTier != null || _knownMissingCredential;

  String _combinedHint(BuildContext context) {
    final requirements = _combinedRequirements!;
    final account = widget.service.account!;
    final names = <String>[];
    void add(String name) {
      if (!names.contains(name)) names.add(name);
    }

    if (requirements.postNeedsCredential) {
      add(
        boardCredentialName(context, requirements.postCredential) ??
            context.uiCopy(
              zh: '此看板指定的憑證',
              en: 'the credential specified by this board',
            ),
      );
    }
    for (final a in requirements.attributes) {
      if (account.verifiedAttributesKnown && account.hasAttribute(a)) continue;
      add(
        a == 'twn_citizen'
            ? context.uiCopy(zh: '台灣國籍', en: 'Taiwanese nationality')
            : context.uiCopy(zh: '年滿 18 歲', en: '18 or older'),
      );
    }
    return trustCopy(context, 'reply.blocked.lv1.credential', {
      'credential': names.join(context.uiCopy(zh: '、', en: ' and ')),
    });
  }

  Future<void> _verify() async {
    final tier = _blockedTier;
    if (_verifying) return;
    if (tier == null) {
      if (_knownMissingCredential) await _credentialInfo();
      return;
    }
    if (widget.onVerify == null) return;
    _verifying = true;
    try {
      await widget.onVerify!(tier);
    } finally {
      _verifying = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _credentialInfo({bool infoOnly = false}) async {
    final requirements = _combinedRequirements;
    final account = widget.service.account;
    if (requirements == null || account == null) return;
    final paragraphs = <String>[];
    if (requirements.postNeedsCredential) {
      final name =
          boardCredentialName(context, requirements.postCredential) ??
          context.uiCopy(
            zh: '此看板要求的憑證',
            en: 'the credential required by this board',
          );
      paragraphs.addAll([
        trustCopy(context, 'u1.BX.summary', {'credential': name}),
        trustCopy(context, 'u1.BX.explain'),
      ]);
    }
    final missing = requirements.attributes
        .where(
          (a) => !account.verifiedAttributesKnown || !account.hasAttribute(a),
        )
        .toList();
    for (final a in missing) {
      paragraphs.add(
        trustCopy(context, 'u1.BA.summary', {
          'attribute': a == 'twn_citizen'
              ? context.uiCopy(zh: '台灣國籍', en: 'Taiwanese nationality')
              : context.uiCopy(zh: '年滿 18 歲', en: '18 or older'),
        }),
      );
    }
    if (missing.isNotEmpty) {
      paragraphs.add(trustCopy(context, 'u1.BA.explain'));
      // Account attributes are obtained through the existing ID check.
      if (widget.onVerify != null && !infoOnly) {
        _verifying = true;
        try {
          await widget.onVerify!(2);
        } finally {
          _verifying = false;
          if (mounted) setState(() {});
        }
        return;
      }
    }
    if (paragraphs.isEmpty) return;
    _verifying = true;
    try {
      await showTrustInfoSheet(
        context,
        title: trustCopy(context, 'reply.blocked.credential.action'),
        paragraphs: paragraphs,
        sheetKey: 'v3_reply_credential_info',
      );
    } finally {
      _verifying = false;
      if (mounted) setState(() {});
    }
  }

  bool get _hasCredentialAction =>
      _combinedRequirements != null &&
      (_combinedRequirements!.attributes.isNotEmpty
          ? true
          : _combinedRequirements!.postNeedsCredential);

  Future<void> _showCredentialAction() async {
    if (!_verifying) await _credentialInfo(infoOnly: !_knownMissingCredential);
  }

  void _checkAuthor() {
    if (mounted) setState(() {});
  }

  Future<void> _restoreDraft() async {
    final restored = await _draft.restore();
    if (!mounted || restored == null || !restored.hasUserText || _hasText) {
      return;
    }
    _restoringText = true;
    setState(() {
      _body.text = restored.body;
      _hasText = restored.body.trim().isNotEmpty;
    });
    _restoringText = false;
  }

  void _onDraftChanged() {
    if (!mounted) return;
    if (_draft.state == V3DraftSyncState.conflict) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _draft.state == V3DraftSyncState.conflict) {
          unawaited(_openConflictDialog());
        }
      });
    }
    setState(() {});
  }

  Future<void> _openConflictDialog() async {
    final serverText = _draft.conflictServerPlaintext;
    final choice = await showV3DraftConflictDialog(
      context,
      localPreview: _body.text,
      serverPreview: serverText?.body ?? '',
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case V3DraftConflictChoice.keepBoth:
        await _draft.resolveConflictKeepBoth();
      case V3DraftConflictChoice.useServer:
        await _draft.resolveConflictUseServer();
        if (mounted) {
          _restoringText = true;
          setState(() {
            _body.text = _draft.plaintext.body;
            _hasText = _body.text.trim().isNotEmpty;
          });
          _restoringText = false;
        }
      case V3DraftConflictChoice.keepLocal:
        await _draft.resolveConflictKeepLocal();
    }
  }

  Future<void> _close() async {
    if (_busy || _confirming) return;
    if (_body.text.trim().isNotEmpty) {
      _confirming = true;
      final action = await confirmCloseDraft(context);
      _confirming = false;
      if (!mounted ||
          action == null ||
          action == V3DraftCloseAction.keepWriting) {
        return;
      }
      if (action == V3DraftCloseAction.keepDraftAndClose) {
        await _draft.flush();
        if (!_draft.localPersisted) return;
      } else if (action == V3DraftCloseAction.discard) {
        await _draft.discard();
      }
    }
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    widget.service.removeListener(_checkAuthor);
    widget.service.unregisterDraftController(_draft);
    _draft.removeListener(_onDraftChanged);
    _draft.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _publish() async {
    if (_busy || _body.text.trim().isEmpty || _blocked) return;
    if (_author == null || widget.service.account?.did != _author) {
      setState(
        () => _error = context.uiCopy(
          zh: '請先登入，再重新開啟回覆。',
          en: 'Sign in and reopen this reply.',
        ),
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await ensureV3Terms(context) || !mounted) return;
      if (widget.service.account?.did != _author ||
          widget.service.isAuthorBlocked(widget.target.authorDid)) {
        setState(
          () => _error = context.uiCopy(
            zh: '目前無法回覆，請確認帳號和討論狀態。',
            en: 'Check your account and discussion status before replying.',
          ),
        );
        return;
      }
      final target = widget.target;
      final payload = {
        'content': _body.text.trim(),
        'threadId': _threadId,
        if (target.boardId != null) 'boardId': target.boardId,
        if (_parentPostId != null) 'parentPostId': _parentPostId,
      };
      final result = await _draft.publish(
        entityType: 'post',
        payload: payload,
        submit:
            ({
              required entityType,
              required payload,
              required idempotencyKey,
              draftId,
              draftRevision,
            }) => widget.service.publishContent(
              entityType: entityType,
              payload: payload,
              idempotencyKey: idempotencyKey,
              draftId: draftId,
              draftRevision: draftRevision,
            ),
      );
      if (!mounted) return;
      if (result == null) {
        setState(() => _error = context.l10n.draftPublishUnknown);
        return;
      }
      if (!result.accepted) {
        throw StateError('reply_not_accepted');
      }
      if (!mounted || widget.service.account?.did != _author) return;
      if (widget.inline) {
        _restoringText = true;
        _body.clear();
        _hasText = false;
        _restoringText = false;
        widget.focusNode?.unfocus();
        try {
          await widget.onPublished?.call();
        } catch (_) {
          if (mounted) {
            setState(
              () => _error = context.uiCopy(
                zh: '已發布回覆，請重新整理查看。',
                en: 'Reply published. Refresh to see it.',
              ),
            );
          }
        }
      } else {
        Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _error =
              '${context.uiCopy(zh: "無法發布回覆，草稿已保留。", en: "Could not publish. Your draft is preserved.")}${error is V3RelayException ? ' (${error.error})' : ''}',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (widget.service.account?.did != _author) {
      if (widget.inline) return const SizedBox.shrink();
      return AlertDialog(
        content: Text(context.uiCopy(zh: '登入帳號已變更', en: 'Account changed')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.uiCopy(zh: '關閉', en: 'Close')),
          ),
        ],
      );
    }
    final locked = _busy || _draft.isLockedForPublish;
    final blockedTier = _blockedTier;
    final credentialBlocked = blockedTier == null && _knownMissingCredential;
    final blocked = blockedTier != null || credentialBlocked;
    final blockedHint = !blocked
        ? null
        : _knownMissingCredential
        ? _combinedHint(context)
        : trustCopy(context, 'reply.blocked.lv' + blockedTier!.toString());
    final unknownCredential =
        blockedTier == null && !credentialBlocked && _unknownCredential;
    final VoidCallback? blockedAction = credentialBlocked
        ? (_hasCredentialAction ? _showCredentialAction : null)
        : (widget.onVerify == null ? null : _verify);
    final field = TextField(
      key: const Key('v3_reply_body'),
      controller: _body,
      focusNode: widget.focusNode,
      enabled: !locked && !blocked,
      readOnly: blocked,
      minLines: widget.inline ? 2 : 4,
      maxLines: widget.inline ? 6 : 10,
      onChanged: (text) {
        if (_restoringText) return;
        _draft.setComposing(_body.value.composing.isValid);
        _draft.update(body: text);
        final hasText = text.trim().isNotEmpty;
        if (_hasText != hasText || _error != null) {
          setState(() {
            _hasText = hasText;
            _error = null;
          });
        }
      },
      decoration: InputDecoration(
        hintText:
            blockedHint ?? context.uiCopy(zh: '寫下回覆…', en: 'Write a reply…'),
        hintMaxLines: !blocked ? null : 4,
      ),
    );
    final editor = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (blocked) ...[
          Semantics(
            key: const Key('v3_reply_blocked'),
            container: true,
            button: blockedAction != null,
            enabled: false,
            textField: true,
            label: blockedHint,
            onTap: blockedAction,
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: blockedAction,
              child: AbsorbPointer(child: field),
            ),
          ),
        ] else
          field,
        if (unknownCredential)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _combinedHint(context),
              key: const Key('v3_reply_credential_hint'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        if (blocked && blockedAction != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: FilledButton(
                key: const Key('v3_reply_verify'),
                onPressed: blockedAction,
                style: FilledButton.styleFrom(minimumSize: const Size(44, 44)),
                child: Text(
                  trustCopy(
                    context,
                    credentialBlocked || blockedTier == 2
                        ? 'reply.blocked.lv2.action.app'
                        : 'reply.blocked.lv' +
                              blockedTier!.toString() +
                              '.action',
                  ),
                ),
              ),
            ),
          )
        else if (unknownCredential && _hasCredentialAction)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('v3_reply_credential_action'),
                onPressed: _showCredentialAction,
                style: TextButton.styleFrom(minimumSize: const Size(44, 44)),
                child: Text(
                  trustCopy(context, 'reply.blocked.credential.action'),
                ),
              ),
            ),
          ),
        V3DraftStatusStrip(
          controller: _draft,
          onRetrySync: () => unawaited(_draft.retrySync()),
          onResolveConflict: () => unawaited(_openConflictDialog()),
          onRetryPublish: _busy ? null : _publish,
          onSaveAsNew: () => unawaited(_draft.saveAsNewDraft()),
          onDiscardUndecryptable: () => unawaited(_draft.discard()),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
    final publish = FilledButton(
      key: const Key('v3_publish_reply'),
      onPressed: (_busy || !_hasText || blocked) ? null : _publish,
      child: Text(
        _busy
            ? context.uiCopy(zh: '發布中…', en: 'Publishing…')
            : _draft.state == V3DraftSyncState.publishUnknown
            ? context.l10n.draftRetryPublish
            : context.uiCopy(zh: '發布', en: 'Publish'),
      ),
    );
    return PopScope(
      canPop: !_busy && !_hasText,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: widget.inline
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                editor,
                const SizedBox(height: 8),
                Align(alignment: Alignment.centerRight, child: publish),
              ],
            )
          : AlertDialog(
              scrollable: true,
              title: Text(context.uiCopy(zh: '回覆', en: 'Reply')),
              content: SizedBox(width: 440, child: editor),
              actions: [
                TextButton(
                  onPressed: _busy ? null : _close,
                  child: Text(context.uiCopy(zh: '取消', en: 'Cancel')),
                ),
                publish,
              ],
            ),
    );
  }
}
