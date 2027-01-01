import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/v3_relay_client.dart';
import '../services/v3_session_store.dart';
import '../services/v3_thin_client_service.dart';
import 'v3_discard_draft.dart';
import 'v3_verification_widgets.dart';
import 'v3_terms_gate.dart';

import 'v3_board_requirements.dart';

/// Memory-only public draft; verification never sends or publishes its text.
class V3PublicComposer extends StatefulWidget {
  const V3PublicComposer({
    super.key,
    required this.service,
    required this.boards,
    this.initialType = 'murmur',
    this.initialBoardId,
    this.onRequireSignIn,
    this.onVerify,
  });
  final V3ThinClientService service;
  final List<Map<String, dynamic>> boards;
  final String initialType;
  final String? initialBoardId;
  final Future<void> Function()? onRequireSignIn;
  final Future<void> Function(int tier)? onVerify;
  @override
  State<V3PublicComposer> createState() => _V3PublicComposerState();
}

class _V3PublicComposerState extends State<V3PublicComposer> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  late String _type = widget.initialType;
  String? _board;
  String? _error;
  String? _notice;
  int? _requiredTier;
  bool _busy = false;
  bool _reviewing = false;
  bool _closing = false;
  bool _discardDialog = false;
  String? _authorDid;
  bool get _dirty => _title.text.isNotEmpty || _body.text.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _authorDid = widget.service.account?.did;
    _board =
        widget.initialBoardId ??
        (widget.boards.isEmpty
            ? null
            : widget.boards.first['hosted_board_id'] as String?);
    _title.addListener(_changed);
    _body.addListener(_changed);
    widget.service.addListener(_changed);
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.service.removeListener(_changed);
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    if (_busy || _discardDialog) return;
    if (_dirty) {
      _discardDialog = true;
      final discard = await confirmDiscardDraft(context);
      _discardDialog = false;
      if (discard != true || !mounted) return;
    }
    setState(() => _closing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context, false);
    });
  }

  int get _boardTier {
    if (_type != 'thread') return 0;
    final board = widget.boards
        .where((b) => b['hosted_board_id'] == _board)
        .firstOrNull;
    if (board == null) return 0;
    // Credential-only boards are enforced by the server; never infer Lv.2.
    return V3BoardRequirements(board).level ?? 0;
  }

  Future<void> _verify() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final tier = _requiredTier ?? _boardTier;
      if (widget.onVerify != null) {
        await widget.onVerify!(tier);
      } else {
        await showV3HumanVerificationWizard(
          context: context,
          service: widget.service,
          initialTier: tier,
        );
      }
      if (!mounted) return;
      setState(
        () => _notice = widget.service.trustTier.level >= tier
            ? context.uiCopy(
                zh: '驗證已完成。請預覽內容，再確認發佈。',
                en: 'Verification complete. Review your post before publishing.',
              )
            : context.uiCopy(
                zh: '草稿仍在這裡，可以稍後繼續驗證。',
                en: 'Your draft is here. You can resume verification later.',
              ),
      );
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = context.uiCopy(
            zh: '驗證暫時無法完成，草稿已保留。',
            en: 'Verification is unavailable. Your draft is retained.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _continue() async {
    if (_busy) return;
    if (_body.text.trim().isEmpty ||
        (_type != 'murmur' && _title.text.trim().isEmpty)) {
      setState(
        () => _error = context.uiCopy(
          zh: '請填寫內容與必要標題。',
          en: 'Enter the content and required title.',
        ),
      );
      return;
    }
    if (_type == 'thread' && _board == null) {
      setState(
        () =>
            _error = context.uiCopy(zh: '請先選擇看板。', en: 'Choose a board first.'),
      );
      return;
    }
    if (!widget.service.isAuthenticated) {
      setState(() => _busy = true);
      try {
        await widget.onRequireSignIn?.call();
      } catch (_) {
        if (mounted) {
          setState(
            () => _error = context.uiCopy(
              zh: '登入未完成，草稿已保留，請重試。',
              en: 'Sign-in did not complete. Your draft is retained; please retry.',
            ),
          );
        }
        return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
      if (!mounted || !widget.service.isAuthenticated) return;
      _authorDid ??= widget.service.account?.did;
      setState(
        () => _notice = context.uiCopy(
          zh: '已登入，草稿已保留。請繼續預覽。',
          en: 'Signed in. Your draft is retained; continue to review.',
        ),
      );
      return;
    }
    if (!await ensureV3Terms(context) || !mounted) return;
    _authorDid ??= widget.service.account?.did;
    if (_authorDid != widget.service.account?.did) {
      setState(
        () => _error = context.uiCopy(
          zh: '登入帳號已變更，請關閉草稿後重新撰寫。',
          en: 'Your account changed. Close this draft and start again.',
        ),
      );
      return;
    }
    if (widget.service.trustTier.level < (_requiredTier ?? _boardTier)) {
      setState(() => _requiredTier ??= _boardTier);
      await _verify();
      return;
    }
    if (!_reviewing) {
      setState(() {
        _reviewing = true;
        _error = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_type == 'thread') {
        await widget.service.createThread(
          boardId: _board!,
          title: _title.text.trim(),
          content: _body.text.trim(),
        );
      } else {
        await widget.service.createPersonalPost(
          type: _type,
          title: _title.text.trim(),
          content: _body.text.trim(),
        );
      }
      if (!mounted) return;
      setState(() => _closing = true);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context, true);
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _reviewing = false;
        if (error is V3RelayException &&
            (error.error == 'posting_requires_attributes' ||
                error.error == 'board_capability_required' ||
                error.error == 'credential_required')) {
          final board = widget.boards
              .where((b) => b['hosted_board_id'] == _board)
              .firstOrNull;
          final requirements = board == null
              ? null
              : V3BoardRequirements(board);
          if (requirements != null &&
              requirements.moderatorsOnly &&
              error.error == 'board_capability_required') {
            _error =
                context.uiCopy(zh: '僅板務可發文與回覆', en: 'Moderators only') +
                context.uiCopy(
                  zh: '。你已寫的內容會保留。',
                  en: '. What you wrote will be kept.',
                );
          } else {
            final names = <String>[];
            if (error.error == 'posting_requires_attributes') {
              for (final attr in error.missingAttributes) {
                if (attr == 'twn_citizen') {
                  names.add(
                    context.uiCopy(zh: '台灣國籍', en: 'Taiwanese nationality'),
                  );
                } else if (attr == 'age_18_plus') {
                  names.add(context.uiCopy(zh: '年滿 18 歲', en: '18 or older'));
                }
              }
              if (names.length != error.missingAttributes.length) names.clear();
            } else {
              final name = boardCredentialName(
                context,
                requirements?.postCredential,
              );
              if (name != null) names.add(name);
            }
            final zhName = names.isEmpty ? '此看板指定的憑證' : names.join('、');
            final enName = names.isEmpty
                ? 'the credential specified by this board'
                : names.join(' and ');
            _error = context.uiCopy(
              zh: '發文需持有 ' + zhName + '。你已寫的內容會保留。',
              en:
                  'Posting requires ' +
                  enName +
                  '. What you wrote will be kept.',
            );
          }
        } else if (error is V3RelayException && error.isPostingTierBlocked) {
          _requiredTier = error.requiredTrustTier ?? 1;
          final tier = V3TrustTier.fromLevel(_requiredTier);
          _error = context.uiCopy(
            zh: '這裡需要 ' + tier.label() + '，草稿已保留。',
            en:
                'This requires ' +
                tier.label(zh: false) +
                '. Your draft has been kept.',
          );
        } else {
          _error = context.uiCopy(
            zh: '未能發佈，草稿已保留，請重試。',
            en: 'Could not publish. Your draft is retained; please retry.',
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final needsVerification =
        widget.service.isAuthenticated &&
        widget.service.trustTier.level < (_requiredTier ?? _boardTier);
    final label = _type == 'murmur'
        ? context.uiCopy(zh: '構想', en: 'Idea')
        : _type == 'note'
        ? 'Note'
        : context.uiCopy(zh: '看板討論', en: 'Discussion');
    return PopScope<bool>(
      canPop: _closing || (!_dirty && !_busy),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: SafeArea(
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                24,
                16,
                24,
                MediaQuery.viewInsetsOf(context).bottom + 24,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _reviewing
                              ? context.uiCopy(zh: '確認發佈', en: 'Review post')
                              : context.uiCopy(
                                  zh: '寫下你的想法',
                                  en: 'Make room for an idea',
                                ),
                          style: theme.textTheme.titleLarge,
                        ),
                      ),
                      IconButton(
                        key: const Key('v3_compose_close'),
                        tooltip: context.uiCopy(zh: '關閉', en: 'Close'),
                        onPressed: _busy ? null : _close,
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (!_reviewing)
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final type in ['murmur', 'note', 'thread'])
                          ChoiceChip(
                            label: Text(
                              type == 'murmur'
                                  ? context.uiCopy(zh: '構想', en: 'Idea')
                                  : type == 'note'
                                  ? 'Note'
                                  : context.uiCopy(zh: '看板', en: 'Board'),
                            ),
                            selected: _type == type,
                            onSelected: _busy
                                ? null
                                : (_) => setState(() {
                                    _type = type;
                                    _error = null;
                                    _requiredTier = null;
                                  }),
                          ),
                      ],
                    ),
                  const SizedBox(height: 16),
                  Text(
                    _reviewing
                        ? context.uiCopy(
                            zh: '$label · 公開發佈',
                            en: '$label · Public',
                          )
                        : context.uiCopy(
                            zh: '尚未公開。草稿只保留在此畫面；關閉 App 後不保留。',
                            en: 'Not published. This draft stays in this screen and is lost if the app closes.',
                          ),
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 20),
                  if (_type == 'thread') ...[
                    if (_reviewing)
                      Text(
                        widget.boards
                                    .where(
                                      (b) => b['hosted_board_id'] == _board,
                                    )
                                    .firstOrNull?['title']
                                as String? ??
                            _board ??
                            '',
                      )
                    else
                      DropdownButtonFormField<String>(
                        key: const Key('v3_compose_board_selector'),
                        initialValue: _board,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: context.uiCopy(zh: '選擇看板', en: 'Board'),
                        ),
                        items: widget.boards
                            .where((b) => b['hosted_board_id'] is String)
                            .map(
                              (b) => DropdownMenuItem(
                                value: b['hosted_board_id'] as String,
                                child: Text(
                                  b['title'] as String? ??
                                      b['hosted_board_id'] as String,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            )
                            .toList(),
                        onChanged: _busy
                            ? null
                            : (value) => setState(() {
                                _board = value;
                                _requiredTier = null;
                              }),
                      ),
                    for (final b
                        in widget.boards
                            .where((b) => b['hosted_board_id'] == _board)
                            .take(1))
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          V3BoardRequirements(b).summary(context),
                          key: const Key('v3_compose_board_requirements'),
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                    const SizedBox(height: 18),
                  ],
                  if (_type != 'murmur') ...[
                    if (_reviewing)
                      Text(_title.text, style: theme.textTheme.headlineSmall)
                    else
                      TextField(
                        key: const Key('v3_compose_title'),
                        controller: _title,
                        enabled: !_busy,
                        style: theme.textTheme.titleLarge,
                        decoration: InputDecoration(
                          labelText: context.uiCopy(zh: '標題', en: 'Title'),
                        ),
                      ),
                    const SizedBox(height: 18),
                  ],
                  if (_reviewing)
                    SelectableText(
                      _body.text,
                      style: theme.textTheme.bodyLarge?.copyWith(height: 1.8),
                    )
                  else
                    TextField(
                      key: const Key('v3_compose_content'),
                      controller: _body,
                      enabled: !_busy,
                      minLines: 5,
                      maxLines: 14,
                      style: theme.textTheme.bodyLarge?.copyWith(height: 1.8),
                      decoration: InputDecoration(
                        labelText: context.uiCopy(zh: '內容', en: 'Content'),
                        hintText: _type == 'murmur'
                            ? context.uiCopy(
                                zh: '一個想法、一個觀察，或一個還沒想完的問題。',
                                en: 'A thought, an observation, or a question still taking shape.',
                              )
                            : null,
                      ),
                    ),
                  if (_notice != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(_notice!, style: theme.textTheme.bodyMedium),
                    ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(
                        _error!,
                        key: const Key('v3_compose_error'),
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  const SizedBox(height: 24),
                  FilledButton(
                    key: const Key('v3_compose_submit'),
                    onPressed: _busy ? null : _continue,
                    child: Text(
                      _busy
                          ? context.uiCopy(zh: '處理中…', en: 'Working…')
                          : !widget.service.isAuthenticated
                          ? context.uiCopy(
                              zh: '登入後繼續',
                              en: 'Sign in to continue',
                            )
                          : needsVerification
                          ? context.uiCopy(
                              zh: '完成驗證後繼續',
                              en: 'Verify to continue',
                            )
                          : _reviewing
                          ? context.uiCopy(
                              zh: '確認公開發佈',
                              en: 'Confirm public post',
                            )
                          : context.uiCopy(zh: '預覽貼文', en: 'Review post'),
                    ),
                  ),
                  if (_reviewing)
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => setState(() => _reviewing = false),
                      child: Text(
                        context.uiCopy(zh: '繼續編輯', en: 'Keep editing'),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
