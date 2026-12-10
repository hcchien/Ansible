import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/material.dart';

import '../config/app_environment.dart';
import '../l10n/app_l10n.dart';
import '../l10n/app_localizations.dart';
import '../services/app_view_timeline_client.dart';
import '../services/client_integrity_service.dart';
import '../services/platform_capabilities.dart';
import '../services/v3_relay_client.dart';
import '../services/v3_session_store.dart';
import '../services/v3_thin_client_service.dart';
import '../theme/ansible_design.dart';
import 'v3_verification_widgets.dart';

/// Stateless V3 Thin-Client entry app (ARCHITECTURE_AND_ROADMAP_V3 Phase 1).
///
/// Launches immediately without Rust FFI or Drift SQLite initialization:
///   * Zero-login public timeline & board browsing directly via Core.
///   * On-demand Passkey / hosted sign-in gated by P0 `ClientIntegrityService`.
///   * Plain JSON write API (`POST /api/v3/content`) with Relay `hosted_custody`.
///   * Single official plaza: hides multi-Relay/Host pickers, VC digital
///     wallet UI, 1:1 Messenger, and ActivityPub/Nostr federation controls.
class V3ThinClientApp extends StatefulWidget {
  const V3ThinClientApp({super.key, this.service});

  final V3ThinClientService? service;

  @override
  State<V3ThinClientApp> createState() => _V3ThinClientAppState();
}

