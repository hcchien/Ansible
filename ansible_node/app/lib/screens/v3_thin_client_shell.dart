import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/material.dart';

import '../config/app_environment.dart';
import '../l10n/app_l10n.dart';
import '../l10n/app_localizations.dart';
import '../services/app_view_timeline_client.dart';
import '../services/client_integrity_service.dart';
import '../services/v3_relay_client.dart';
import '../services/v3_session_store.dart';
import '../services/v3_thin_client_service.dart';
import '../theme/ansible_design.dart';
import 'v3_verification_widgets.dart';

/// Stateless V3 Thin-Client entry app (ARCHITECTURE_AND_ROADMAP_V3 Phase 1).
///
/// Launches immediately without Rust FFI or Drift SQLite initialization:
///   * Zero-login public timeline & board browsing via AppView Read Plane.
///   * On-demand Passkey / hosted sign-in gated by P0 `ClientIntegrityService`.
///   * Plain JSON write API (`POST /api/v3/ops`) with Relay `hosted_custody`.
///   * Single official plaza: hides multi-Relay/Host pickers, VC digital
///     wallet UI, 1:1 Messenger, and ActivityPub/Nostr federation controls.
class V3ThinClientApp extends StatefulWidget {
  const V3ThinClientApp({
    super.key,
    this.service,
  });

  final V3ThinClientService? service;

  @override
  State<V3ThinClientApp> createState() => _V3ThinClientAppState();
}

class _V3ThinClientAppState extends State<V3ThinClientApp> {
  late final V3ThinClientService _service;
  late final bool _ownsService;

  @override
  void initState() {
    super.initState();
    if (widget.service != null) {
      _service = widget.service!;
      _ownsService = false;
    } else {
      _service = V3ThinClientService(
        relayClient: V3RelayClient(baseUrl: AppEnvironment.defaultRelayBaseUrl),
        appViewClient: AppViewTimelineClient(
          baseUrl: AppEnvironment.effectiveAppViewBaseUrl,
        ),
        integrityService: ClientIntegrityService(),
        sessionStore: V3SessionStore(),
      );
      _ownsService = true;
    }
    _service.restoreSession();
  }

  @override
  void dispose() {
    if (_ownsService) {
      _service.relayClient.close();
      _service.appViewClient.close();
      _service.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Elix',
      debugShowCheckedModeBanner: false,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: AnsibleDesign.paper,
        colorScheme: ColorScheme.fromSeed(seedColor: AnsibleDesign.lavender),
      ),
      home: V3ThinClientShell(service: _service),
    );
  }
}

enum _V3FeedSort { chronological, humanWeighted }

class V3ThinClientShell extends StatefulWidget {
  const V3ThinClientShell({super.key, required this.service});

  final V3ThinClientService service;

  @override
  State<V3ThinClientShell> createState() => _V3ThinClientShellState();
}

class _V3ThinClientShellState extends State<V3ThinClientShell> {
  int _tabIndex = 0;
  _V3FeedSort _sort = _V3FeedSort.chronological;
  bool _verifiedHumansOnly = false;
  bool _loading = true;
  String? _loadError;
  List<AppViewTimelineItem> _items = const [];
  List<Map<String, dynamic>> _boards = const [];

  @override
  void initState() {
    super.initState();
    widget.service.addListener(_onServiceChanged);
    _refresh();
  }

