import 'dart:async';

import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import '../config/app_environment.dart';
import '../l10n/app_l10n.dart';
import '../services/app_view_timeline_client.dart';
import '../services/handle_resolver.dart';
import '../services/ops_dispatch_service.dart';
import '../services/safety_actions.dart';
import '../theme/ansible_design.dart';
import '../theme/elix_screen_style.dart';
import '../widgets/ansible_screen_chrome.dart';
import '../widgets/author_label.dart';
import '../widgets/community_notes_panel.dart';
import '../widgets/mention_picker.dart';
import '../widgets/mention_text.dart';
import '../widgets/reaction_bar.dart';
import '../widgets/publication_time.dart';
import '../widgets/report_dialog.dart';
import 'user_profile_screen.dart';
import '../services/composer_draft_store.dart';
import '../widgets/composer_draft_boundary.dart';

import 'v3_content_info.dart';
import '../services/content_signature_source.dart';

typedef ContentThreadFetcher = Future<AppViewTimelinePage> Function({
  required String threadId,
});

/// Detail view for a standalone content item (murmur/note): the full content as
/// the head, plus a comment thread. Comments are `post` ops keyed by the
/// content's entity id (`threadId == contentId`); they read back from the
/// Relay's `GET /api/v1/thread/:thread_id`, merged with local replies.
class ContentDetailScreen extends StatefulWidget {
  const ContentDetailScreen({
    super.key,
    required this.db,
    required this.localDid,
    required this.contentId,
    this.contentKind,
    required this.authorDid,
    required this.body,
    required this.opsDispatchService,
    required this.onFlushPendingOps,
    this.title,
    this.timeAgo,
    this.appViewBaseUrl,
    this.threadFetcher,
    this.mentionSearch,
    this.mentionProfileResolver,
    this.screenStyle = ElixScreenStyle.paper,
    this.safetyActions,
  });

  final AppDatabase db;
  final String localDid;
  final String contentId;
  final String? contentKind;
  final String authorDid;
  final String body;
  final String? title;
  final String? timeAgo;
  final OpsDispatchService opsDispatchService;
  final Future<void> Function() onFlushPendingOps;

  /// Defaults to the build's configured AppView; injectable for tests.
  final String? appViewBaseUrl;
  final ContentThreadFetcher? threadFetcher;
  final MentionActorSearch? mentionSearch;
  final PublicProfileResolver? mentionProfileResolver;

  /// Follows the originating board/feed's Paper/Ink choice.
  final ElixScreenStyle screenStyle;
  final SafetyActions? safetyActions;

  @override
  State<ContentDetailScreen> createState() => _ContentDetailScreenState();
}

class _ContentDetailScreenState extends State<ContentDetailScreen> {
  String get _draftKey => ComposerDraftStore.key(
    widget.localDid,
    'reply',
    'thread:${widget.contentId}',
  );
  final _composer = TextEditingController();
  final _composerFocus = FocusNode();
  final MentionDraft _mentions = MentionDraft();
  late final DriftPostRepository _postRepo;
  List<AppViewTimelineItem> _remoteReactionItems = const [];
  List<AppViewTimelineItem> _remoteContentItems = const [];

  void _showContentInfo({
    required String id,
    required String authorDid,
    required String body,
  }) {
    AppViewTimelineItem? remote;
    for (final item in _remoteContentItems) {
      if (item.entityId != id ||
          item.entityType == 'reaction' ||
          item.authorDid != authorDid) {
        continue;
      }
      final content = item.entityType == 'murmur' || item.entityType == 'note'
          ? item.payload['body'] ?? item.payload['content']
          : item.payload['content'] ?? item.payload['body'];
      if (content == body) remote = item;
    }
    if (remote != null) {
      showV3ContentInfo(
        context,
        contentId: id,
        sigVerified: remote.signatureVerified,
        isExternal: isExternalTimelineItem(remote),
      );
      return;
    }
    final cached = ServerContentSignatures.lookup(
      id: id,
      authorDid: authorDid,
      content: body,
    );
    showV3ContentInfo(
      context,
      contentId: id,
      sigVerified: cached?.verified,
      isExternal: cached?.external ?? false,
    );
  }