class _V3ThinClientAppState extends State<V3ThinClientApp>
    with WidgetsBindingObserver {
  late final V3ThinClientService _service;
  late final bool _ownsService;
  StreamSubscription<Uri>? _links;
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_service.refreshAccount());
    }
  }

  Future<void> _handleLink(Uri uri) async {
    try {
      if (await _service.handleOAuthCallback(uri) && mounted) {
        _messenger.currentState?.showSnackBar(
          const SnackBar(content: Text('驗證資格已更新 / Verification updated')),
        );
      }
    } on V3RelayException catch (error) {
      if (mounted) {
        _messenger.currentState?.showSnackBar(
          SnackBar(content: Text(error.error)),
        );
      }
    } catch (_) {
      if (mounted) {
        _messenger.currentState?.showSnackBar(
          const SnackBar(
            content: Text('無法完成驗證，請重試 / Verification unavailable'),
          ),
        );
      }
    }
  }

  Future<void> _connectLinks() async {
    if (!_ownsService || !PlatformCapabilities.current.appLinks) return;
    final links = AppLinks();
    _links = links.uriLinkStream.listen(
      (uri) => unawaited(_handleLink(uri)),
      onError: (Object _) {},
    );
    final initial = await links.getInitialLink();
    if (mounted && initial != null) await _handleLink(initial);
  }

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
          baseUrl: AppEnvironment.defaultRelayBaseUrl,
        ),
        integrityService: ClientIntegrityService(),
        sessionStore: V3SessionStore(),
      );
      _ownsService = true;
    }
    WidgetsBinding.instance.addObserver(this);
    unawaited(_service.restoreSession());
    unawaited(_connectLinks().catchError((Object _) {}));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _links?.cancel();
    if (_ownsService) {
      _service.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      scaffoldMessengerKey: _messenger,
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
  int _refreshSequence = 0;
  String? _readerDid;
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
    if (!mounted) return;
    final did = widget.service.account?.did;
    if (_readerDid != did) {
      _readerDid = did;
      unawaited(_refresh());
    }
    setState(() {});
  }

  Future<void> _refresh() async {
    final request = ++_refreshSequence;
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final sort = _sort == _V3FeedSort.chronological
          ? 'chronological'
          : 'human_weighted';
      final minTier = _verifiedHumansOnly ? 2 : 0;
      final feedFuture = widget.service.isAuthenticated
          ? widget.service.fetchHomeFeed(sort: sort, minTrustTier: minTier)
          : widget.service.fetchExploreFeed(sort: sort, minTrustTier: minTier);
      final boardsFuture = widget.service.fetchPublicBoards();
      final (page, boards) = await (feedFuture, boardsFuture).wait;
      if (!mounted || request != _refreshSequence) return;
      setState(() {
        _items = page.items;
        _boards = boards;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || request != _refreshSequence) return;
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
        return tier.level == 2;
      }).toList();
    }
    return list;
  }

  Future<void> _openAuthSheet() async {
    final handleController = TextEditingController();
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
                        ? context.uiCopy(
                            zh: '用 Passkey 快速開通（10 秒）',
                            en: 'Passkey Sign Up',
                          )
                        : context.uiCopy(
                            zh: '用 Passkey 登入',
                            en: 'Passkey Sign In',
                          ),
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    context.uiCopy(
                      zh: '支援 FaceID / TouchID 與跨裝置手機掃 QR Code（WebAuthn Hybrid）。採用官方託管代簽（hosted_custody），未來可隨時匯出文章與 did:elix。',
                      en: 'Uses OS Passkey (FaceID / TouchID / Cross-device QR) with hosted_custody and Credible Exit portability.',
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
                  if (errorMessage != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      errorMessage!,
                      key: const Key('v3_auth_error'),
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontSize: 13,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    key: const Key('v3_auth_passkey_button'),
                    icon: const Icon(Icons.fingerprint),
                    onPressed: submitting
                        ? null
                        : () async {
                            setModalState(() {
                              submitting = true;
                              errorMessage = null;
                            });
                            try {
                              if (isRegister) {
                                await widget.service.registerWithPasskey(
                                  handle: handleController.text.trim(),
                                );
                              } else {
                                await widget.service.loginWithPasskey(
                                  handle: handleController.text.trim().isEmpty
                                      ? null
                                      : handleController.text.trim(),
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
                    label: Text(
                      submitting
                          ? context.uiCopy(zh: '驗證中…', en: 'Verifying…')
                          : (isRegister
                                ? context.uiCopy(
                                    zh: '用 Passkey 建立（FaceID / 跨裝置 QR）',
                                    en: 'Create with Passkey (FaceID / QR)',
                                  )
                                : context.uiCopy(
                                    zh: '用 Passkey 登入（FaceID / 跨裝置 QR）',
                                    en: 'Sign in with Passkey (FaceID / QR)',
                                  )),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setModalState(() {
                      isRegister = !isRegister;
                      errorMessage = null;
                    }),
                    child: Text(
                      isRegister
                          ? context.uiCopy(
                              zh: '已有帳號？改用 Passkey 登入',
                              en: 'Already have an account? Sign in',
                            )
                          : context.uiCopy(
                              zh: '建立新帳號',
                              en: 'Create a new account',
                            ),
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
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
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
                            final id =
                                board['hosted_board_id'] as String? ??
                                'general';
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
                      style: const TextStyle(
                        color: Colors.redAccent,
                        fontSize: 13,
                      ),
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
                        if (sheetContext.mounted) {
                          Navigator.of(sheetContext).pop();
                        }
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
                label: Text(
                  'Lv.${account.trustTier.level} · @${account.handle}',
                ),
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
                onSelected: (_) {
                  setState(() => _sort = _V3FeedSort.chronological);
                  unawaited(_refresh());
                },
              ),
              ChoiceChip(
                key: const Key('v3_sort_human_weighted'),
                label: Text(context.uiCopy(zh: '真人熱度', en: 'Human weighted')),
                selected: _sort == _V3FeedSort.humanWeighted,
                onSelected: (_) {
                  setState(() => _sort = _V3FeedSort.humanWeighted);
                  unawaited(_refresh());
                },
              ),
              FilterChip(
                key: const Key('v3_verified_humans_only_filter'),
                label: Text(context.uiCopy(zh: '只看真人', en: 'Humans only')),
                selected: _verifiedHumansOnly,
                onSelected: (v) {
                  setState(() => _verifiedHumansOnly = v);
                  unawaited(_refresh());
                },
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
                final rawDescription = (board['description'] as String? ?? '')
                    .trim();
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
        zh: '一般討論版（Lv.1 防刷）：需 Google / GitHub 匿名去重（不存 Email），閱讀不受限制。',
        en: 'Lv.1 General Board: Google/GitHub anonymous deduplication to post; open to read.',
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
                child: Text(
                  context.uiCopy(zh: '登入 / 建立帳號', en: 'Sign in / Sign up'),
                ),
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
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w600,
                  ),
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
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: AnsibleDesign.inkMuted,
                  ),
                ),
                if (account.verifiedAttributes.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    key: const Key('v3_account_verified_attributes'),
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final attr in account.verifiedAttributes)
                        Chip(
                          label: Text(_formatAttributeLabel(context, attr)),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ],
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
                      zh: '升級匿名認證（Lv.1 OAuth / Lv.2 護照）',
                      en: 'Verify Account (Lv.1 OAuth / Lv.2 Passport)',
                    )
                  : context.uiCopy(
                      zh: '升級為 Lv.2 強驗證真人（護照 NFC）',
                      en: 'Upgrade to Lv.2 (Passport NFC)',
                    ),
            ),
          ),
        const SizedBox(height: 12),
        Card(
          child: ExpansionTile(
            key: const Key('v3_silent_wallet_advanced_tile'),
            title: Text(
              context.uiCopy(
                zh: '進階：本機驗證憑證',
                en: 'Advanced: Local Verification Credentials',
              ),
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            subtitle: Text(
              context.uiCopy(
                zh: '日常使用完全無感；完成護照 NFC 後會在本機安全區靜默保存最小揭露憑證，供未來遷移或外部驗證使用。',
                en: 'Passport NFC saves minimal credentials securely on this device. Export and external presentation are planned for later.',
              ),
              style: const TextStyle(
                fontSize: 12,
                color: AnsibleDesign.inkMuted,
              ),
            ),
            children: [
              FutureBuilder<List<Map<String, dynamic>>>(
                future: widget.service.loadSilentCredentials(),
                builder: (context, snapshot) {
                  final creds = snapshot.data ?? const [];
                  return Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          creds.isEmpty
                              ? context.uiCopy(
                                  zh: '目前尚無本機憑證（完成 Lv.2 護照 NFC 驗證後自動保存）。',
                                  en: 'No local credentials yet (saved automatically after Lv.2 Passport NFC).',
                                )
                              : context.uiCopy(
                                  zh: '已靜默保存 ${creds.length} 張最小揭露 W3C 憑證（零明文個資）。',
                                  en: '${creds.length} minimal-disclosure W3C credentials stored locally.',
                                ),
                          key: const Key('v3_silent_wallet_count_text'),
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ],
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

  static String _formatAttributeLabel(BuildContext context, String attr) {
    switch (attr) {
      case 'twn_citizen':
        return context.uiCopy(zh: '台灣公民（已驗證）', en: 'Taiwan Citizen');
      case 'age_18_plus':
        return context.uiCopy(zh: '已滿 18 歲', en: 'Age 18+');
      default:
        return attr;
    }
  }
}