  @override
  void dispose() {
    widget.service.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final feedFuture = widget.service.isAuthenticated
          ? widget.service.fetchHomeFeed()
          : widget.service.fetchExploreFeed();
      final boardsFuture = widget.service.fetchPublicBoards();
      final page = await feedFuture;
      final boards = await boardsFuture;
      if (!mounted) return;
      setState(() {
        _items = page.items;
        _boards = boards;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = error.toString();
        _loading = false;
      });
    }
  }

  List<AppViewTimelineItem> get _visibleItems {
    var list = List<AppViewTimelineItem>.from(_items);
    if (_verifiedHumansOnly) {
      list = list.where((item) {
        final tier = V3TrustTier.fromReputationTier(item.authorReputationTier);
        return tier.level >= 1;
      }).toList();
    }
    int compareRecency(AppViewTimelineItem a, AppViewTimelineItem b) {
      final bTime = b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final aTime = a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bTime.compareTo(aTime);
    }

    if (_sort == _V3FeedSort.humanWeighted) {
      list.sort((a, b) {
        final tierDiff = V3TrustTier.fromReputationTier(b.authorReputationTier)
            .level
            .compareTo(
              V3TrustTier.fromReputationTier(a.authorReputationTier).level,
            );
        if (tierDiff != 0) return tierDiff;
        return compareRecency(a, b);
      });
    } else {
      list.sort(compareRecency);
    }
    return list;
  }

  Future<void> _openAuthSheet() async {
    final handleController = TextEditingController();
    final subjectController = TextEditingController();
    var isRegister = true;
    String? errorMessage;
    var submitting = false;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                20,
                20,
                MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    isRegister
                        ? context.uiCopy(zh: '快速開通帳號（10 秒）', en: 'Quick Sign Up')
                        : context.uiCopy(zh: '登入帳號', en: 'Sign In'),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    context.uiCopy(
                      zh: '採用官方託管簽章（hosted_custody）與無感硬體驗證，免下載皮夾；未來可匯出文章與 did:elix 金鑰。',
                      en: 'Uses hosted_custody with hardware integrity gating; content and did:elix remain portable.',
                    ),
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AnsibleDesign.inkMuted,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (isRegister) ...[
                    TextField(
                      key: const Key('v3_auth_handle_input'),
                      controller: handleController,
                      decoration: InputDecoration(
                        labelText: context.uiCopy(zh: '使用者代稱', en: 'Handle'),
                        hintText: 'alice',
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  TextField(
                    key: const Key('v3_auth_subject_input'),
                    controller: subjectController,
                    decoration: InputDecoration(
                      labelText: context.uiCopy(
                        zh: '電子郵件或 Passkey 識別',
                        en: 'Email or Passkey ID',
                      ),
                    ),
                  ),
                  if (errorMessage != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      errorMessage!,
                      key: const Key('v3_auth_error'),
                      style: const TextStyle(color: Colors.redAccent, fontSize: 13),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('v3_auth_submit_button'),
                    onPressed: submitting
                        ? null
                        : () async {
                            setModalState(() {
                              submitting = true;
                              errorMessage = null;
                            });
                            try {
                              if (isRegister) {
                                await widget.service.registerHostedAccount(
                                  handle: handleController.text.trim(),
                                  authMethod: 'email',
                                  authSubject: subjectController.text.trim(),
                                );
                              } else {
                                await widget.service.loginHostedAccount(
                                  authMethod: 'email',
                                  authSubject: subjectController.text.trim(),
                                );
                              }
                              if (sheetContext.mounted) {
                                Navigator.of(sheetContext).pop();
                              }
                              await _refresh();
                            } catch (error) {
                              setModalState(() {
                                errorMessage = error.toString();
                                submitting = false;
                              });
                            }
                          },
                    child: Text(
                      submitting
                          ? context.uiCopy(zh: '驗證中…', en: 'Verifying…')
                          : (isRegister
                              ? context.uiCopy(zh: '建立帳號', en: 'Create account')
                              : context.uiCopy(zh: '登入', en: 'Sign in')),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setModalState(() => isRegister = !isRegister),
                    child: Text(
                      isRegister
                          ? context.uiCopy(zh: '已有帳號？改用登入', en: 'Already have an account? Sign in')
                          : context.uiCopy(zh: '建立新帳號', en: 'Create a new account'),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openComposer() async {
    if (!widget.service.isAuthenticated) {
      await _openAuthSheet();
      if (!widget.service.isAuthenticated) return;
    }

    final titleController = TextEditingController();
    final contentController = TextEditingController();
    String selectedBoardId = _boards.isNotEmpty
        ? (_boards.first['hosted_board_id'] as String? ?? 'general')
        : 'general';
    String? errorMessage;

    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                20,
                20,
                MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    context.uiCopy(zh: '發表新討論', en: 'New Thread'),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                  if (_boards.length > 1) ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      key: const Key('v3_compose_board_selector'),
                      initialValue: selectedBoardId,
                      decoration: InputDecoration(
                        labelText: context.uiCopy(zh: '選擇看板', en: 'Board'),
                      ),
                      items: _boards
                          .map((board) {
                            final id = board['hosted_board_id'] as String? ?? 'general';
                            final label =
                                board['title'] as String? ??
                                context.uiCopy(zh: '看板', en: 'Board');
                            return DropdownMenuItem<String>(
                              value: id,
                              child: Text(label),
                            );
                          })
                          .toList(growable: false),
                      onChanged: (value) {
                        if (value != null) {
                          setModalState(() => selectedBoardId = value);
                        }
                      },
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('v3_compose_title'),
                    controller: titleController,
                    decoration: InputDecoration(
                      labelText: context.uiCopy(zh: '標題', en: 'Title'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('v3_compose_content'),
                    controller: contentController,
                    maxLines: 4,
                    decoration: InputDecoration(
                      labelText: context.uiCopy(zh: '內容', en: 'Content'),
                    ),
                  ),
                  if (errorMessage != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      errorMessage!,
                      key: const Key('v3_compose_error'),
                      style: const TextStyle(color: Colors.redAccent, fontSize: 13),
                    ),
                  ],
                  const SizedBox(height: 14),
                  FilledButton(
                    key: const Key('v3_compose_submit'),
                    onPressed: () async {
                      try {
                        await widget.service.createThread(
                          boardId: selectedBoardId,
                          title: titleController.text.trim(),
                          content: contentController.text.trim(),
                        );
                        if (sheetContext.mounted) Navigator.of(sheetContext).pop();
                        await _refresh();
                      } on V3RelayException catch (error) {
                        setModalState(() {
                          errorMessage = error.isPostingTierBlocked
                              ? context.uiCopy(
                                  zh: '此看板需要 Lv.${error.requiredTrustTier ?? 1} 真人驗證（目前為 Lv.${error.currentTrustTier ?? 0}）。',
                                  en: 'This board requires Lv.${error.requiredTrustTier ?? 1} verification (current: Lv.${error.currentTrustTier ?? 0}).',
                                )
                              : error.toString();
                        });
                      } catch (error) {
                        setModalState(() => errorMessage = error.toString());
                      }
                    },
                    child: Text(context.uiCopy(zh: '發佈', en: 'Publish')),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.service.account;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Elix'),
        actions: [
          if (account == null)
            TextButton(
              key: const Key('v3_signin_button'),
              onPressed: _openAuthSheet,
              child: Text(context.uiCopy(zh: '登入 / 註冊', en: 'Sign in')),
            )
          else
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Chip(
                key: const Key('v3_trust_tier_chip'),
                label: Text('Lv.${account.trustTier.level} · @${account.handle}'),
              ),
            ),
        ],
      ),
      body: _buildBody(context, account),
      floatingActionButton: FloatingActionButton(
        key: const Key('v3_compose_fab'),
        onPressed: _openComposer,
        child: const Icon(Icons.edit_outlined),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tabIndex,
        onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.home_outlined),
            label: context.uiCopy(zh: '廣場', en: 'Feed'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.forum_outlined),
            label: context.uiCopy(zh: '看板', en: 'Boards'),
          ),
          NavigationDestination(
            icon: const Icon(Icons.person_outline),
            label: context.uiCopy(zh: '帳號', en: 'Account'),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context, V3AccountState? account) {
    if (_tabIndex == 1) {
      return _buildBoardsTab(context);
    }
    if (_tabIndex == 2) {
      return _buildAccountTab(context, account);
    }
    return _buildFeedTab(context);
  }

  Widget _buildFeedTab(BuildContext context) {
    final items = _visibleItems;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ChoiceChip(
                key: const Key('v3_sort_chronological'),
                label: Text(context.uiCopy(zh: '純時間序', en: 'Latest')),
                selected: _sort == _V3FeedSort.chronological,
                onSelected: (_) => setState(() => _sort = _V3FeedSort.chronological),
              ),
              ChoiceChip(
                key: const Key('v3_sort_human_weighted'),
                label: Text(context.uiCopy(zh: '真人熱度', en: 'Human weighted')),
                selected: _sort == _V3FeedSort.humanWeighted,
                onSelected: (_) => setState(() => _sort = _V3FeedSort.humanWeighted),
              ),
              FilterChip(
                key: const Key('v3_verified_humans_only_filter'),
                label: Text(context.uiCopy(zh: '只看真人', en: 'Humans only')),
                selected: _verifiedHumansOnly,
                onSelected: (v) => setState(() => _verifiedHumansOnly = v),
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _loadError != null
                    ? Center(child: Text(_loadError!))
                    : items.isEmpty
                        ? Center(
                            child: Text(
                              context.uiCopy(
                                zh: '目前尚無公開討論內容',
                                en: 'No public posts yet',
                              ),
                            ),
                          )
                        : ListView.separated(
                            itemCount: items.length,
                            separatorBuilder: (_, _) => const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final item = items[index];
                              final tier = V3TrustTier.fromReputationTier(
                                item.authorReputationTier,
                              );
                              final title =
                                  (item.payload['title'] as String?) ??
                                  item.authorHandle ??
                                  item.entityType;
                              final body =
                                  (item.payload['content'] as String?) ??
                                  (item.payload['text'] as String?) ??
                                  '';
                              return ListTile(
                                title: Text(title),
                                subtitle: body.isNotEmpty ? Text(body) : null,
                                trailing: V3HumanBadge(tier: tier),
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => V3ThreadDetailScreen(
                                        service: widget.service,
                                        thread: item,
                                      ),
                                    ),
                                  );
                                },
                              );
                            },
                          ),
          ),
        ),
      ],
    );
  }

  Widget _buildBoardsTab(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    return Column(
      children: [
        if (widget.service.isAuthenticated)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: Align(
              alignment: Alignment.centerRight,
              child: FilledButton.tonalIcon(
                key: const Key('v3_create_board_button'),
                onPressed: () async {
                  final created = await showV3CreateBoardDialog(
                    context: context,
                    service: widget.service,
                  );
                  if (created == true) await _refresh();
                },
                icon: const Icon(Icons.add),
                label: Text(context.uiCopy(zh: '建立看板', en: 'New Board')),
              ),
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: ListView.separated(
              itemCount: _boards.length,
              separatorBuilder: (_, _) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final board = _boards[index];
                final minTier = _effectiveBoardMinTier(board);
                final boardId = board['hosted_board_id'] as String? ?? '';
                final boardTitle =
                    board['title'] as String? ??
                    context.uiCopy(zh: '看板', en: 'Board');
                final rawDescription = (board['description'] as String? ?? '').trim();
                final gateSummary = _boardGateSummary(context, minTier);
                final subtitleText = rawDescription.isNotEmpty
                    ? '$rawDescription\n$gateSummary'
                    : gateSummary;
                return ListTile(
                  title: Text(boardTitle),
                  subtitle: Text(subtitleText),
                  isThreeLine: rawDescription.isNotEmpty,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      V3HumanBadge(tier: minTier),
                      IconButton(
                        key: Key('v3_board_audit_log_$boardId'),
                        tooltip: context.uiCopy(
                          zh: '公開版主日誌',
                          en: 'Public Audit Log',
                        ),
                        icon: const Icon(Icons.fact_check_outlined, size: 20),
                        onPressed: () => showV3BoardAuditLogSheet(
                          context: context,
                          service: widget.service,
                          boardId: boardId,
                          boardTitle: boardTitle,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  static V3TrustTier _effectiveBoardMinTier(Map<String, dynamic> board) {
    final policy = board['posting_policy'] as Map?;
    final minPostTier = policy?['min_post_tier'] as String?;
    if (minPostTier != null && minPostTier.isNotEmpty) {
      return V3TrustTier.fromReputationTier(minPostTier);
    }
    // Map legacy V2 credential-gated boards (e.g. NationalityCredential) onto
    // V3's Lv.2 Strong Verification Human tier without exposing VC jargon.
    final accessPolicy = board['access_policy'] as Map?;
    final postRule = accessPolicy?['post'] as Map?;
    final requirement = postRule?['requirement'] as String?;
    if (requirement != null &&
        requirement.isNotEmpty &&
        requirement != 'public' &&
        requirement != 'posting_policy' &&
        requirement != 'board_moderator') {
      return V3TrustTier.lv2StrongHuman;
    }
    return V3TrustTier.lv0Guest;
  }

  static String _boardGateSummary(BuildContext context, V3TrustTier tier) {
    return switch (tier) {
      V3TrustTier.lv2StrongHuman => context.uiCopy(
        zh: '強驗證真人專區（Lv.2）：需護照 NFC 匿名去重（不存個資），閱讀不受限制。',
        en: 'Lv.2 Strong Human Board: passport NFC anonymous check to post; open to read.',
      ),
      V3TrustTier.lv1SmsHuman => context.uiCopy(
        zh: '一般真人版（Lv.1）：需 20 秒簡訊匿名去重（不存門號），閱讀不受限制。',
        en: 'Lv.1 Human Board: 20s SMS anonymous check to post; open to read.',
      ),
      V3TrustTier.lv0Guest => context.uiCopy(
        zh: '完全開放看板（Lv.0）：零門檻閱讀，登入即可發言。',
        en: 'Open Board (Lv.0): open to read, sign in to post.',
      ),
    };
  }

  Widget _buildAccountTab(BuildContext context, V3AccountState? account) {
    if (account == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.uiCopy(
                  zh: '目前為零門檻瀏覽模式，登入後即可參與互動與發文。',
                  en: 'You are browsing without an account. Sign in to participate.',
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _openAuthSheet,
                child: Text(context.uiCopy(zh: '登入 / 建立帳號', en: 'Sign in / Sign up')),
              ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          key: const Key('v3_account_status_card'),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '@${account.handle}',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  account.did,
                  style: const TextStyle(
                    fontFamily: AnsibleDesign.mono,
                    fontSize: 12,
                    color: AnsibleDesign.inkMuted,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '${context.uiCopy(zh: '信任等級', en: 'Trust Tier')}: ${account.trustTier.label()}',
                  key: const Key('v3_account_trust_tier_label'),
                ),
                const SizedBox(height: 4),
                Text(
                  '${context.uiCopy(zh: '金鑰託管模式', en: 'Custody Class')}: ${account.custodyClass}',
                  key: const Key('v3_account_custody_class_label'),
                  style: const TextStyle(fontSize: 12.5, color: AnsibleDesign.inkMuted),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (account.trustTier.level < 2)
          FilledButton.icon(
            key: const Key('v3_upgrade_human_button'),
            onPressed: () async {
              final ok = await showV3HumanVerificationWizard(
                context: context,
                service: widget.service,
                initialTier: account.trustTier.level == 0 ? 1 : 2,
              );
              if (ok == true) await _refresh();
            },
            icon: const Icon(Icons.verified_user_outlined),
            label: Text(
              account.trustTier.level == 0
                  ? context.uiCopy(
                      zh: '升級匿名真人認證（Lv.1 / Lv.2）',
                      en: 'Verify Human Status (Lv.1 / Lv.2)',
                    )
                  : context.uiCopy(
                      zh: '升級為 Lv.2 強驗證真人（護照 NFC）',
                      en: 'Upgrade to Lv.2 (Passport NFC)',
                    ),
            ),
          ),
        const SizedBox(height: 12),
        OutlinedButton(
          key: const Key('v3_logout_button'),
          onPressed: widget.service.logout,
          child: Text(context.uiCopy(zh: '登出', en: 'Sign out')),
        ),
      ],
    );
  }
}