  final _deletedCommentIds = <String>{};
  List<_Comment> _comments = const [];
  bool _loading = true;
  bool _posting = false;
  bool _mentionPickerOpen = false;
  bool get _dark {
    switch (widget.screenStyle) {
      case ElixScreenStyle.ink:
        return true;
      case ElixScreenStyle.paper:
        return false;
      case ElixScreenStyle.system:
        return WidgetsBinding.instance.platformDispatcher.platformBrightness ==
            Brightness.dark;
    }
  }

  Color get _bg => _dark ? AnsibleDesign.darkPaper : AnsibleDesign.paper;
  Color get _deep =>
      _dark ? AnsibleDesign.darkPaperDeep : AnsibleDesign.paperDeep;
  Color get _fg => _dark ? AnsibleDesign.darkInk : AnsibleDesign.ink;
  Color get _muted =>
      _dark ? AnsibleDesign.darkInkMuted : AnsibleDesign.inkMuted;
  Color get _faint =>
      _dark ? AnsibleDesign.darkInkFaint : AnsibleDesign.inkFaint;
  Color get _rule => _dark ? AnsibleDesign.darkRule : AnsibleDesign.rule;
  Color get _ruleSoft =>
      _dark ? AnsibleDesign.darkRuleSoft : AnsibleDesign.ruleSoft;
  Color get _accent => _dark ? AnsibleDesign.darkOchre : AnsibleDesign.accent;
  Color get _danger => _dark ? AnsibleDesign.darkEmber : AnsibleDesign.danger;

  String get _appViewBaseUrl =>
      widget.appViewBaseUrl ?? AppEnvironment.socialRelayBaseUrl;
  SafetyActions get _safetyActions => widget.safetyActions ?? SafetyActions();

  @override
  void initState() {
    super.initState();
    _postRepo = DriftPostRepository(widget.db);
    unawaited(_load());
  }

  @override
  void dispose() {
    _composer.dispose();
    _composerFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    // Local-first: comments are stored as local posts keyed by the content id
    // (own comments + any synced from followed users), so they show and persist
    // regardless of the relay/AppView. The AppView is a best-effort merge for
    // remote comments not yet synced locally.
    final byId = <String, _Comment>{};
    final blockedAuthors = await _safetyActions.blockedAuthors(widget.localDid);
    for (final p in await _postRepo.list(threadId: widget.contentId)) {
      if (p.isDeleted) {
        _deletedCommentIds.add(p.id);
        continue;
      }
      if (blockedAuthors.contains(p.authorId)) continue;
      byId[p.id] = _Comment(
        id: p.id,
        authorDid: p.authorId,
        body: p.content,
        mentions: p.mentions,
        createdAt: p.createdAt,
      );
    }
    if (mounted) {
      setState(() {
        _comments = _sorted(byId.values);
        _loading = false;
      });
    }

    if (_appViewBaseUrl.isEmpty && widget.threadFetcher == null) return;
    try {
      final page = widget.threadFetcher != null
          ? await widget.threadFetcher!(threadId: widget.contentId)
          : await AppViewTimelineClient(baseUrl: _appViewBaseUrl)
                .fetchCompleteThread(threadId: widget.contentId);
      for (final i in page.items) {
        if (i.entityType == 'reaction') continue;
        if (i.entityType != 'comment') continue;
        if (_deletedCommentIds.contains(i.entityId) ||
            blockedAuthors.contains(i.authorDid)) {
          continue;
        }
        final remoteMentionDids = _parseMentionDids(i.payload['mentionDids']);
        final remote = _Comment(
          id: i.entityId,
          authorDid: i.authorDid,
          body: (i.payload['content'] ?? i.payload['body'] ?? '').toString(),
          mentionDids: remoteMentionDids,
          mentions: _parseMentions(
            i.payload['mentions'],
            allowedDids: remoteMentionDids,
          ),
          createdAt: i.createdAt,
        );
        final local = byId[i.entityId];
        byId[i.entityId] = local == null
            ? remote
            : local.withMentionMetadata(
                mentionDids: remote.mentionDids,
                mentions: remote.mentions,
              );
      }
      if (mounted) {
        setState(() {
          byId.removeWhere((id, _) => _deletedCommentIds.contains(id));
          _comments = _sorted(byId.values);
          _remoteContentItems = page.items
              .where((i) => i.entityType != 'reaction')
              .toList();
          _remoteReactionItems = page.items
              .where((i) => i.entityType == 'reaction')
              .toList();
        });
      }
    } catch (_) {
      // AppView unavailable (e.g. endpoint not deployed) — local list stands.
    }
  }

