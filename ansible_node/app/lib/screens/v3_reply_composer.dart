import 'dart:async';

import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/v3_draft_payload_codec.dart';
import '../services/v3_draft_sync_controller.dart';
import '../services/v3_relay_client.dart';
import '../services/v3_thin_client_service.dart';
import 'v3_discard_draft.dart';
import 'v3_draft_recovery_ui.dart';
import 'v3_terms_gate.dart';

/// V3 reply composer with encrypted local draft cache, default E2EE
/// server sync, and idempotent publishing.
class V3ReplyComposer extends StatefulWidget {
  const V3ReplyComposer({
    super.key,
    required this.service,
    required this.target,
    this.inline = false,
    this.onPublished,
    this.focusNode,
  });
  final V3ThinClientService service;
  final AppViewTimelineItem target;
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
      final action = await confirmCloseDraft(
        context,
        encryptedSync: !widget.service.isServerDraftsFlagEnabled
            ? V3DraftCloseSync.localOnly
            : _draft.isServerSyncActive
            ? V3DraftCloseSync.active
            : V3DraftCloseSync.inactive,
      );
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
    if (_busy || _body.text.trim().isEmpty) return;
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
    final editor = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('v3_reply_body'),
          controller: _body,
          focusNode: widget.focusNode,
          enabled: !locked,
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
            hintText: context.uiCopy(zh: '寫下回覆…', en: 'Write a reply…'),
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
        if (!_draft.isGuest && widget.service.isServerDraftsFlagEnabled)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: Text(
              v3DraftPrivacyCopy(
                context,
                controller: _draft,
                service: widget.service,
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        V3DraftRecoveryPanel(service: widget.service, controller: _draft),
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
      onPressed: (_busy || !_hasText) ? null : _publish,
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
