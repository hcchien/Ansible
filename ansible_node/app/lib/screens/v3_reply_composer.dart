import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/v3_relay_client.dart';
import '../services/v3_thin_client_service.dart';
import 'v3_discard_draft.dart';
import 'v3_terms_gate.dart';

/// The draft stays in memory until the user explicitly publishes it.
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
  @override
  void initState() {
    super.initState();
    _author = widget.service.account?.did;
  }

  bool _busy = false;
  bool _confirming = false;
  bool _hasText = false;

  Future<void> _close() async {
    if (_busy || _confirming) return;
    if (_body.text.trim().isNotEmpty) {
      _confirming = true;
      final discard = await confirmDiscardDraft(context);
      _confirming = false;
      if (!mounted || discard != true) return;
    }
    if (ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
  }

  String? _error;
  @override
  void dispose() {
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
      final result = await widget.service.publishContent(
        entityType: 'post',
        payload: {
          'content': _body.text.trim(),
          'threadId': target.threadId ?? target.entityId,
          if (target.boardId != null) 'boardId': target.boardId,
          if (const ['post', 'comment'].contains(target.entityType))
            'parentPostId': target.entityId,
        },
      );
      if (!result.accepted) {
        throw StateError('reply_not_accepted');
      }
      if (!mounted || widget.service.account?.did != _author) return;
      if (widget.inline) {
        _body.clear();
        _hasText = false;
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
    final editor = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const Key('v3_reply_body'),
          controller: _body,
          onChanged: (text) {
            final hasText = text.trim().isNotEmpty;
            if (_hasText != hasText || _error != null) {
              setState(() {
                _hasText = hasText;
                _error = null;
              });
            }
          },
          focusNode: widget.focusNode,
          minLines: widget.inline ? 2 : 3,
          maxLines: 8,
          maxLength: 5000,
          enabled: !_busy,
          decoration: InputDecoration(
            hintText: context.uiCopy(zh: '寫下你的回覆', en: 'Write a reply'),
          ),
        ),
        if (_error != null)
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
    final publish = FilledButton(
      key: const Key('v3_publish_reply'),
      onPressed: _busy || !_hasText ? null : _publish,
      child: Text(
        context.uiCopy(
          zh: _busy ? '發布中…' : '發布',
          en: _busy ? 'Publishing…' : 'Publish',
        ),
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