  List<_Comment> _sorted(Iterable<_Comment> comments) {
    final list = comments.toList();
    // Oldest-first reads naturally as a conversation.
    list.sort((a, b) {
      final at = a.createdAt, bt = b.createdAt;
      if (at == null || bt == null) return 0;
      return at.compareTo(bt);
    });
    return list;
  }

  Future<void> _send() async {
    final text = _composer.text.trim();
    if (text.isEmpty || _posting) return;
    setState(() => _posting = true);
    try {
      final commentId = const Uuid().v4();
      final now = DateTime.now();
      final mentions = _mentions.activeMentions(
        text,
        excludingDid: widget.localDid,
      );
      final mentionDids = mentions
          .map((mention) => mention.did)
          .toList(growable: false);
      // Persist locally first (so it survives offline / a down relay), then
      // enqueue the signed comment op for sync.
      await _postRepo.create(
        Post(
          id: commentId,
          threadId: widget.contentId,
          boardId: '',
          authorId: widget.localDid,
          content: text,
          createdAt: now,
          updatedAt: now,
          lastEditAt: now,
          signatureVerified: false,
          mentions: mentions,
        ),
      );
      final op = CrdtOpBuilder.createComment(
        authorDid: widget.localDid,
        entityId: commentId,
        targetId: widget.contentId,
        content: text,
        mentionDids: mentionDids,
        mentions: mentions,
      ).copyWith(status: 'awaiting_authorization');
      await widget.opsDispatchService.repository.enqueue(op);
      _composer.clear();
      _mentions.clear();
      await ComposerDraftStore.shared.clear(_draftKey);
      try {
        await widget.opsDispatchService.signAndEnqueue(op);
        unawaited(widget.onFlushPendingOps());
      } catch (_) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                context.uiCopy(
                  zh: '留言已存本機，請到傳送中心完成授權。',
                  en: 'Reply saved locally. Complete authorization in the sending center.',
                ),
              ),
            ),
          );
        }
      }
      if (!mounted) return;
      setState(() {
        _comments = _sorted([
          ..._comments,
          _Comment(
            id: commentId,
            authorDid: widget.localDid,
            body: text,
            mentionDids: mentionDids,
            mentions: mentions,
            createdAt: now,
          ),
        ]);
        _composer.clear();
        _mentions.clear();
        _posting = false;
      });
    } catch (_) {
      if (mounted) setState(() => _posting = false);
    }
  }

  void _onComposerChanged(String _) {
    if (_posting || _mentionPickerOpen) return;
    final value = _composer.value;
    final cursor = value.selection.baseOffset;
    if (!value.selection.isCollapsed || cursor <= 0) return;
    if (value.text[cursor - 1] != '@') return;
    if (cursor > 1 && !RegExp(r'\s').hasMatch(value.text[cursor - 2])) return;

    _mentionPickerOpen = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await _pickMention(replaceStart: cursor - 1, replaceEnd: cursor);
      _mentionPickerOpen = false;
    });
  }

  Future<void> _pickMention({int? replaceStart, int? replaceEnd}) async {
    final actor = await showMentionPicker(
      context: context,
      search: widget.mentionSearch,
      excludingDid: widget.localDid,
    );
    if (!mounted || actor == null) return;
    final token = _mentions.record(actor);
    insertMention(
      _composer,
      actor,
      token: token,
      replaceStart: replaceStart,
      replaceEnd: replaceEnd,
    );
    _composerFocus.requestFocus();
  }

  Future<void> _editComment(_Comment c) async {
    final controller = TextEditingController(text: c.body);
    final newText = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.uiCopy(zh: '編輯留言', en: 'Edit comment')),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 1,
          maxLines: 5,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(context.uiCopy(zh: '取消', en: 'Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: Text(context.uiCopy(zh: '儲存', en: 'Save')),
          ),
        ],
      ),
    );
    if (newText == null || newText.isEmpty || newText == c.body) return;
    final existing = await _postRepo.getById(c.id);
    if (existing != null) {
      final now = DateTime.now();
      await _postRepo.update(
        Post(
          id: existing.id,
          threadId: existing.threadId,
          boardId: existing.boardId,
          authorId: existing.authorId,
          content: newText,
          createdAt: existing.createdAt,
          updatedAt: now,
          lastEditAt: now,
          signatureVerified: false,
          mentions: existing.mentions,
        ),
      );
    }
    await widget.opsDispatchService.signAndEnqueue(
      CrdtOpBuilder.updateComment(
        authorDid: widget.localDid,
        entityId: c.id,
        newContent: newText,
      ),
    );
    unawaited(widget.onFlushPendingOps());
    await _load();
  }

  Future<void> _deleteComment(_Comment c) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(context.uiCopy(zh: '刪除留言', en: 'Delete comment')),
        content: Text(
          context.uiCopy(zh: '確定要刪除這則留言嗎？', en: 'Delete this comment?'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(context.uiCopy(zh: '取消', en: 'Cancel')),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              context.uiCopy(zh: '刪除', en: 'Delete'),
              style: TextStyle(color: _danger),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _postRepo.delete(c.id);
    _deletedCommentIds.add(c.id);
    await widget.opsDispatchService.signAndEnqueue(
      CrdtOpBuilder.deleteComment(authorDid: widget.localDid, entityId: c.id),
    );
    unawaited(widget.onFlushPendingOps());
    if (mounted) {
      setState(() => _comments = _comments.where((x) => x.id != c.id).toList());
    }
  }

  Future<void> _reportSafety({_Comment? comment}) async {
    final subjectDid = comment?.authorDid ?? widget.authorDid;
    if (subjectDid == widget.localDid) return;
    final draft = await showReportDialog(context);
    if (draft == null || !mounted) return;
    try {
      await sendLegacyReport<void>(
        context,
        draft,
        (draft) => _safetyActions.reportContent(
          reporterDid: widget.localDid,
          subjectDid: subjectDid,
          targetKind: comment == null ? 'content' : 'comment',
          targetRef: comment?.id ?? widget.contentId,
          reasonCode: draft.reasonCode,
          note: draft.note,
          sourceUrl: draft.sourceUrl,
          signals: draft.signals,
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.uiCopy(zh: '已將檢舉送交管理者', en: 'Report sent to the operator'),
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.uiCopy(
              zh: '目前無法送出檢舉，請稍後再試',
              en: 'Could not send the report. Please try again.',
            ),
          ),
        ),
      );
    }
  }

  Future<void> _blockAndReport({_Comment? comment}) async {
    final subjectDid = comment?.authorDid ?? widget.authorDid;
    if (subjectDid == widget.localDid) return;
    final draft = await showReportDialog(context, blockUser: true);
    if (draft == null || !mounted) return;
    var notified = true;
    try {
      await sendLegacyReport<void>(
        context,
        draft,
        (draft) => _safetyActions.blockAndReport(
          reporterDid: widget.localDid,
          subjectDid: subjectDid,
          targetKind: comment == null ? 'content' : 'comment',
          targetRef: comment?.id ?? widget.contentId,
          reasonCode: draft.reasonCode,
          note: draft.note,
          sourceUrl: draft.sourceUrl,
          signals: draft.signals,
        ),
        blockUser: true,
      );
    } catch (_) {
      notified = false;
    }
    if (!mounted) return;
    if (comment == null || subjectDid == widget.authorDid) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _comments = _comments
          .where((item) => item.authorDid != subjectDid)
          .toList();
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          notified
              ? context.uiCopy(
                  zh: '已封鎖；內容已移除並通知管理者',
                  en: 'User blocked; content removed and operator notified',
                )
              : context.uiCopy(
                  zh: '已封鎖並移除內容；管理者通知暫時送出失敗',
                  en: 'User blocked and content removed; operator notification failed',
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ElixScreenStyleScope(
      style: widget.screenStyle,
      child: AnsibleScreenScaffold(
        title: context.uiCopy(zh: '貼文', en: 'POST'),
        leadingLabel: context.uiCopy(zh: '← 返回', en: '← Back'),
        child: ComposerDraftBoundary(
          draftKey: _draftKey,
          controllers: [_composer],
          snapshot: () => {
            'body': _composer.text,
            'mentions': _mentions.toJson(),
          },
          restore: (data) => setState(() {
            _composer.text = data['body'] as String? ?? '';
            _mentions.restore(data['mentions']);
          }),
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.only(bottom: 16),
                  children: [
                    _head(context),
                    CommunityNotesPanel(
                      targetRef: widget.contentId,
                      localDid: widget.localDid,
                      opsDispatchService: widget.opsDispatchService,
                      onFlushPendingOps: widget.onFlushPendingOps,
                      appViewBaseUrl: _appViewBaseUrl,
                    ),
                    if (_loading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 28),
                        child: Center(
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      )
                    else if (_comments.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 20, 16, 20),
                        child: Text(
                          context.uiCopy(
                            zh: '還沒有留言，搶頭香！',
                            en: 'No comments yet — be the first.',
                          ),
                          style: TextStyle(fontSize: 13, color: _faint),
                        ),
                      )
                    else
                      for (final c in _comments) _commentRow(context, c),
                  ],
                ),
              ),
              _composerBar(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _head(BuildContext context) {
    final title = (widget.title ?? '').trim();
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _rule, width: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // post-top: avatar + handle + signed byline.
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _detailAvatar(widget.authorDid),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AuthorLabel(
                      did: widget.authorDid,
                      style: TextStyle(
                        fontFamily: AnsibleDesign.sans,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        height: 1.2,
                        color: _fg,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.timeAgo ?? '',
                      style: TextStyle(
                        fontFamily: AnsibleDesign.sans,
                        fontSize: 12,
                        color: _faint,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                key: const Key('content_safety_menu'),
                tooltip: context.uiCopy(zh: '更多選項', en: 'More options'),
                icon: Icon(Icons.more_horiz, color: _muted),
                onSelected: (value) {
                  if (value == 'content_info') {
                    _showContentInfo(
                      id: widget.contentId,
                      authorDid: widget.authorDid,
                      body: widget.body,
                    );
                  }
                  if (value == 'report') _reportSafety();
                  if (value == 'block') _blockAndReport();
                },
                itemBuilder: (context) => [
                  v3ContentInfoMenuItem<String>(context, 'content_info'),
                  if (widget.authorDid != widget.localDid) ...[
                    PopupMenuItem(
                      value: 'report',
                      child: Text(context.uiCopy(zh: '檢舉', en: 'Report')),
                    ),
                    PopupMenuItem(
                      value: 'block',
                      child: Text(
                        context.uiCopy(
                          zh: '封鎖並檢舉使用者',
                          en: 'Block and report user',
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ],
          ),
          if (title.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              title,
              style: TextStyle(
                fontFamily: AnsibleDesign.serif,
                fontSize: 16.5,
                height: 1.4,
                fontWeight: FontWeight.w700,
                color: _fg,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Text(
            widget.body.isEmpty ? context.l10n.noContentYet : widget.body,
            style: TextStyle(
              fontFamily: AnsibleDesign.serif,
              fontSize: 15,
              height: 1.72,
              color: _fg,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ReactionBar(
                key: const Key('content_detail_reactions'),
                db: widget.db,
                targetId: widget.contentId,
                targetType: TargetType.thread,
                localDid: widget.localDid,
                opsDispatchService: widget.opsDispatchService,
                onFlushPendingOps: widget.onFlushPendingOps,
                remoteItems: _remoteReactionItems,
                color: _muted,
              ),
              _detailAction(
                Icons.mode_comment_outlined,
                label: context.uiCopy(zh: '回覆', en: 'Reply'),
                key: const Key('content_detail_comments'),
                count: _comments.length,
                onTap: () => _composerFocus.requestFocus(),
              ),
              Builder(
                builder: (anchor) => _detailAction(
                  Icons.ios_share_outlined,
                  label: context.uiCopy(zh: '分享', en: 'Share'),
                  onTap: () => _share(anchor),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _share(BuildContext anchor) {
    final kind = widget.contentKind;
    final base = AppEnvironment.forumWebBaseUrl.replaceAll(RegExp(r'/+$'), '');
    final text = kind == null
        ? (widget.body.isNotEmpty ? widget.body : (widget.title ?? ''))
        : '$base/#/content/$kind/${Uri.encodeComponent(widget.contentId)}';
    if (text.isEmpty) return;
    final box = anchor.findRenderObject() as RenderBox?;
    SharePlus.instance.share(
      ShareParams(
        text: text,
        sharePositionOrigin: box == null
            ? null
            : box.localToGlobal(Offset.zero) & box.size,
      ),
    );
  }

  Widget _detailAvatar(String did) {
    return FutureBuilder<String?>(
      initialData: HandleResolver.shared.cached(did),
      future: HandleResolver.shared.handleFor(did),
      builder: (context, snap) {
        final h = (snap.data ?? '').replaceFirst('@', '').trim();
        final initial = h.isEmpty ? '·' : h.substring(0, 1).toUpperCase();
        return Container(
          width: 40,
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: _accent, shape: BoxShape.circle),
          child: Text(
            initial,
            style: TextStyle(
              fontFamily: AnsibleDesign.serif,
              fontSize: 16,
              fontWeight: FontWeight.w500,
              color: _bg,
            ),
          ),
        );
      },
    );
  }

  Widget _detailAction(
    IconData icon, {
    required String label,
    Key? key,
    int? count,
    VoidCallback? onTap,
  }) {
    return TextButton.icon(
      key: key,
      onPressed: onTap,
      icon: Icon(icon, size: 20),
      style: TextButton.styleFrom(
        foregroundColor: _muted,
        minimumSize: const Size(44, 44),
      ),
      label: Text(count != null && count > 0 ? '$label $count' : label),
    );
  }

  Widget _commentRow(BuildContext context, _Comment c) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _ruleSoft, width: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AuthorLabel(
                      did: c.authorDid,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: _muted,
                      ),
                    ),
                    if (c.createdAt case final date?) ...[
                      const SizedBox(height: 3),
                      PublicationTime(
                        key: ValueKey('comment_time_${c.id}'),
                        date: date,
                        color: _muted,
                      ),
                    ],
                  ],
                ),
              ),
              // Authors can edit/delete their own comment; other users expose
              // the same report/block safety menu as top-level content.
              if (c.authorDid.isEmpty)
                V3ContentInfoMenu(contentId: c.id, sigVerified: null)
              else
                SizedBox(
                  height: 44,
                  width: 44,
                  child: PopupMenuButton<String>(
                    tooltip: context.uiCopy(zh: '更多選項', en: 'More options'),
                    padding: EdgeInsets.zero,
                    icon: Icon(Icons.more_horiz, size: 18, color: _faint),
                    onSelected: (v) {
                      if (v == 'content_info') {
                        _showContentInfo(
                          id: c.id,
                          authorDid: c.authorDid,
                          body: c.body,
                        );
                      }
                      if (v == 'edit') _editComment(c);
                      if (v == 'delete') _deleteComment(c);
                      if (v == 'report') _reportSafety(comment: c);
                      if (v == 'block') _blockAndReport(comment: c);
                    },
                    itemBuilder: (context) => <PopupMenuEntry<String>>[
                      v3ContentInfoMenuItem<String>(context, 'content_info'),
                      ...(c.authorDid == widget.localDid
                          ? [
                              PopupMenuItem(
                                value: 'edit',
                                child: Text(
                                  context.uiCopy(zh: '編輯', en: 'Edit'),
                                ),
                              ),
                              PopupMenuItem(
                                value: 'delete',
                                child: Text(
                                  context.uiCopy(zh: '刪除', en: 'Delete'),
                                  style: TextStyle(color: _danger),
                                ),
                              ),
                            ]
                          : [
                              PopupMenuItem(
                                value: 'report',
                                child: Text(
                                  context.uiCopy(zh: '檢舉', en: 'Report'),
                                ),
                              ),
                              PopupMenuItem(
                                value: 'block',
                                child: Text(
                                  context.uiCopy(
                                    zh: '封鎖並檢舉使用者',
                                    en: 'Block and report user',
                                  ),
                                ),
                              ),
                            ]),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 3),
          MentionText(
            text: c.body,
            mentionDids: c.mentionDids,
            mentions: c.mentions,
            profileResolver: widget.mentionProfileResolver,
            linkColor: _accent,
            onOpenProfile: _openMentionProfile,
            style: TextStyle(
              fontFamily: AnsibleDesign.serif,
              fontSize: 14.5,
              height: 1.6,
              color: _fg,
            ),
          ),
          ReactionBar(
            key: ValueKey('comment_reactions_${c.id}'),
            db: widget.db,
            targetId: c.id,
            targetType: TargetType.post,
            localDid: widget.localDid,
            opsDispatchService: widget.opsDispatchService,
            onFlushPendingOps: widget.onFlushPendingOps,
            remoteItems: _remoteReactionItems,
            color: _muted,
          ),
        ],
      ),
    );
  }

  void _openMentionProfile(String did, String? displayName) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UserProfileScreen(
          db: widget.db,
          followerDid: widget.localDid,
          did: did,
          displayName: displayName,
        ),
      ),
    );
  }

  Widget _composerBar(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: _bg,
        border: Border(top: BorderSide(color: _rule, width: 0.5)),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: SafeArea(
        top: false,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            IconButton(
              key: const Key('comment_mention_button'),
              onPressed: _posting ? null : () => _pickMention(),
              tooltip: context.uiCopy(zh: '提及其他人', en: 'Mention someone'),
              icon: Icon(Icons.alternate_email, size: 20, color: _fg),
            ),
            Expanded(
              child: TextField(
                key: const Key('comment_composer_field'),
                controller: _composer,
                focusNode: _composerFocus,
                onChanged: _onComposerChanged,
                minLines: 1,
                maxLines: 4,
                style: TextStyle(fontSize: 14, color: _fg),
                decoration: InputDecoration(
                  hintText: context.uiCopy(zh: '寫留言…', en: 'Write a comment…'),
                  isDense: true,
                  filled: true,
                  fillColor: _deep.withValues(alpha: 0.45),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(18),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: context.uiCopy(zh: '送出回覆', en: 'Send reply'),
              onPressed: _posting ? null : _send,
              icon: Icon(Icons.send, size: 20, color: _fg),
            ),
          ],
        ),
      ),
    );
  }
}

class _Comment {
  const _Comment({
    required this.id,
    required this.authorDid,
    required this.body,
    this.mentionDids = const [],
    this.mentions = const [],
    this.createdAt,
  });

  final String id;
  final String authorDid;
  final String body;
  final List<String> mentionDids;
  final List<PostMention> mentions;
  final DateTime? createdAt;

  _Comment withMentionMetadata({
    required List<String> mentionDids,
    required List<PostMention> mentions,
  }) => _Comment(
    id: id,
    authorDid: authorDid,
    body: body,
    mentionDids: mentions.isEmpty && mentionDids.isEmpty
        ? this.mentionDids
        : mentionDids,
    mentions: mentions.isEmpty ? this.mentions : mentions,
    createdAt: createdAt,
  );
}

List<String> _parseMentionDids(Object? value) => (value as List? ?? const [])
    .map((did) => did.toString().trim())
    .where((did) => did.startsWith('did:'))
    .take(10)
    .toList(growable: false);

List<PostMention> _parseMentions(
  Object? value, {
  required List<String> allowedDids,
}) => (value as List? ?? const [])
    .whereType<Map>()
    .map((raw) => PostMention.fromJson(Map<String, dynamic>.from(raw)))
    .where(
      (mention) =>
          allowedDids.contains(mention.did) && mention.token.startsWith('@'),
    )
    .take(10)
    .toList(growable: false);
