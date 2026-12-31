import 'dart:async';

import 'package:flutter/foundation.dart' show kDebugMode;

import 'community_witness_preview.dart';
import 'community_verification.dart';
import 'legacy_claim_screen.dart';

import 'package:app_links/app_links.dart';
import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/material.dart';
import 'package:passkeys/exceptions.dart' as passkeys;

import '../config/app_environment.dart';
import '../l10n/app_l10n.dart';
import '../l10n/app_localizations.dart';
import '../services/app_view_timeline_client.dart';
import '../services/client_integrity_service.dart';
import '../services/platform_capabilities.dart';
import '../services/v3_relay_client.dart';
import '../services/v3_session_store.dart';
import '../services/v3_thin_client_service.dart';
import '../services/v3_notifications.dart';
import 'v3_notifications_screen.dart';
import '../theme/ansible_design.dart';
import 'v3_verification_widgets.dart';
import 'v3_discard_draft.dart';
import 'v3_public_composer.dart';
import 'v3_editorial_widgets.dart';
import 'v3_terms_gate.dart';
import 'v3_safety_screen.dart';
import 'consensus_screen.dart';
import 'deliberation_highlights.dart';

import '../services/featured_consensus.dart';

String _v3PasskeyErrorMessage(BuildContext context, Object error) {
  if (error is V3RelayException && error.error == 'invalid_handle') {
    return context.uiCopy(
      zh: '代稱須為 3 至 63 個英文字母或數字，中間可用 .、_ 或 -。已有帳號請切換到登入。',
      en: 'Use 3–63 letters or digits. Dots, underscores and hyphens are allowed between them. Already registered? Switch to sign in.',
    );
  }
  if (error is passkeys.PasskeyAuthCancelledException) {
    return context.uiCopy(
      zh: 'Passkey 驗證未完成，可能已取消或沒有可用的 Passkey。請重試，並在系統視窗選擇原本帳號的 Passkey。',
      en: 'Passkey verification did not complete. It may have been cancelled or no passkey was available. Try again and select the passkey for your existing account.',
    );
  }
  if (error is passkeys.NoCredentialsAvailableException) {
    return context.uiCopy(
      zh: '找不到這個帳號的 Passkey。請確認已啟用原本儲存 Passkey 的密碼管理工具，或選擇其他裝置登入。',
      en: 'No passkey was found for this account. Enable the password manager where you saved it, or choose another device to sign in.',
    );
  }
  if (error is passkeys.TimeoutException) {
    return context.uiCopy(
      zh: 'Passkey 驗證逾時，請重試並完成系統驗證。',
      en: 'Passkey verification timed out. Try again and complete the system prompt.',
    );
  }
  if (error is passkeys.AuthenticatorException) {
    return context.uiCopy(
      zh: '無法完成系統 Passkey 驗證。請確認裝置與密碼管理工具設定後重試。',
      en: 'System passkey verification could not complete. Check your device and password manager settings, then try again.',
    );
  }
  return error.toString();
}

/// Stateless V3 Thin-Client entry app (ARCHITECTURE_AND_ROADMAP_V3 Phase 1).
///
/// Launches immediately without Rust FFI or Drift SQLite initialization:
///   * Zero-login public timeline & board browsing directly via Core.
///   * On-demand Passkey / hosted sign-in gated by P0 `ClientIntegrityService`.
///   * Plain JSON write API (`POST /api/v3/content`) with Relay `hosted_custody`.
///   * Single official plaza: hides multi-Relay/Host pickers, VC digital
///     wallet UI, 1:1 Messenger, and ActivityPub/Nostr federation controls.
class V3ThinClientApp extends StatefulWidget {
  const V3ThinClientApp({super.key, this.service, this.locale});

  final Locale? locale;

  final V3ThinClientService? service;

  @override
  State<V3ThinClientApp> createState() => _V3ThinClientAppState();
}

class _V3ThinClientAppState extends State<V3ThinClientApp>
    with WidgetsBindingObserver {
  late final V3ThinClientService _service;
  late final bool _ownsService;
  StreamSubscription<Uri>? _links;
  final _home = GlobalKey<_V3ThinClientShellState>();
  final _consensusNavigator = GlobalKey<NavigatorState>();
  final _messenger = GlobalKey<ScaffoldMessengerState>();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_service.refreshAccount());
      unawaited(_service.reloadSubscriptions());
      unawaited(_service.safety.flush());
    }
  }

  bool _verifyingLink = false;

  Future<void> _verifyFromLink(int tier) async {
    if (_verifyingLink) return;
    _verifyingLink = true;
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      final did = _service.account?.did;
      if (did == null) {
        _messenger.currentState?.showSnackBar(
          const SnackBar(
            content: Text(
              '請先登入同一帳號再掃碼 / Sign in with the same account and scan again',
            ),
          ),
        );
        return;
      }
      final nav = _consensusNavigator.currentState?.overlay?.context;
      if (nav == null ||
          !nav.mounted ||
          !mounted ||
          _service.account?.did != did) {
        return;
      }
      final proceed = await showDialog<bool>(
        context: nav,
        builder: (ctx) => AlertDialog(
          title: Text(ctx.uiCopy(zh: '驗證目前帳號？', en: 'Verify this account?')),
          content: Text(
            ctx.uiCopy(
              zh: '請確認與原裝置使用相同帳號。這裡只進行 Lv.$tier 驗證。完成後請回原裝置確認內容並發布。',
              en: 'Use the same account as your original device. This only verifies Lv.$tier. Return to the original device to review and publish.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.uiCopy(zh: '返回', en: 'Back')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ctx.uiCopy(zh: '繼續驗證', en: 'Verify')),
            ),
          ],
        ),
      );
      if (proceed != true || !nav.mounted || _service.account?.did != did) {
        return;
      }
      await showV3HumanVerificationWizard(
        context: nav,
        service: _service,
        initialTier: tier,
        fixedTier: true,
      );
    } finally {
      _verifyingLink = false;
    }
  }

  Future<void> _handleLink(Uri uri) async {
    if (uri.toString() == 'elix://claim-v2') {
      if (_verifyingLink) return;
      _verifyingLink = true;
      try {
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted) return;
        final owner = _service.account?.did;
        if (owner == null) {
          _messenger.currentState?.showSnackBar(const SnackBar(
            content: Text('請先登入 V3 帳號再掃碼 / Sign in to V3 and scan again'),
          ));
          return;
        }
        await _consensusNavigator.currentState?.push(MaterialPageRoute(
          builder: (_) => LegacyClaimScreen(service: _service, owner: owner),
        ));
      } finally {
        _verifyingLink = false;
      }
      return;
    }
    final parts = uri.pathSegments;
    if (isPublicDeliberationLink(uri)) {
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) {
        _consensusNavigator.currentState?.push(
          MaterialPageRoute(
            builder: (_) => ConsensusScreen(
              service: _service,
              board: publicScope,
              navigation: _home.currentState?._consensusNavigation,
              topic: parts.length == 2 ? parts.last : null,
            ),
          ),
        );
      }
      return;
    }
    if (AppEnvironment.showDiscussionPilots &&
        uri.scheme == 'https' &&
        ['elix.cool', 'www.elix.cool', 'forum.elix.cool'].contains(uri.host) &&
        parts.length == 4 &&
        parts[0] == 'boards' &&
        parts[2] == 'deliberations') {
      final allowed = await _service.relayClient.discussionPilots();
      if (!mounted ||
          !allowed.any((b) => b['consensus'] == true && b['id'] == parts[1])) {
        return;
      }
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) {
        _consensusNavigator.currentState?.push(
          MaterialPageRoute(
            builder: (_) => ConsensusScreen(
              service: _service,
              board: parts[1],
              topic: parts[3],
            ),
          ),
        );
      }
      return;
    }
    try {
      if (uri.scheme == 'elix' && uri.host == 'verify-account') {
        final tier = verificationLinkTier(uri);
        if (tier != null) await _verifyFromLink(tier);
        return;
      }
      if (await _service.handleOAuthCallback(uri) && mounted) {
        _messenger.currentState?.showSnackBar(
          const SnackBar(content: Text('驗證資格已更新 / Verification updated')),
        );
      }
    } on V3RelayException catch (error) {
      if (mounted) {
        _messenger.currentState?.showSnackBar(
          SnackBar(content: Text(v3VerificationErrorMessage(context, error))),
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
    unawaited(_initializeSessionAndLinks());
  }

  Future<void> _initializeSessionAndLinks() async {
    await _service.restoreSession();
    if (mounted) await _connectLinks().catchError((Object _) {});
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
      navigatorKey: _consensusNavigator,
      scaffoldMessengerKey: _messenger,
      title: 'Elix',
      locale: widget.locale,
      debugShowCheckedModeBanner: false,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: v3EditorialTheme(Brightness.light),
      darkTheme: v3EditorialTheme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: V3ThinClientShell(key: _home, service: _service),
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

class _V3ThinClientShellState extends State<V3ThinClientShell>
    with WidgetsBindingObserver {
  late final V3Notifications _notifications;
  int _tabIndex = 0;
  int _refreshSequence = 0;
  int? _nextCursor;
  bool _hasMore = false;
  bool _loadingMore = false;
  String _query = '';
  String _personalType = 'all';
  Map<String, dynamic>? _activeBoard;
  final _searchController = TextEditingController();
  String? _readerDid;
  int _privateHomeRevision = 0;
  _V3FeedSort _sort = _V3FeedSort.chronological;
  bool _verifiedHumansOnly = false;
  bool _loading = true;
  String? _loadError;
  List<AppViewTimelineItem> _items = const [];
  List<Map<String, dynamic>> _boards = const [];
  List<Map<String, dynamic>> _pilots = const [];
  Map<String, dynamic> _featuredDirectory = const {};
  bool _highlightsReady = false;

  @override
  void initState() {
    super.initState();
    _notifications = V3Notifications(widget.service)
      ..addListener(_notificationChanged);
    WidgetsBinding.instance.addObserver(this);
    widget.service.addListener(_onServiceChanged);
    _refresh();
  }

  Map<String, dynamic> _highlights = const {};
  bool get _showHighlights =>
      _activeBoard == null &&
      (_tabIndex == 0 || (_tabIndex == 2 && _query.isEmpty));

  Future<void> _refreshHighlights(int request) async {
    Map<String, dynamic> next;
    try {
      next = await widget.service.relayClient.consensus(
        '/api/v3/deliberations/highlights',
      );
    } catch (_) {
      // A missing or unavailable directory must not block the timeline.
      next = const {};
    }
    if (mounted && request == _refreshSequence) {
      setState(() {
        _highlights = next;
        _highlightsReady = true;
      });
    }
  }

  int _pilotRequest = 0;
  Future<void> _refreshPilots() async {
    final request = ++_pilotRequest;
    final boards = AppEnvironment.showDiscussionPilots
        ? await widget.service.relayClient.discussionPilots()
        : const <Map<String, dynamic>>[];
    if (!mounted || request != _pilotRequest) return;
    setState(() {
      _pilots = boards;
      _featuredDirectory = const {};
    });
    if (_activeBoard != null || _tabIndex != 0) return;
    try {
      // Public-only read; independent from home feed or session credentials.
      final directory = await widget.service.relayClient.consensus(
        '/api/v3/deliberations/featured',
        method: 'GET',
      );
      if (mounted && request == _pilotRequest) {
        setState(() => _featuredDirectory = directory);
      }
    } catch (_) {
      // The feed remains usable; the directory entry still works.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _notifications.removeListener(_notificationChanged);
    _notifications.dispose();
    _searchController.dispose();
    widget.service.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _notificationChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _refreshPilots();
    _notifications.setPollingEnabled(state == AppLifecycleState.resumed);
  }

  Future<void> _openAuthor(
    BuildContext context,
    String did,
    String? handle,
  ) async {
    final service = widget.service;
    if (service.isAuthorBlocked(did)) return;
    final owner = service.account?.did;
    try {
      // A verified V2 link changes the public byline, never the viewer.
      did = await service.relayClient.profileDid(did).catchError((Object _) => did);
      if (!mounted || service.isAuthorBlocked(did) || owner != service.account?.did) return;
      final page = await service.appViewClient.fetch(
        viewerDid: owner,
        dids: [did],
      );
      if (!context.mounted || !mounted || owner != service.account?.did) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (profileContext) => V3PublicProfile(
            service: service,
            did: did,
            handle: handle,
            posts: page.items.where((item) => item.authorDid == did).toList(),
            onOpen: (post) => Navigator.push(
              profileContext,
              MaterialPageRoute(
                builder: (_) =>
                    V3ThreadDetailScreen(service: service, thread: post),
              ),
            ),
          ),
        ),
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.uiCopy(zh: '無法載入個人檔案', en: 'Could not load profile'),
            ),
          ),
        );
      }
    }
  }

  Future<void> _openNotifications() async {
    unawaited(_notifications.refresh());
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (notificationContext) => V3NotificationsScreen(
          notifications: _notifications,
          onOpen: (item) async {
            if (item['targetType'] == 'profile') {
              await _openAuthor(
                notificationContext,
                item['targetId'] as String,
                item['actorDid'] == item['targetId']
                    ? item['actorHandle'] as String?
                    : null,
              );
              return;
            }
            final row = await widget.service.relayClient.fetchContent(
              entityType: item['targetType'] as String,
              entityId: item['targetId'] as String,
            );
            if (!notificationContext.mounted) return;
            final post = AppViewTimelineItem(
              entityType: row['entity_type'] as String,
              entityId: row['entity_id'] as String,
              authorDid: row['author_did'] as String,
              payload: Map<String, dynamic>.from(row['payload'] as Map),
              authorHandle: row['author_handle'] as String?,
              boardId: row['board_id'] as String?,
              threadId: row['thread_id'] as String?,
              visibility: row['visibility'] as String?,
              createdAt: DateTime.tryParse(row['created_at'] as String? ?? ''),
              authorReputationTier: row['reputation_tier'] as String?,
              signatureVerified: row['sig_verified'] == true,
              revision: row['revision'] as int?,
              publicationId: row['publication_id'] as String?,
            );
            await Navigator.push(
              notificationContext,
              MaterialPageRoute(
                builder: (_) =>
                    V3ThreadDetailScreen(service: widget.service, thread: post),
              ),
            );
          },
        ),
      ),
    );
  }

  void _onServiceChanged() {
    if (!mounted) return;
    final did = widget.service.account?.did;
    final changed = _privateHomeRevision != widget.service.privateHomeRevision;
    _privateHomeRevision = widget.service.privateHomeRevision;
    if (_readerDid != did ||
        (changed && _tabIndex == 0 && _activeBoard == null)) {
      _items = [];
      _nextCursor = null;
      _readerDid = did;
      unawaited(_refresh());
    }
    setState(() {});
  }

  Future<AppViewTimelinePage> _loadPage({int? cursor}) {
    final sort = _sort == _V3FeedSort.chronological
        ? 'chronological'
        : 'human_weighted';
    final minTier = _verifiedHumansOnly ? 2 : 0;
    if (_tabIndex == 1) {
      return _activeBoard == null
          ? Future.value(const AppViewTimelinePage(items: []))
          : widget.service.fetchBoardFeed(
              boardId: _activeBoard!['hosted_board_id'] as String,
              cursor: cursor,
              sort: sort,
              minTrustTier: minTier,
            );
    }
    if (_tabIndex == 3) {
      final did = widget.service.account?.did;
      return did == null
          ? Future.value(const AppViewTimelinePage(items: []))
          : widget.service.appViewClient.fetch(
              dids: [did],
              cursor: cursor,
              includeEngagement: false,
            );
    }
    if (_tabIndex == 2 && _query.isNotEmpty) {
      return widget.service.search(query: _query);
    }
    if (_tabIndex == 2) {
      return widget.service.fetchExploreFeed(
        cursor: cursor,
        sort: sort,
        minTrustTier: minTier,
      );
    }
    return widget.service.fetchHomeFeed(
      cursor: cursor,
      sort: sort,
      minTrustTier: minTier,
    );
  }

  ConsensusNavigation get _consensusNavigation => (
    selected: _tabIndex,
    select: (index) {
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      _selectTab(index, resetBoard: true);
    },
    compose: () {
      if (!mounted) return;
      Navigator.of(context).popUntil((route) => route.isFirst);
      _openComposer();
    },
  );

  void _selectTab(int index, {bool resetBoard = false}) {
    if (_tabIndex == index && (!resetBoard || _activeBoard == null)) return;
    setState(() {
      _tabIndex = index;
      _activeBoard = null;
      _items = [];
      _loadError = null;
    });
    _refresh();
  }

  Future<void> _refresh() async {
    if (_tabIndex == 0) unawaited(_refreshPilots());
    unawaited(widget.service.safety.flush());
    unawaited(widget.service.reloadSubscriptions());
    final request = ++_refreshSequence;
    setState(() {
      _highlightsReady = false;
      _loading = true;
      _loadingMore = false;
      _loadError = null;
      _hasMore = false;
    });
    if (_showHighlights) unawaited(_refreshHighlights(request));
    try {
      unawaited(_refreshBoards(request));
      final page = await _loadPage();
      if (!mounted || request != _refreshSequence) return;
      setState(() {
        _items = page.items;
        _loading = false;
        _nextCursor = page.nextCursor;
        _hasMore = page.hasMore && page.nextCursor != null;
      });
      unawaited(_hydrateEngagement(page.items, request));
    } catch (_) {
      if (!mounted || request != _refreshSequence) return;
      setState(() {
        _loadError = 'unavailable';
        _loading = false;
      });
    }
  }

  Future<void> _refreshBoards(int request) async {
    try {
      final boards = await widget.service.fetchPublicBoards();
      if (!mounted || request != _refreshSequence) return;
      setState(() => _boards = boards);
    } catch (_) {
      /* Ancillary metadata never hides a readable feed. */
    }
  }

  Future<void> _hydrateEngagement(
    List<AppViewTimelineItem> items,
    int request,
  ) async {
    try {
      final hydrated = await widget.service.fetchEngagement(items);
      if (!mounted || request != _refreshSequence) return;
      final byId = {
        for (final i in hydrated) '${i.entityType}:${i.entityId}': i,
      };
      setState(
        () => _items = _items
            .map((i) => byId['${i.entityType}:${i.entityId}'] ?? i)
            .toList(),
      );
    } catch (_) {
      /* Keep unknown counts and content; pull-to-refresh retries. */
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore || _loading) return;
    final request = _refreshSequence;
    final cursor = _nextCursor;
    setState(() => _loadingMore = true);
    try {
      final page = await _loadPage(cursor: cursor);
      if (!mounted || request != _refreshSequence) return;
      setState(() {
        final seen = _items.map((i) => '${i.entityType}:${i.entityId}').toSet();
        _items = [
          ..._items,
          ...page.items.where((i) => seen.add('${i.entityType}:${i.entityId}')),
        ];
        _nextCursor = page.nextCursor;
        _hasMore =
            page.hasMore &&
            page.nextCursor != null &&
            page.nextCursor != cursor;
      });
      unawaited(_hydrateEngagement(page.items, request));
    } catch (_) {
      if (mounted && request == _refreshSequence) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.uiCopy(
                zh: '無法載入更多內容，請重試。',
                en: 'Could not load more. Please retry.',
              ),
            ),
          ),
        );
      }
    } finally {
      if (mounted && request == _refreshSequence) {
        setState(() => _loadingMore = false);
      }
    }
  }

  List<AppViewTimelineItem> get _visibleItems {
    var list = _items
        .where((item) => !widget.service.isAuthorBlocked(item.authorDid))
        .toList();
    // Home, Explore and Boards already enforce the requested trust tier on
    // Core. Do not drop returned rows by interpreting a legacy display label.
    // Text search does not yet apply a minimum tier on the server.
    if (_verifiedHumansOnly && _tabIndex == 2 && _query.isNotEmpty) {
      list = list.where((item) {
        final tier = V3TrustTier.fromReputationTier(item.authorReputationTier);
        return tier.level == 2;
      }).toList();
    }
    if (_tabIndex == 3) {
      list = list
          .where(
            (i) =>
                i.authorDid == widget.service.account?.did &&
                (_personalType == 'all' || i.entityType == _personalType),
          )
          .toList();
    }
    return list;
  }

  Future<void> _openAuthSheet() async {
    if (!await ensureV3Terms(context, beforeAuth: true) || !mounted) return;
    final testSite = Uri.parse(widget.service.relayClient.baseUrl).host ==
        'relay-dev.elix.cool';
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
            return SingleChildScrollView(
              child: Padding(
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
                              zh: testSite ? '建立開發站測試帳號' : '建立你的 Elix 帳號',
                              en: testSite ? 'Create a test account' : 'Passkey Sign Up',
                            )
                          : context.uiCopy(
                              zh: testSite ? '登入開發站測試帳號' : '用 Passkey 登入',
                              en: testSite ? 'Sign in to the test site' : 'Passkey Sign In',
                            ),
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      testSite
                          ? context.uiCopy(
                              zh: '開發站 dev.elix.cool｜僅限測試帳號。正式站的 Passkey 請到 elix.cool 使用。首次測試請另建帳號，保留原本的 Passkey。',
                              en: 'Test site dev.elix.cool uses separate accounts. Use your existing passkey at elix.cool. For your first test, create a test account and keep your original passkey.',
                            )
                          : context.uiCopy(
                              zh: '使用 Face ID、Touch ID 或其他裝置的 Passkey 登入。帳號由伺服器代管，你的 Passkey 控制登入；不同裝置可登入同一個帳號。',
                              en: 'Sign in with Face ID, Touch ID, or a passkey from another device. This is a server-managed account controlled by your passkey; you can use the same account across devices.',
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
                                  // The registration field is hidden in sign-in
                                  // mode; it must not filter the account picker.
                                  await widget.service.loginWithPasskey();
                                }
                                if (sheetContext.mounted) {
                                  Navigator.of(sheetContext).pop();
                                }
                                await _refresh();
                              } catch (error) {
                                if (!sheetContext.mounted) return;
                                setModalState(() {
                                  errorMessage = _v3PasskeyErrorMessage(
                                    context,
                                    error,
                                  );
                                  submitting = false;
                                });
                              }
                            },
                      label: Text(
                        submitting
                            ? context.uiCopy(zh: '驗證中…', en: 'Verifying…')
                            : (isRegister
                                  ? context.uiCopy(
                                      zh: '使用 Passkey 建立帳號',
                                      en: 'Create with Passkey (FaceID / QR)',
                                    )
                                  : context.uiCopy(
                                      zh: '使用 Passkey 登入',
                                      en: 'Sign in with Passkey (FaceID / QR)',
                                    )),
                      ),
                    ),
                    TextButton(
                      key: const Key('v3_auth_mode_button'),
                      onPressed: submitting
                          ? null
                          : () => setModalState(() {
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
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _openComposer() async {
    if (!mounted) return;
    final published = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => Scaffold(
          body: V3PublicComposer(
            service: widget.service,
            boards: _boards,
            initialType: _activeBoard == null ? 'murmur' : 'thread',
            initialBoardId: _activeBoard?['hosted_board_id'] as String?,
            onRequireSignIn: _openAuthSheet,
          ),
        ),
      ),
    );
    if (mounted && published == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.uiCopy(zh: '已公開發佈。', en: 'Your post is published.'),
          ),
        ),
      );
      await _refresh();
    }
  }

  void _openSettings() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SizedBox(
        height: MediaQuery.sizeOf(context).height * .85,
        child: ListenableBuilder(
          listenable: widget.service,
          builder: (context, _) =>
              _buildAccountTab(context, widget.service.account),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final titles = [
      context.uiCopy(zh: '動態', en: 'Feed'),
      context.uiCopy(zh: '看板', en: 'Boards'),
      context.uiCopy(zh: '探索', en: 'Explore'),
      context.uiCopy(zh: '我', en: 'Me'),
    ];
    return PopScope(
      canPop: _activeBoard == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          setState(() {
            _activeBoard = null;
            _items = [];
          });
          _refresh();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: _activeBoard == null
              ? null
              : IconButton(
                  icon: const Icon(Icons.arrow_back),
                  tooltip: context.uiCopy(zh: '返回看板', en: 'Back to boards'),
                  onPressed: () {
                    setState(() {
                      _activeBoard = null;
                      _items = [];
                    });
                    _refresh();
                  },
                ),
          title: const ElixWordmark(fontSize: 26),
          centerTitle: false,
          actions: [
            if (_activeBoard == null && _highlights['enabled'] == true)
              ConsensusEntry(service: widget.service, board: publicScope, navigation: _consensusNavigation)
            else if ((_tabIndex == 0 || _activeBoard != null) &&
                _pilots.any(
                  (b) =>
                      b['consensus'] == true &&
                      (_activeBoard == null ||
                          b['id'] == _activeBoard?['hosted_board_id']),
                ))
              ConsensusEntry(
                service: widget.service,
                board: _activeBoard?['hosted_board_id'] as String?,
              ),
            if (widget.service.isAuthenticated)
              IconButton(
                key: const Key('v3_notifications'),
                tooltip: context.uiCopy(zh: '通知', en: 'Notifications'),
                onPressed: _openNotifications,
                icon: Badge(
                  isLabelVisible: _notifications.unread > 0,
                  label: Text('${_notifications.unread}'),
                  child: const Icon(Icons.notifications_none),
                ),
              ),
            if (_tabIndex == 3)
              IconButton(
                key: const Key('v3_account_settings'),
                tooltip: context.uiCopy(zh: '帳號與設定', en: 'Account & settings'),
                onPressed: _openSettings,
                icon: const Icon(Icons.tune),
              ),
            if (!widget.service.isAuthenticated)
              TextButton(
                key: const Key('v3_signin_button'),
                onPressed: _openAuthSheet,
                child: Text(context.uiCopy(zh: '登入', en: 'Sign in')),
              ),
            const SizedBox(width: 8),
          ],
        ),
        backgroundColor: theme.colorScheme.surfaceContainerLowest,
        body: Row(
          children: [
            if (wide)
              V3SideBar(
                selected: _tabIndex,
                onSelect: _selectTab,
                onCompose: _openComposer,
              ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _activeBoard?['title'] as String? ??
                                        titles[_tabIndex],
                                    style: theme.textTheme.headlineMedium,
                                  ),
                                ),
                                if (_activeBoard != null)
                                  _boardInfoButton(context, _activeBoard!),
                              ],
                            ),
                            const SizedBox(height: 6),
                            if (_activeBoard != null)
                              Wrap(
                                spacing: 12,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  V3HumanBadge(
                                    tier: _effectiveBoardMinTier(_activeBoard!),
                                  ),
                                  _subscriptionButton(
                                    _activeBoard!['hosted_board_id'] as String,
                                  ),
                                ],
                              )
                            else
                              Text(switch (_tabIndex) {
                                0 => context.uiCopy(
                                  zh: '讓想法相遇，讓討論繼續。',
                                  en: 'Ideas meet. Conversations continue.',
                                ),
                                1 => context.uiCopy(
                                  zh: '從你在意的議題開始。',
                                  en: 'Start with what matters to you.',
                                ),
                                2 => context.uiCopy(
                                  zh: '發現不同觀點，也找回值得延伸的想法。',
                                  en: 'Find a different perspective, or a thought to build on.',
                                ),
                                _ => context.uiCopy(
                                  zh: '你的構想、筆記與公開討論。',
                                  en: 'Your ideas, notes, and public conversations.',
                                ),
                              }, style: theme.textTheme.bodySmall),
                            if (_tabIndex == 0 &&
                                Uri.tryParse(
                                      widget.service.relayClient.baseUrl,
                                    )?.host ==
                                    'relay-dev.elix.cool')
                              Text(
                                context.uiCopy(
                                  zh: '測試環境：不會顯示正式站的貼文。',
                                  en: 'Test environment: production posts are not shown.',
                                ),
                                key: const Key('v3_feed_test_environment'),
                                style: theme.textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: _tabIndex == 1 && _activeBoard == null
                            ? _buildBoardsTab(context)
                            : _tabIndex == 3 && !widget.service.isAuthenticated
                            ? _buildAccountTab(context, null)
                            : _buildFeedTab(context),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        floatingActionButton: wide
            ? null
            : FloatingActionButton(
                key: const Key('v3_compose_fab'),
                tooltip: context.uiCopy(zh: '撰寫', en: 'Write'),
                onPressed: _openComposer,
                child: const Icon(Icons.edit_outlined),
              ),
        bottomNavigationBar: wide
            ? null
            : V3BottomBar(selected: _tabIndex, onSelect: _selectTab),
      ),
    );
  }

  String? _postBoardLabel(AppViewTimelineItem item) {
    final id =
        (item.boardId ?? item.payload['boardId'] ?? item.payload['board_id'])
            ?.toString();
    if (id == null || id.trim().isEmpty) return null;
    final board = _boards
        .where(
          (b) => [
            b['board_id'],
            b['hosted_board_id'],
            b['slug'],
          ].any((value) => value != null && value.toString() == id),
        )
        .firstOrNull;
    final title = board?['title']?.toString().trim();
    return title != null && title.isNotEmpty ? title : id;
  }

  Widget _featuredConsensusCard(
    BuildContext context,
    Map<String, dynamic> topic,
  ) {
    void open({bool directory = false}) => Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ConsensusScreen(
          service: widget.service,
          navigation: _consensusNavigation,
          board: directory ? (AppEnvironment.showDiscussionPilots ? null : publicScope) : topic['board'] as String?,
          topic: directory ? null : topic['id'] as String?,
        ),
      ),
    );
    return Card(
      key: const Key('v3_featured_consensus'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              topic['count'] != null
                  ? context.uiCopy(
                      zh: '精選話題 · 依公開高信任性意見參與數',
                      en: 'Popular deliberation · published high-trust participation',
                    )
                  : context.uiCopy(zh: '近期話題', en: 'Recent deliberation'),
            ),
            const SizedBox(height: 8),
            if (topic['scope'] == 'public')
              Text(context.uiCopy(zh: '大家怎麼看', en: 'Public deliberation'))
            else if ((topic['boardTitle'] as String).isNotEmpty)
              Text(topic['boardTitle'] as String),
            Text(
              topic['title'] as String,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if ((topic['prompt'] as String).isNotEmpty)
              Text(topic['prompt'] as String),
            TextButton(
              onPressed: () => open(),
              child: Text(
                context.uiCopy(
                  zh: '逐題回答或看討論 →',
                  en: 'Answer one at a time or read the discussion →',
                ),
              ),
            ),
            TextButton(
              onPressed: () => open(directory: true),
              child: Text(
                context.uiCopy(zh: '全部話題 →', en: 'All deliberations →'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFeedTab(BuildContext context) {
    final items = _visibleItems;
    final topic =
        _tabIndex == 0 &&
            _activeBoard == null &&
            !_loading &&
            _loadError == null &&
            _highlightsReady
        ? featuredConsensus(
            _featuredDirectory,
            _pilots
                .where((b) => b['consensus'] == true)
                .map((b) => b['id'] as String)
                .toSet(),
            excludedIds: selectHighlights(_highlights).ids,
          )
        : null;
    final topicsAfter = items.length < 5 ? items.length : 5;
    final topics = <Widget>[
      if (_showHighlights)
        DeliberationHighlights(
          data: _highlights,
          open: (id) {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ConsensusScreen(
                  service: widget.service,
                  board: publicScope,
                  navigation: _consensusNavigation,
                  topic: id,
                ),
              ),
            );
          },
        ),
      if (topic != null) ...[
        _featuredConsensusCard(context, topic),
        const SizedBox(height: 16),
      ],
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_tabIndex == 2)
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 14),
            child: TextField(
              key: const Key('v3_explore_search'),
              controller: _searchController,
              textInputAction: TextInputAction.search,
              onSubmitted: (value) {
                setState(() => _query = value.trim());
                _refresh();
              },
              decoration: InputDecoration(
                hintText: context.uiCopy(
                  zh: '搜尋公開內容',
                  en: 'Search public posts',
                ),
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(
                  tooltip: context.uiCopy(zh: '清除搜尋', en: 'Clear search'),
                  icon: const Icon(Icons.close),
                  onPressed: () {
                    _searchController.clear();
                    setState(() => _query = '');
                    _refresh();
                  },
                ),
              ),
            ),
          ),
        if (_tabIndex != 3)
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (_query.isEmpty || _tabIndex != 2) ...[
                    ChoiceChip(
                      key: const Key('v3_sort_chronological'),
                      label: Text(context.uiCopy(zh: '最新', en: 'Latest')),
                      selected: _sort == _V3FeedSort.chronological,
                      onSelected: (_) {
                        setState(() => _sort = _V3FeedSort.chronological);
                        _refresh();
                      },
                    ),
                    ChoiceChip(
                      key: const Key('v3_sort_human_weighted'),
                      tooltip: context.uiCopy(
                        zh: '先依驗證等級，再依發布時間排序。',
                        en: 'Sort by verification level, then by publication time.',
                      ),
                      label: Text(
                        context.uiCopy(zh: '驗證優先', en: 'Verification first'),
                      ),
                      selected: _sort == _V3FeedSort.humanWeighted,
                      onSelected: (_) {
                        setState(() => _sort = _V3FeedSort.humanWeighted);
                        _refresh();
                      },
                    ),
                  ],
                  V3VerifiedFilter(
                    key: const Key('v3_verified_humans_only_filter'),
                    selected: _verifiedHumansOnly,
                    onSelected: (v) {
                      setState(() => _verifiedHumansOnly = v);
                      _refresh();
                    },
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              key: PageStorageKey(
                'v3_feed_${_tabIndex}_${_activeBoard?['hosted_board_id'] ?? ''}',
              ),
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
              children: [
                if (_tabIndex == 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      widget.service.isAuthenticated
                          ? context.uiCopy(zh: '追蹤的作者與訂閱的看板', en: 'People and boards you follow')
                          : context.uiCopy(zh: '公開看板討論', en: 'Public board discussions'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                if (_tabIndex == 3 && widget.service.account != null) ...[
                  V3ProfileHeader(
                    did: widget.service.account!.did,
                    handle: widget.service.account!.handle,
                    tier: widget.service.trustTier,
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      for (final type in ['all', 'murmur', 'note', 'thread'])
                        ChoiceChip(
                          label: Text(
                            type == 'all'
                                ? context.uiCopy(zh: '全部', en: 'All')
                                : v3ContentLabel(context, type),
                          ),
                          selected: _personalType == type,
                          onSelected: (_) =>
                              setState(() => _personalType = type),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.all(40),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_loadError != null)
                  V3EmptyState(
                    title: context.uiCopy(
                      zh: '暫時無法載入',
                      en: 'Could not load posts',
                    ),
                    message: context.uiCopy(
                      zh: '請檢查連線，再試一次。',
                      en: 'Check your connection and try again.',
                    ),
                    action: OutlinedButton(
                      onPressed: _refresh,
                      child: Text(context.uiCopy(zh: '重試', en: 'Retry')),
                    ),
                  )
                else if (items.isEmpty && _tabIndex == 0)
                  V3EmptyState(
                    title: context.uiCopy(zh: '目前沒有符合條件的動態', en: 'No matching posts'),
                    message: widget.service.isAuthenticated
                        ? context.uiCopy(zh: '試試其他篩選條件，或追蹤作者與訂閱看板。', en: 'Try another filter, follow people or subscribe to boards.')
                        : context.uiCopy(zh: '登入後即可查看追蹤的作者與訂閱的看板。', en: 'Sign in to see the people and boards you follow.'),
                    action: TextButton(
                      onPressed: () => _selectTab(2),
                      child: Text(context.uiCopy(zh: '前往探索', en: 'Open Discover')),
                    ),
                  )
                else if (items.isEmpty)
                  V3EmptyState(
                    title: context.uiCopy(
                      zh: _query.isNotEmpty && _tabIndex == 2
                          ? '沒有找到符合的內容'
                          : '這裡還很安靜',
                      en: _query.isNotEmpty && _tabIndex == 2
                          ? 'No matching posts'
                          : 'A little room for a new idea',
                    ),
                    message: context.uiCopy(
                      zh: '可以調整篩選，或寫下你的第一個想法。',
                      en: 'Try another filter, or write something of your own.',
                    ),
                    action: TextButton(
                      onPressed: _openComposer,
                      child: Text(
                        context.uiCopy(zh: '寫下構想', en: 'Write an idea'),
                      ),
                    ),
                  ),
                if (!_loading && _loadError == null)
                  for (final (index, item) in items.indexed) ...[
                    V3PostCard(
                      service: widget.service,
                      item: item,
                      onAuthor: () => _openAuthor(
                        context,
                        item.authorDid,
                        item.authorHandle,
                      ),
                      boardLabel: _activeBoard == null
                          ? _postBoardLabel(item)
                          : null,
                      onTap: () =>
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => V3ThreadDetailScreen(
                                service: widget.service,
                                thread: item,
                              ),
                            ),
                          ).then((_) {
                            if (mounted) _refresh();
                          }),
                    ),
                    const SizedBox(height: 16),
                    if (index + 1 == topicsAfter) ...topics,
                  ],
                if (!_loading && _loadError == null && items.isEmpty) ...topics,
                if (_hasMore && !_loading && _loadError == null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: TextButton(
                      key: const Key('v3_load_more'),
                      onPressed: _loadingMore ? null : _loadMore,
                      child: Text(
                        context.uiCopy(
                          zh: _loadingMore ? '載入中…' : '載入更多',
                          en: _loadingMore ? 'Loading…' : 'Load more',
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ],
    );
  }

  bool? _subscribedFilter;

  Widget _subscriptionButton(String boardId) {
    final service = widget.service;
    final selected = service.subscribedBoards.contains(boardId);
    final retry = service.subscriptionsFailed;
    return Tooltip(
      message: retry
          ? context.uiCopy(zh: '重試訂閱狀態', en: 'Retry subscriptions')
          : selected
          ? context.uiCopy(zh: '取消訂閱', en: 'Unsubscribe')
          : context.uiCopy(zh: '訂閱', en: 'Subscribe'),
      child: TextButton.icon(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 28),
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          tapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: VisualDensity.standard,
          textStyle: Theme.of(context).textTheme.labelLarge
              ?.copyWith(fontSize: 12, fontWeight: FontWeight.w600),
          foregroundColor: selected
              ? Theme.of(context).colorScheme.primary
              : Theme.of(context).colorScheme.onSurfaceVariant,
          backgroundColor: selected
              ? Theme.of(context).colorScheme.primary.withValues(alpha: .08)
              : Colors.transparent,
          side: BorderSide(
            color: selected
                ? Theme.of(context).colorScheme.primary.withValues(alpha: .25)
                : Theme.of(context).colorScheme.outlineVariant,
          ),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        key: Key('v3_subscribe_$boardId'),
        icon: Icon(
          retry
              ? Icons.refresh
              : selected
              ? Icons.check
              : Icons.add,
          size: 14,
        ),
        label: Text(
          retry
              ? context.uiCopy(zh: '重試', en: 'Retry')
              : selected
              ? context.uiCopy(zh: '已訂閱', en: 'Subscribed')
              : context.uiCopy(zh: '訂閱', en: 'Subscribe'),
        ),
        onPressed:
            service.subscriptionSaving ||
                (service.isAuthenticated &&
                    !service.subscriptionsReady &&
                    !retry)
            ? null
            : () async {
                if (!service.isAuthenticated) {
                  await _openAuthSheet();
                  return;
                }
                if (retry) {
                  await service.reloadSubscriptions();
                  return;
                }
                try {
                  await service.setBoardSubscription(boardId, !selected);
                } catch (_) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        context.uiCopy(
                          zh: '無法更新訂閱，請重試。',
                          en: 'Could not update subscription. Please retry.',
                        ),
                      ),
                    ),
                  );
                }
              },
      ),
    );
  }

  Widget _buildBoardsTab(BuildContext context) {
    final service = widget.service;
    final boards = _boards
        .where(
          (b) =>
              !service.isAuthenticated ||
              !service.subscriptionsReady ||
              _subscribedFilter == null ||
              service.subscribedBoards.contains(b['hosted_board_id']) ==
                  _subscribedFilter,
        )
        .toList();
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_loadError != null) {
      return V3EmptyState(
        title: context.uiCopy(zh: '無法載入看板', en: 'Could not load boards'),
        message: context.uiCopy(zh: '請稍後重試。', en: 'Please try again.'),
        action: OutlinedButton(
          onPressed: _refresh,
          child: Text(context.uiCopy(zh: '重試', en: 'Retry')),
        ),
      );
    }
    return Column(
      children: [
        if (service.isAuthenticated)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.uiCopy(
                    zh: '訂閱會同步到帳號，僅供你檢視。',
                    en: 'Subscriptions sync privately with your account.',
                  ),
                ),
                if (service.subscriptionsLoading && !service.subscriptionsReady)
                  const LinearProgressIndicator(),
                if (service.subscriptionsFailed)
                  TextButton(
                    onPressed: service.reloadSubscriptions,
                    child: Text(
                      context.uiCopy(
                        zh: '訂閱狀態載入失敗，重試',
                        en: 'Subscriptions unavailable. Retry',
                      ),
                    ),
                  ),
                if (service.subscriptionsReady)
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: Text(context.uiCopy(zh: '全部', en: 'All')),
                        selected: _subscribedFilter == null,
                        onSelected: (_) =>
                            setState(() => _subscribedFilter = null),
                      ),
                      ChoiceChip(
                        label: Text(
                          '${context.uiCopy(zh: '已訂閱', en: 'Subscribed')} (${_boards.where((b) => service.subscribedBoards.contains(b['hosted_board_id'])).length})',
                        ),
                        selected: _subscribedFilter == true,
                        onSelected: (_) =>
                            setState(() => _subscribedFilter = true),
                      ),
                      ChoiceChip(
                        label: Text(
                          '${context.uiCopy(zh: '其他看板', en: 'Other boards')} (${_boards.where((b) => !service.subscribedBoards.contains(b['hosted_board_id'])).length})',
                        ),
                        selected: _subscribedFilter == false,
                        onSelected: (_) =>
                            setState(() => _subscribedFilter = false),
                      ),
                    ],
                  ),
              ],
            ),
          ),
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
              physics: const AlwaysScrollableScrollPhysics(),
              itemCount: boards.length + (boards.isEmpty ? 1 : 0),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                if (boards.isEmpty) {
                  return V3EmptyState(
                    title: context.uiCopy(
                      zh: _subscribedFilter == true
                          ? '還沒有訂閱看板'
                          : _subscribedFilter == false
                          ? '沒有其他看板'
                          : '還沒有公開看板',
                      en: _subscribedFilter == true
                          ? 'No subscribed boards yet'
                          : _subscribedFilter == false
                          ? 'No other boards'
                          : 'No public boards yet',
                    ),
                    message: context.uiCopy(
                      zh: '稍後回來看看新的討論。',
                      en: 'Check back for new conversations.',
                    ),
                  );
                }
                final board = boards[index];
                final minTier = _effectiveBoardMinTier(board);
                final boardId = board['hosted_board_id'] as String? ?? '';
                final boardTitle =
                    board['title'] as String? ??
                    context.uiCopy(zh: '看板', en: 'Board');
                final rawDescription = (board['description'] as String? ?? '')
                    .trim();
                return V3Surface(
                  padding: EdgeInsets.zero,
                  child: ListTile(
                    key: Key('v3_board_$boardId'),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 22,
                      vertical: 14,
                    ),
                    onTap: () {
                      setState(() {
                        _activeBoard = board;
                        _items = [];
                      });
                      _refresh();
                    },
                    title: Text(
                      boardTitle,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (rawDescription.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(rawDescription),
                        ],
                        const SizedBox(height: 10),
                        V3HumanBadge(tier: minTier),
                        Wrap(
                          spacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _subscriptionButton(boardId),
                            _boardInfoButton(context, board),
                            IconButton(
                              key: Key('v3_board_audit_log_$boardId'),
                              tooltip: context.uiCopy(
                                zh: '公開版主日誌',
                                en: 'Public Audit Log',
                              ),
                              icon: const Icon(
                                Icons.fact_check_outlined,
                                size: 20,
                              ),
                              onPressed: () => showV3BoardAuditLogSheet(
                                context: context,
                                service: widget.service,
                                boardId: boardId,
                                boardTitle: boardTitle,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _boardInfoButton(BuildContext context, Map<String, dynamic> board) {
    final tooltipKey = GlobalKey<TooltipState>();
    final tier = _effectiveBoardMinTier(board);
    final details = switch (tier) {
      V3TrustTier.lv2StrongHuman => context.uiCopy(
        zh: '透過護照 NFC 完成進階驗證，不儲存真實姓名與證件號碼。',
        en: 'Complete advanced verification with passport NFC. No legal names or document numbers are stored.',
      ),
      V3TrustTier.lv1SmsHuman => context.uiCopy(
        zh: '透過 Google 或 GitHub 完成帳號驗證，不儲存原始 email。',
        en: 'Verify your account with Google or GitHub. No raw email is stored.',
      ),
      V3TrustTier.lv0Guest => '',
    };
    final feedHint = context.uiCopy(
      zh: '看板的公開討論也會出現在動態。你可以閱讀討論，或將構想、筆記延伸成討論串。',
      en: 'Public board discussions also appear in the feed. Read threads here, or extend an Idea or Note into a discussion.',
    );
    return Tooltip(
      key: tooltipKey,
      message: [
        _boardGateSummary(context, tier),
        details,
        feedHint,
      ].where((text) => text.isNotEmpty).join('\n\n'),
      triggerMode: TooltipTriggerMode.tap,
      showDuration: const Duration(seconds: 10),
      padding: const EdgeInsets.all(14),
      margin: const EdgeInsets.symmetric(horizontal: 24),
      preferBelow: true,
      child: Semantics(
        label: context.uiCopy(
          zh: '看板與發言資格說明',
          en: 'About this board and posting requirements',
        ),
        child: IconButton(
          key: Key('v3_board_info_${board['hosted_board_id']}'),
          icon: const Icon(Icons.info_outline, size: 20),
          onPressed: () => tooltipKey.currentState?.ensureTooltipVisible(),
        ),
      ),
    );
  }

  static V3TrustTier _effectiveBoardMinTier(Map<String, dynamic> board) {
    final policy = board['posting_policy'] as Map?;
    final minPostTier = policy?['min_post_tier'];
    if (minPostTier is num) return V3TrustTier.fromLevel(minPostTier.toInt());
    if (minPostTier is String && minPostTier.isNotEmpty) {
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
        zh: '公開閱讀 · 發言需要 Lv.2 進階驗證',
        en: 'Public reading · Lv.2 advanced verification required to post',
      ),
      V3TrustTier.lv1SmsHuman => context.uiCopy(
        zh: '公開閱讀 · 發言需要 Lv.1 帳號驗證',
        en: 'Public reading · Lv.1 account verification required to post',
      ),
      V3TrustTier.lv0Guest => context.uiCopy(
        zh: '公開閱讀 · 登入即可發言',
        en: 'Open Board (Lv.0): open to read, sign in to post.',
      ),
    };
  }

  Widget _buildAccountTab(BuildContext context, V3AccountState? account) {
    final safetySettings = ListTile(
      key: const Key('v3_safety_settings'),
      leading: const Icon(Icons.shield_outlined),
      title: Text(
        context.uiCopy(zh: '安全與封鎖', en: 'Safety and blocked users'),
      ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => V3SafetyScreen(service: widget.service),
        ),
      ),
    );
    if (account == null) {
      return Center(
        child: SingleChildScrollView(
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
              const SizedBox(height: 12),
              safetySettings,
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                context.uiCopy(zh: '帳號與設定', en: 'Account & settings'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
            ),
            IconButton(
              key: const Key('v3_settings_close'),
              tooltip: context.uiCopy(zh: '關閉', en: 'Close'),
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
        const SizedBox(height: 16),
        safetySettings,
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
                const SizedBox(height: 12),
                Text(
                  '${context.uiCopy(zh: '信任等級', en: 'Trust Tier')}: ${account.trustTier.label()}',
                  key: const Key('v3_account_trust_tier_label'),
                ),
                const SizedBox(height: 4),
                Text(
                  context.uiCopy(
                    zh: '此帳號由 Elix 代管簽署金鑰；Passkey 用於登入。',
                    en: 'Elix manages this account’s signing key. Your passkey is used to sign in.',
                  ),
                  key: const Key('v3_account_custody_class_label'),
                  style: Theme.of(context).textTheme.bodySmall,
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
        if (account.isHostedCustody)
          Card(
            child: ListTile(
              key: const Key('claim_v2'),
              leading: const Icon(Icons.link),
              title: Text(context.uiCopy(zh: '認領 V2 帳號', en: 'Claim a V2 account')),
              subtitle: Text(context.uiCopy(zh: '用原裝置預覽公開內容與追蹤', en: 'Preview public content and follows on your original device')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(context, MaterialPageRoute(
                builder: (_) => LegacyClaimScreen(service: widget.service, owner: account.did),
              )),
            ),
          ),
        Card(
          child: ListTile(
            key: const Key('community_verification'),
            leading: const Icon(Icons.verified_user_outlined),
            title: Text(context.uiCopy(zh: '我的驗證', en: 'My verification')),
            subtitle: Text(!widget.service.communityAvailable
              ? context.uiCopy(zh: '此裝置目前無法查詢社群見證憑證。', en: 'Community attestation is unavailable on this device.')
              : context.uiCopy(zh: '社群見證、憑證效期與撤回', en: 'Community attestation, expiry and withdrawal')),
            enabled: widget.service.communityAvailable,
            trailing: !widget.service.communityAvailable ? null : const Icon(Icons.chevron_right),
            onTap: () async {
              final client = await widget.service.openCommunity(account.did).catchError((Object _) => null);
              if (!context.mounted) {
                client?.invalidate();
                return;
              }
              if (client == null || client.did != account.did || widget.service.account?.did != account.did) {
                client?.invalidate();
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('暫時無法確認，請稍後再試。')));
                return;
              }
              final current = widget.service.communityAccountGuard();
              Navigator.push(context,MaterialPageRoute(builder: (_) => CommunityVerification(
                client: client, witness: account.trustTier.level == 2,
                account: widget.service,current:current,
              )));
            },
          ),
        ),
        if (kDebugMode && const bool.fromEnvironment('ELIX_CV_PREVIEW'))
          ListTile(
            title: const Text('社群見證 · 合成演練'),
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => const CommunityWitnessPreview(),
              ),
            ),
          ),
        if (account.trustTier.level < 2 || widget.service.communityAvailable)
          FilledButton.icon(
            key: const Key('v3_upgrade_human_button'),
            onPressed: () async {
              final ok = await showV3HumanVerificationWizard(
                context: context,
                service: widget.service,
                initialTier: account.trustTier.level == 0 ? 1 : 2,
                fixedTier: account.trustTier.level == 2,
              );
              if (ok == true) await _refresh();
            },
            icon: const Icon(Icons.verified_user_outlined),
            label: Text(
              account.trustTier.level == 0
                  ? context.uiCopy(
                      zh: '驗證帳號',
                      en: 'Verify Account (Lv.1 OAuth / Lv.2 Passport)',
                    )
                  : account.trustTier.level == 2
                  ? context.uiCopy(zh: '重新驗證護照 NFC', en: 'Verify passport NFC again')
                  : context.uiCopy(
                      zh: '完成進階驗證（護照 NFC）',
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
                zh: '檢視儲存在這台裝置上的驗證憑證。',
                en: 'Passport NFC saves minimal credentials securely on this device. Export and external presentation are planned for later.',
              ),
              style: Theme.of(context).textTheme.bodySmall,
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
        ExpansionTile(
          title: Text(context.uiCopy(zh: '帳號識別資訊', en: 'Account identity')),
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: SelectableText(account.did),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (widget.service.isServerDraftsFlagEnabled) ...[
          SwitchListTile(
            key: const Key('v3_server_drafts_opt_in'),
            title: Text(context.l10n.draftSyncSettingTitle),
            subtitle: Text(context.l10n.draftSyncSettingSubtitle),
            value: widget.service.serverDraftsOptedIn,
            onChanged: (value) async {
              await widget.service.setServerDraftsOptIn(value);
              if (mounted) setState(() {});
            },
          ),
          ListTile(
            key: const Key('v3_reset_draft_key_tile'),
            leading: const Icon(Icons.key_off_outlined),
            title: Text(context.l10n.draftResetKeyTitle),
            onTap: () async {
              final confirmed = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: Text(ctx.l10n.draftResetKeyTitle),
                  content: Text(
                    ctx.uiCopy(
                      zh: '重設後，舊的雲端草稿將刪除且無法復原；這台裝置上的草稿會以新金鑰重新加密。',
                      en: 'Resetting deletes old synced drafts on the server. Local drafts on this device will be re-encrypted with the new key.',
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: Text(ctx.uiCopy(zh: '取消', en: 'Cancel')),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: Text(ctx.l10n.draftResetKeyTitle),
                    ),
                  ],
                ),
              );
              if (confirmed == true) {
                final did = widget.service.account?.did;
                if (did != null) {
                  await widget.service.draftKeyStore.generateAndSave(did);
                }
              }
            },
          ),
        ],
        OutlinedButton(
          key: const Key('v3_logout_button'),
          onPressed: () async {
            await widget.service.flushActiveDrafts();
            if (!context.mounted) return;
            final unsynced = await widget.service.hasUnsyncedLocalDrafts();
            if (!context.mounted) return;
            if (!unsynced) {
              await widget.service.logout();
              return;
            }
            final choice = await showV3LogoutDraftsDialog(context);
            if (choice == null || choice == V3LogoutDraftAction.cancel) return;
            await widget.service.logout(
              keepEncryptedDrafts: choice == V3LogoutDraftAction.keepEncrypted,
            );
          },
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

int? verificationLinkTier(Uri uri) => switch (uri.toString()) {
  'elix://verify-account?tier=1' => 1,
  'elix://verify-account?tier=2' => 2,
  _ => null,
};
