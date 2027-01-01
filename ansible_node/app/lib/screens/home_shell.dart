import 'dart:async';
import 'dart:convert';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_nostr/ansible_nostr.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../config/app_environment.dart';
import '../l10n/app_l10n.dart';
import '../services/composer_draft_store.dart';
import '../l10n/subpage_l10n.dart';
import '../widgets/agent_sheet.dart';
import '../widgets/board_form_dialog.dart';
import '../services/atproto_client.dart';
import '../services/recovery_veto_service.dart';
import '../services/relay_anchor_client.dart';
import '../services/relay_identity_bootstrap_service.dart';
import '../widgets/recovery_veto_alert.dart';
import '../widgets/desktop_shortcut_scope.dart';
import '../services/ai/ai_provider.dart';
import '../services/ai/ai_provider_config_store.dart';
import '../services/ai/apple_nl_embedding_service.dart';
import '../services/ai/manual_ai_provider.dart';
import '../services/ai/murmur_indexing_service.dart';
import '../services/ai/openai_compatible_provider.dart';
import '../services/ai/vector_search_service.dart';
import '../services/app_locale_controller.dart';
import '../services/app_view_timeline_client.dart';
import '../services/app_sync_service.dart';
import '../services/apns_push_token_provider.dart';
import '../services/board_access_presentation_service.dart';
import '../services/blocked_author_store.dart';
import '../services/contact_resolver.dart';
import '../services/canonical_identity_store.dart';
import '../services/discovery_client.dart';
import '../services/contact_source_sync_service.dart';
import '../services/messenger_contact_resolver.dart';
import '../services/messenger_device_service.dart';
import '../services/messenger_relay_client.dart';
import '../services/messenger_sync_service.dart';
import '../services/network_status_service.dart';
import '../services/ops_dispatch_service.dart';
import '../services/platform_capabilities.dart';
import '../services/public_profile_credential_preferences.dart';
import '../services/content_publication_service.dart';
import '../services/forum_host_client.dart';
import '../services/forum_publication_service.dart';
import '../services/host_moderation_sync_service.dart';
import '../services/nostr_relay_settings_store.dart';
import '../services/nostr_secure_key_store.dart';
import '../services/notification_preferences_controller.dart';
import '../services/notification_projector.dart';
import '../services/local_notification_rebuilder.dart';
import '../services/private_board_op_factory.dart';
import '../services/private_board_crypto_service.dart';
import '../services/private_board_key_client.dart';
import '../services/relay_discovery_client.dart';
import '../services/reading_preferences_controller.dart';
import '../services/relay_ops_client.dart';
import '../services/relay_reputation_presentation_service.dart';
import '../services/user_presence_verifier.dart';
import '../services/sync_capability_service.dart';
import '../services/sync_authorization_controller.dart';
import '../services/self_backfill_state_store.dart';
import '../widgets/ai_provider_setup_sheet.dart';
import '../widgets/feed_filter_tabs.dart';
import '../widgets/global_sync_shortcut.dart';
import 'notifications_screen.dart';
import 'sync_settings_screen.dart';

import 'package:ansible_store/ansible_store.dart' as store;

import '../theme/ansible_design.dart';
import '../theme/elix_screen_style.dart';
import 'discover_screen.dart';
import 'hosted_boards_screen.dart';
import 'settings_home_screen.dart';
import 'threads_list_screen.dart';
import 'thread_composer_screen.dart';
import 'home/circle_full_screen.dart';
import 'home/compose_action_item.dart';
import 'home/home_bottom_bar.dart';
import 'home/compact_header.dart';
import 'search_screen.dart';
import 'home/home_types.dart';
import 'home/main_panel.dart';
import 'home/post_card.dart';
import 'home/screen_style_sheet.dart';
import 'home/sidebar.dart';

export 'home/home_types.dart';
export 'home/post_card.dart' show PostCard, PostCardData;

/// Bottom-nav destinations on the compact (phone) shell. Boards live in the
/// swipe pager; notifications + me are sibling in-shell panels so the bottom
/// nav stays mounted across all of them (Threads-style), instead of pushing a
/// route that covers the bar.
enum _ShellDest { board, discover, notifications, me }

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.db,
    required this.did,
    this.publicKeyHex,
    this.identityAliases = const [],
    this.onIdentityMigrated,
    this.onClearIdentity,
    this.syncRunner,
    this.pullRefreshRunner,
    this.timelineLoader,
    this.relayDiscoveryLoader,
    this.defaultSubscriptionsDiscoveryLoader,
    this.networkStatusMonitor,
    this.userPresenceVerifier,
    this.syncAuthorizationController,
    this.localeController,
    this.readingPreferencesController,
    this.apnsPushTokenProvider,
    this.autoSeedDefaultRelay = true,
    this.initialBoard = HomeBoard.timeline,
    this.globalSyncController,
  });

  /// Board shown on launch. Defaults to the Timeline (時間軸); overridable so
  /// tests can land on a specific board.
  final HomeBoard initialBoard;
  final ElixGlobalSyncController? globalSyncController;

  final AppDatabase db;
  final String did;
  final String? publicKeyHex;
  final List<String> identityAliases;
  final ValueChanged<CanonicalIdentity>? onIdentityMigrated;

  /// When true (default), a default relay node is seeded on first run if the
  /// local node list is empty. Tests that assert first-run-without-relay set
  /// this to false.
  final bool autoSeedDefaultRelay;
  final VoidCallback? onClearIdentity;
  final Future<AppSyncResult> Function()? syncRunner;
  final Future<RelayPullSummary> Function()? pullRefreshRunner;

  /// Read-only remote timeline source; local projections always render first.
  final Future<List<FollowTimelineItem>> Function()? timelineLoader;
  final Future<RelayDiscovery> Function()? relayDiscoveryLoader;
  final Future<RelayDiscovery> Function()? defaultSubscriptionsDiscoveryLoader;
  final NetworkStatusMonitor? networkStatusMonitor;
  final UserPresenceVerifier? userPresenceVerifier;
  final SyncAuthorizationController? syncAuthorizationController;
  final AppLocaleController? localeController;
  final ReadingPreferencesController? readingPreferencesController;
  final ApnsPushTokenProvider? apnsPushTokenProvider;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> with WidgetsBindingObserver {
  late final DriftBoardRepository _boardRepo;
  late final DriftThreadRepository _threadRepo;
  late final DriftPostRepository _postRepo;
  late final DriftReactionRepository _reactionRepo;
  late final DriftFollowRepository _followRepo;
  late final DriftContactRepository _contactRepo;
  late final DriftMessengerRepository _messengerRepo;
  late final MessengerRelayClient _messengerRelayClient;
  late final MessengerDeviceService _messengerDeviceService;
  late final MessengerSyncService _messengerSyncService;
  late final store.NotificationRepository _notificationRepo;
  late final NotificationPreferencesController _notificationPrefs;
  late final NotificationProjector _notificationProjector;
  late final LocalNotificationRebuilder _notificationRebuilder;
  int _notificationUnreadCount = 0;
  bool _notificationBackfillDone = false;
  late final MessengerContactResolver _messengerContactResolver;
  late final ContactResolver _contactResolver;
  late final DriftRemoteNodeRepository _remoteNodeRepo;
  late final DriftOpsQueueRepository _opsQueueRepo;
  late final DriftContentItemRepository _contentItemRepo;
  late final DriftDidReputationRepository _didReputationRepo;
  late final DriftContentRelationRepository _contentRelationRepo;
  late final DriftPublicationRepository _publicationRepo;
  late final DriftForumHostRepository _forumHostRepo;
  late final DriftHostedBoardRepository _hostedBoardRepo;
  late final DriftAiProviderConfigRepository _aiProviderConfigRepo;
  late final AiProviderConfigStore _aiProviderConfigStore;
  late final AppleNLEmbeddingService _embeddingService;
  late final DriftMurmurEmbeddingRepository _murmurEmbeddingRepo;
  late final MurmurIndexingService _murmurIndexingService;
  late final VectorSearchService _vectorSearchService;
  late final SecureStorageNostrKeyStore _nostrKeyStore;
  late final SecureStorageNostrRelaySettingsStore _nostrRelaySettingsStore;
  late final OpsDispatchService _opsDispatchService;
  late final AtProtoClient _atProtoClient;
  late final NetworkStatusMonitor _networkStatusService;
  late final bool _ownsNetworkStatusService;
  final Map<String, SyncCapabilityService> _syncCapabilityServices = {};
  late final SyncAuthorizationController _syncAuthorizationController;
  late final ApnsPushTokenProvider _apnsPushTokenProvider;

  List<Board> _boards = [];
  List<PostCardData> _posts = [];
  // Following timeline (時間軸 board) — computed independently of the forum board
  // so both can render simultaneously in the swipe pager.
  List<PostCardData> _followingPosts = [];
  List<ContentItem> _contentItems = [];
  Map<String, int> _murmurReferenceCounts = const {};
  bool _loading = true;
  int _loadEpoch = 0;
  int _timelineScopeEpoch = 0;
  String? _timelineSourceUrl;
  bool _refreshingTimeline = false;
  bool _refreshingLocalMetadata = false;
  List<FollowTimelineItem> _remoteWallItems = const [];
  bool _syncing = false;
  bool _pullRefreshing = false;
  bool _hasActiveMessengerRelay = false;
  bool _showFirstRunDiscovery = false;
  bool _relayDiscoveryLoading = false;
  bool _relayDiscoveryLoaded = false;
  RelayDiscovery? _relayDiscovery;
  NetworkStatus? _lastNetworkStatus;
  DateTime? _lastAutoSyncAt;
  String? _selectedBoardId;
  FeedFilter _feedFilter = FeedFilter.all;
  PersonalFilter _personalFilter = PersonalFilter.all;
  TimelineSort _timelineSort = TimelineSort.newest;
  late final _shellDiscoveryClient = DiscoveryClient(
    appViewBaseUrl: AppEnvironment.socialRelayBaseUrl,
  );
  ElixTab _selectedTab = ElixTab.feed;
  late HomeBoard _selectedBoard;
  // Active compact bottom-nav destination (boards pager / notifications / me).
  _ShellDest _dest = _ShellDest.board;
  bool _mobileNavigationVisible = true;
  ElixBoardMotion _boardMotion = ElixBoardMotion.book;
  bool _showCoachmark = false;
  CircleTab _selectedCircleTab = CircleTab.murmur;
  late final PageController _pageController;
  Map<ElixTab, ElixScreenStyle> _screenStyles = {
    for (final tab in ElixTab.values) tab: ElixScreenStyle.paper,
  };
  final _uuid = const Uuid();

  Set<String> get _localDids => {widget.did, ...widget.identityAliases};

  @override
  void initState() {
    super.initState();
    // Default landing screen is the Timeline (時間軸), not the personal board.
    _selectedBoard = widget.initialBoard;
    _pageController = PageController(initialPage: widget.initialBoard.index);
    _boardRepo = DriftBoardRepository(widget.db);
    _threadRepo = DriftThreadRepository(widget.db);
    _postRepo = DriftPostRepository(widget.db);
    _reactionRepo = DriftReactionRepository(widget.db);
    _followRepo = DriftFollowRepository(widget.db);
    _contactRepo = DriftContactRepository(widget.db);
    _messengerRepo = DriftMessengerRepository(widget.db);
    _messengerRelayClient = MessengerRelayClient();
    _messengerDeviceService = MessengerDeviceService(
      repository: _messengerRepo,
      relayClient: _messengerRelayClient,
    );
    _notificationRepo = store.DriftNotificationRepository(widget.db);
    _notificationPrefs = NotificationPreferencesController();
    _notificationProjector = NotificationProjector(
      notifications: _notificationRepo,
      contentRepository: DriftContentItemRepository(widget.db),
      localDid: widget.did,
      localDidAliases: widget.identityAliases,
      threadRepository: _threadRepo,
      postRepository: _postRepo,
      contactRepository: _contactRepo,
      isCategoryEnabled: _notificationPrefs.categoryEnabled,
    );
    _notificationRebuilder = LocalNotificationRebuilder(
      notifications: _notificationRepo,
      threads: _threadRepo,
      posts: _postRepo,
      messenger: _messengerRepo,
      contents: DriftContentItemRepository(widget.db),
      isCategoryEnabled: _notificationPrefs.categoryEnabled,
      localDid: widget.did,
      localDidAliases: widget.identityAliases,
    );
    _messengerSyncService = MessengerSyncService(
      repository: _messengerRepo,
      contactRepository: _contactRepo,
      deviceService: _messengerDeviceService,
      relayClient: _messengerRelayClient,
      crypto: _messengerDeviceService.crypto,
      didSigner: DidSignerImpl(),
      notificationProjector: _notificationProjector,
    );
    _messengerContactResolver = MessengerContactResolver(
      relayClient: _messengerRelayClient,
    );
    _contactResolver = ContactResolver(repository: _contactRepo);
    _remoteNodeRepo = DriftRemoteNodeRepository(widget.db);
    _opsQueueRepo = DriftOpsQueueRepository(widget.db);
    _contentItemRepo = DriftContentItemRepository(widget.db);
    _didReputationRepo = DriftDidReputationRepository(widget.db);
    _contentRelationRepo = DriftContentRelationRepository(widget.db);
    _publicationRepo = DriftPublicationRepository(widget.db);
    _forumHostRepo = DriftForumHostRepository(widget.db);
    _hostedBoardRepo = DriftHostedBoardRepository(widget.db);
    _aiProviderConfigRepo = DriftAiProviderConfigRepository(widget.db);
    _aiProviderConfigStore = AiProviderConfigStore(
      repository: _aiProviderConfigRepo,
    );
    _embeddingService = const AppleNLEmbeddingService();
    _murmurEmbeddingRepo = DriftMurmurEmbeddingRepository(widget.db);
    _murmurIndexingService = MurmurIndexingService(
      embeddingService: _embeddingService,
      embeddingRepository: _murmurEmbeddingRepo,
      contentItemRepository: _contentItemRepo,
    );
    _vectorSearchService = VectorSearchService(
      embeddingService: _embeddingService,
      embeddingRepository: _murmurEmbeddingRepo,
      contentItemRepository: _contentItemRepo,
    );
    _nostrKeyStore = const SecureStorageNostrKeyStore();
    _nostrRelaySettingsStore = const SecureStorageNostrRelaySettingsStore();
    _opsDispatchService = OpsDispatchService(repository: _opsQueueRepo);
    _atProtoClient = AtProtoClient();
    _networkStatusService =
        widget.networkStatusMonitor ?? NetworkStatusService();
    _syncAuthorizationController =
        widget.syncAuthorizationController ??
        (widget.userPresenceVerifier == null
            ? SyncAuthorizationController.shared
            : SyncAuthorizationController());
    _ownsNetworkStatusService = widget.networkStatusMonitor == null;
    _apnsPushTokenProvider =
        widget.apnsPushTokenProvider ?? ApnsPushTokenProvider();
    _apnsPushTokenProvider.onWake(_handlePushWake);
    _lastNetworkStatus = _networkStatusService.status;
    _networkStatusService.addListener(_handleNetworkStatusChanged);
    WidgetsBinding.instance.addObserver(this);
    widget.globalSyncController?.attach(_runGlobalSync);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      // Seed the default relay (from the build config) on a fresh install so the
      // app can sync out-of-box without the user manually adding a relay.
      await _ensureDefaultRelayNode();
      if (!mounted) return;
      unawaited(_loadScreenStyles());
      unawaited(_loadBoardMotion());
      await _loadData();
      if (!mounted) return;
      // Subscription/projection setup must finish before the first relay pull.
      // Otherwise the pull filters out historical board ops, then only the
      // empty local board shells are rendered until a later resume/manual sync.
      unawaited(_bootstrapForumAndPull());
      unawaited(_murmurIndexingService.indexAllPending());
      unawaited(_checkCoachmark());
      // Hijack resistance (recovery design, conflict-priority #1): if a
      // recovery re-anchor for OUR DID is sitting in its grace window, alert
      // immediately with a one-tap veto.
      unawaited(_checkPendingRecovery());
    });
  }

  /// Restores forum routing state before the first history pull.
  ///
  /// Ordering is intentional: [RemoteSyncService] only materializes hosted
  /// thread/post ops when a matching subscription + projection already exists.
  /// Keeping this as one awaited chain prevents a fresh install from racing the
  /// default-subscription and created-board reconciliation tasks against pull.
  Future<void> _bootstrapForumAndPull() async {
    await _ensureDefaultSubscriptions();
    await _repairHostedBoardHistoryCursors();
    if (!mounted) return;
    await _loadData();
    await _runForegroundPullIfConfigured();

    // Creator reconciliation may involve a slower Forum Host query. Do it
    // after featured boards have already become readable, then pull once more
    // only when it actually restored additional subscriptions.
    final subscriptionsBefore =
        (await _hostedBoardRepo.listSubscriptions()).length;
    await _reconcileCreatedBoards();
    final subscriptionsAfter =
        (await _hostedBoardRepo.listSubscriptions()).length;
    if (!mounted) return;
    if (subscriptionsAfter > subscriptionsBefore) {
      await _loadData();
      await _runForegroundPullIfConfigured();
    }

    // Anchoring is required for later writes, not for reading public history.
    // Keep it best-effort and non-blocking so a slow identity endpoint cannot
    // delay the first board projection.
    unawaited(_ensureAnchored());
  }

  bool _vetoAlertShowing = false;

  /// Polls the relay for a pending recovery re-anchor of this DID and, when
  /// found, shows the veto alert. Failures are silent — this is a background
  /// safety poll; the next launch/wake retries.
  Future<void> _checkPendingRecovery() async {
    if (_vetoAlertShowing) return;
    final vetoService = RecoveryVetoService(
      relayClient: RelayAnchorClient(
        baseUrl: AppEnvironment.defaultRelayBaseUrl,
      ),
    );
    final pending = await vetoService.checkPending(widget.did);
    if (pending == null || !mounted || _vetoAlertShowing) return;
    _vetoAlertShowing = true;
    try {
      await showRecoveryVetoAlert(
        context,
        did: widget.did,
        pending: pending,
        vetoService: vetoService,
      );
    } finally {
      _vetoAlertShowing = false;
    }
  }

  @override
  void dispose() {
    _shellDiscoveryClient.close();
    _apnsPushTokenProvider.dispose();
    widget.globalSyncController?.detach(_runGlobalSync);
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_syncAuthorizationController.invalidate());
    _networkStatusService.removeListener(_handleNetworkStatusChanged);
    if (_ownsNetworkStatusService) {
      _networkStatusService.dispose();
    }
    _pageController.dispose();
    _messengerRelayClient.close();
    super.dispose();
  }

  Future<void> _handlePushWake() async {
    await _runForegroundPullIfConfigured();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_runForegroundPullIfConfigured());
      // A content-free identity_alert wake resumes the app here — re-check
      // for a pending recovery so the veto alert appears without a restart.
      unawaited(_checkPendingRecovery());
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      // Do not invalidate on `inactive`: iOS can transiently report it while
      // presenting the Face ID system sheet itself. Background/lock states
      // still close the authorization window immediately.
      unawaited(_syncAuthorizationController.invalidate());
    }
  }

  @override
  void didUpdateWidget(covariant HomeShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.globalSyncController != widget.globalSyncController) {
      oldWidget.globalSyncController?.detach(_runGlobalSync);
      widget.globalSyncController?.attach(_runGlobalSync);
    }
    if (oldWidget.did != widget.did) {
      _timelineScopeEpoch++;
      unawaited(_syncAuthorizationController.invalidate());
      _remoteWallItems = const [];
      _followingPosts = [];
      _posts = [];
      _contentItems = [];
      _loading = true;
      unawaited(_loadData());
    }
  }

  Future<void> _loadData({bool refreshRemote = true}) async {
    if (!mounted) return;
    final epoch = ++_loadEpoch;
    final l10n = context.l10n;
    // Keep the mounted lists readable during refresh. Only the initial local
    // read uses the full-page loading state; no HTTP belongs in this path.
    final remoteNodes = await _remoteNodeRepo.list();
    if (!mounted || epoch != _loadEpoch) return;
    AppEnvironment.socialRelayBaseUrl =
        remoteNodes.where((node) => node.isActive).firstOrNull?.url ??
        AppEnvironment.defaultRelayBaseUrl;
    if (_timelineSourceUrl != AppEnvironment.socialRelayBaseUrl) {
      _timelineSourceUrl = AppEnvironment.socialRelayBaseUrl;
      _timelineScopeEpoch++;
      _remoteWallItems = const [];
    }
    final hasActiveRemoteNode = remoteNodes.any((node) => node.isActive);
    final hasActiveForumHost = (await _forumHostRepo.listActive()).isNotEmpty;
    final hostedBoardProjections = await _hostedBoardRepo.listProjections();
    final hostedBoardSubscriptions = await _hostedBoardRepo.listSubscriptions();
    final hasHostedBoards =
        hostedBoardProjections.any((projection) => !projection.isDeleted) ||
        hostedBoardSubscriptions.isNotEmpty;
    final hasActiveRelay = hasActiveRemoteNode || hasActiveForumHost;
    final showFirstRunDiscovery = !hasActiveRelay && !hasHostedBoards;
    final boards = await _boardRepo.list();
    final contentItemsByDid = await Future.wait(
      _localDids.map((did) => _contentItemRepo.list(authorDid: did)),
    );
    final contentItems = {
      for (final item in contentItemsByDid.expand((items) => items))
        item.id: item,
    }.values.toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final murmurReferenceCounts = <String, int>{};
    for (final item in contentItems) {
      if (item.mode != ContentMode.murmur) continue;
      murmurReferenceCounts[item.id] = (await _contentRelationRepo.derivedFrom(
        item.id,
      )).length;
    }
    final boardMap = {for (final b in boards) b.id: b};
    final threads = await _threadRepo.list(boardId: _selectedBoardId);
    // preload posts per thread for content preview and counts
    final firstPosts = <String, Post?>{};
    final postCounts = <String, int>{};
    final reactionCounts = <String, int>{};
    final userReacted = <String, bool>{};
    for (final t in threads) {
      if (!firstPosts.containsKey(t.id)) {
        final posts = (await _postRepo.list(threadId: t.id))
            .where((post) => !post.isDeleted)
            .toList();
        firstPosts[t.id] = posts.isNotEmpty ? posts.first : null;
        // The first row is the opening post; the comment badge counts replies
        // only, matching the thread detail header.
        postCounts[t.id] = replyCountForPosts(posts);

        final openingPost = firstPosts[t.id];
        if (openingPost != null) {
          final reactions = await _reactionRepo.listByTarget(
            store.TargetType.post.name,
            openingPost.id,
          );
          reactionCounts[t.id] = reactions
              .map((reaction) => reaction.userId)
              .toSet()
              .length;
          if (reactions.any(
            (reaction) => _localDids.contains(reaction.userId),
          )) {
            userReacted[t.id] = true;
          }
        }
      }
    }

    threads.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    // Forum board (討論區): board threads.
    final forumCards = threads.map((t) {
      final board = boardMap[t.boardId];
      final content = firstPosts[t.id]?.content ?? '';
      final comments = postCounts[t.id] ?? 0;
      final reactions = reactionCounts[t.id] ?? 0;
      return PostCardData(
        thread: t,
        category: board?.title ?? l10n.uncategorized,
        title: t.title,
        author: t.authorId,
        board: board?.title ?? t.boardId,
        timeAgo: _formatTimeAgo(t.createdAt),
        content: content,
        reactions: {'👍': reactions},
        comments: comments,
        reacted: userReacted[t.id] ?? false,
        openingPost: firstPosts[t.id],
        signatureVerified: firstPosts[t.id]?.signatureVerified ?? false,
      );
    }).toList();

    final localFollowing = await _localFollowFeedSource().fetch(
      followerDid: widget.did,
      limit: 100,
    );
    if (!mounted || epoch != _loadEpoch) return;
    final seen = <String>{};
    final followingEntries = [
      ..._remoteWallItems,
      ...localFollowing.items,
    ].where((item) => seen.add(_timelineItemKey(item))).toList();
    var followingCards = await _buildFollowingPostCards(
      followingEntries,
      boardMap,
    );

    // Local-first home: locally stored public content remains readable without
    // a network, while online Relay results enrich the same wall. De-duplicate
    // by content/thread id because a synced local item may also be in the Relay.
    final localContentCards = await Future.wait(
      contentItems
          .where(
            (item) =>
                item.status == ContentStatus.active &&
                !item.localOnly &&
                (item.visibility == ContentVisibility.public ||
                    item.visibility == ContentVisibility.unlisted),
          )
          .map((item) => _contentFollowCard(item)),
    );
    final localWallCards = <PostCardData>[...forumCards, ...localContentCards];
    followingCards = _mergeDynamicWallCards(followingCards, localWallCards);

    // Annotate both lists with their author's reputation tier (verified badge).
    final authorTiers = await _didReputationRepo.tiersFor({
      ...forumCards.map((card) => card.author),
      ...followingCards.map((card) => card.author),
    });
    final blockedAuthors = await const BlockedAuthorStore().load(widget.did);
    PostCardData withTier(PostCardData card) => card.copyWith(
      authorTier: authorTiers[card.author] ?? 'basic',
      replyPreviews: card.replyPreviews
          .where((reply) => !blockedAuthors.contains(reply.author))
          .toList(growable: false),
    );
    final forumTiered = forumCards
        .where((card) => !blockedAuthors.contains(card.author))
        .map(withTier)
        .toList();
    final followingTiered =
        followingCards
            .where((card) => !blockedAuthors.contains(card.author))
            .map(withTier)
            .toList()
          ..sort(_compareTimelineCards);

    if (!mounted || epoch != _loadEpoch) return;
    setState(() {
      _boards = boards;
      _posts = forumTiered;
      _followingPosts = followingTiered;
      _contentItems = contentItems;
      _murmurReferenceCounts = murmurReferenceCounts;
      _hasActiveMessengerRelay = hasActiveRelay;
      _showFirstRunDiscovery = showFirstRunDiscovery;
      if (!showFirstRunDiscovery) {
        _relayDiscovery = null;
        _relayDiscoveryLoading = false;
        _relayDiscoveryLoaded = false;
      }
      _loading = false;
    });
    if (showFirstRunDiscovery) {
      unawaited(_loadRelayDiscoveryIfNeeded());
    }
    if (refreshRemote) {
      unawaited(_refreshTimeline());
      unawaited(_refreshLocalMetadata());
    }
  }

  Future<void> _refreshLocalMetadata() async {
    if (_refreshingLocalMetadata) return;
    _refreshingLocalMetadata = true;
    try {
      for (final did in _localDids) {
        if (!mounted) return;
        await ContactSourceSyncService(
          followRepository: _followRepo,
          contactRepository: _contactRepo,
          messengerRepository: _messengerRepo,
        ).syncForIdentity(did);
      }
      if (!mounted) return;
      if (!_notificationBackfillDone) {
        await _notificationRebuilder.rebuild();
        _notificationBackfillDone = true;
      }
      if (mounted) await _refreshNotificationUnread();
    } catch (_) {
      // Derived contact/notification maintenance must not hide readable posts.
      // The next local refresh retries it.
    } finally {
      _refreshingLocalMetadata = false;
    }
  }

  Future<void> _refreshTimeline() async {
    if (!mounted || _refreshingTimeline || _networkStatusService.isOffline) {
      return;
    }
    if (widget.timelineLoader == null &&
        (!AppEnvironment.useRelayFeed ||
            AppEnvironment.socialRelayBaseUrl.isEmpty)) {
      return;
    }
    final scopeEpoch = _timelineScopeEpoch;
    setState(() => _refreshingTimeline = true);
    try {
      final items = await (widget.timelineLoader ?? _fetchRemoteWallItems)()
          .timeout(const Duration(seconds: 20));
      if (!mounted || scopeEpoch != _timelineScopeEpoch) return;
      _remoteWallItems = items;
      // Re-read current local state so a slow response cannot undo a local
      // edit, reaction, block, or filter change made while it was in flight.
      await _loadData(refreshRemote: false);
    } catch (_) {
      // Offline/failed refresh keeps both the local rows and last good remote
      // snapshot. A network failure is not an authoritative empty feed.
    } finally {
      if (mounted) setState(() => _refreshingTimeline = false);
      if (mounted && scopeEpoch != _timelineScopeEpoch) {
        unawaited(_refreshTimeline());
      }
    }
  }

  Future<void> _loadRelayDiscoveryIfNeeded() async {
    if (_relayDiscoveryLoading || _relayDiscoveryLoaded) return;
    setState(() => _relayDiscoveryLoading = true);
    try {
      final discovery =
          await (widget.relayDiscoveryLoader ?? _fetchDefaultRelayDiscovery)();
      if (!mounted) return;
      setState(() {
        _relayDiscovery = discovery;
        _relayDiscoveryLoaded = true;
        _relayDiscoveryLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _relayDiscovery = null;
        _relayDiscoveryLoaded = true;
        _relayDiscoveryLoading = false;
      });
    }
  }

  Future<RelayDiscovery> _fetchDefaultRelayDiscovery() async {
    final client = RelayDiscoveryClient(
      baseUrl: AppEnvironment.defaultRelayBaseUrl,
    );
    try {
      return await client.fetchDiscovery();
    } finally {
      client.close();
    }
  }

  static const _genesisSubscribedKey = 'elix-genesis-subscribed';
  static const _hostedBoardHistoryCursorRepairKey =
      'elix-hosted-board-history-cursor-repair-v2';

  /// Repairs installs where the old node-wide cursor advanced before hosted
  /// board subscriptions existed. Resetting once makes the next pull replay
  /// history; a failed pull leaves the cursor at zero, so a later pull retries.
  Future<void> _repairHostedBoardHistoryCursors() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_hostedBoardHistoryCursorRepairKey) ?? false) return;

    final now = DateTime.now();
    final subscriptions = await _hostedBoardRepo.listSubscriptions();
    for (final subscription in subscriptions.where(
      (item) => item.readEnabled,
    )) {
      await _hostedBoardRepo.updateSubscriptionCursor(
        subscription.subscriptionId,
        0,
        now,
      );
    }
    await prefs.setBool(_hostedBoardHistoryCursorRepairKey, true);
  }

  /// First-run default subscriptions (cold-start): when this install has no
  /// hosted-board subscriptions yet, subscribe the relay's featured (genesis)
  /// boards so the forum isn't a ghost town on day one. Runs once per install
  /// (prefs-flagged) and never overrides a user's own subscription state —
  /// unsubscribing later sticks. Best-effort: any failure just leaves the
  /// user on the normal Discover path.
  Future<void> _ensureDefaultSubscriptions() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_genesisSubscribedKey) ?? false) return;

      final existing = await _hostedBoardRepo.listSubscriptions();
      if (existing.isNotEmpty) {
        await prefs.setBool(_genesisSubscribedKey, true);
        return;
      }

      final hosts = (await _remoteNodeRepo.list())
          .where((n) => n.isActive)
          .toList();
      if (hosts.isEmpty) return;
      final host = hosts.first;

      final loader = widget.defaultSubscriptionsDiscoveryLoader;
      final discovery = loader == null
          ? await _fetchDefaultRelayDiscovery()
          : await loader();
      // Compliance-consuming ranking (compliance-review gap #2): prefer
      // boards on hosts with a higher declared constitution compliance,
      // keeping the relay's featured order within each level.
      final complianceByHostUrl = {
        for (final host in discovery.featuredForumHosts)
          host.forumHostUrl: host.constitutionCompliance,
      };
      int complianceRank(String level) => switch (level) {
        'full' => 0,
        'partial' => 1,
        _ => 2,
      };
      final ranked = List.of(discovery.featuredBoards);
      final originalIndex = {
        for (var i = 0; i < ranked.length; i++) ranked[i]: i,
      };
      ranked.sort((a, b) {
        final byCompliance =
            complianceRank(
              complianceByHostUrl[a.forumHostUrl] ?? 'unknown',
            ).compareTo(
              complianceRank(complianceByHostUrl[b.forumHostUrl] ?? 'unknown'),
            );
        if (byCompliance != 0) return byCompliance;
        return originalIndex[a]!.compareTo(originalIndex[b]!);
      });
      final featured = ranked.take(3).toList();
      if (featured.isEmpty) return;

      final now = DateTime.now();
      for (final board in featured) {
        final localBoardId = '${host.id}_${board.hostedBoardId}';
        try {
          await _boardRepo.create(
            Board(
              id: localBoardId,
              slug: localBoardId,
              title: board.title,
              description: board.description,
              createdAt: now,
              updatedAt: now,
            ),
          );
        } catch (_) {
          // Board row may already exist; continue.
        }
        await _hostedBoardRepo.upsertProjection(
          HostedBoardProjection(
            localBoardId: localBoardId,
            forumHostId: host.id,
            hostedBoardId: board.hostedBoardId,
            canonicalBoardUri: board.canonicalBoardUri,
            remoteSlug: board.hostedBoardId,
            localSlug: localBoardId,
            title: board.title,
            description: board.description,
            permissions: const {'read': true, 'write': true},
            postingPolicy: const {},
            createdAt: now,
            updatedAt: now,
          ),
        );
        await _hostedBoardRepo.upsertSubscription(
          BoardSubscription(
            subscriptionId: localBoardId,
            forumHostId: host.id,
            hostedBoardId: board.hostedBoardId,
            localBoardId: localBoardId,
            readEnabled: true,
            writeEnabled: true,
            createdAt: now,
            updatedAt: now,
          ),
        );
      }
      await prefs.setBool(_genesisSubscribedKey, true);
    } catch (_) {
      // Best-effort — Discover remains the manual path.
    }
  }

  Future<void> _openDiscoveredForumHost(String forumHostUrl) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SyncSettingsScreen(
          db: widget.db,
          localDid: widget.did,
          initialForumHostUrl: forumHostUrl,
        ),
      ),
    );
    if (!mounted) return;
    await _loadData();
  }

  void _selectBoard(String? boardId) {
    setState(() {
      _mobileNavigationVisible = true;
      _selectedBoardId = boardId;
      _feedFilter = boardId == null ? FeedFilter.all : FeedFilter.boards;
    });
    _loadData();
  }

  /// Opens a board's own page (its thread list, with in-board posting) instead
  /// of merely filtering the aggregate feed. Tapping a board in the sidebar /
  /// board sheet routes here; "All Activity" (a null id) still falls back to
  /// the filtered feed via [_selectBoard].
  Future<void> _openBoard(String boardId) async {
    Board? board;
    for (final b in _boards) {
      if (b.id == boardId) {
        board = b;
        break;
      }
    }
    if (board == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ThreadsListScreen(
          db: widget.db,
          board: board!,
          localDid: widget.did,
          opsDispatchService: _opsDispatchService,
          onFlushPendingOps: _flushPendingOps,
          // This is the user's Forum Paper/Ink choice. It is independent of
          // the device appearance, so opening the board from this list must
          // not turn a Paper forum dark merely because iOS is dark.
          screenStyle: _screenStyles[ElixTab.circle] ?? ElixScreenStyle.paper,
        ),
      ),
    );
    if (!mounted) return;
    await _loadData();
  }

  void _selectFeedFilter(FeedFilter filter) {
    setState(() {
      _feedFilter = filter;
      if (filter == FeedFilter.following || filter == FeedFilter.all) {
        _selectedBoardId = null;
      }
    });
    _loadData();
  }

  void _selectPersonalFilter(PersonalFilter filter) {
    setState(() => _personalFilter = filter);
  }

  static String _screenStyleKey(ElixTab tab) => 'elix-screen-style.${tab.name}';
  static const _boardMotionKey = 'elix-board-motion';

  Future<void> _loadScreenStyles() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _screenStyles = {
        for (final tab in ElixTab.values)
          tab: prefs.containsKey(_screenStyleKey(tab))
              ? ElixScreenStyleUi.fromStorage(
                  prefs.getString(_screenStyleKey(tab)),
                )
              : ElixScreenStyle.paper,
      };
    });
    ElixThemeController.shared.usePersonalStyle(
      _screenStyles[ElixTab.feed]!.storageValue,
    );
  }

  Future<void> _setScreenStyle(ElixTab tab, ElixScreenStyle screenStyle) async {
    setState(() {
      _screenStyles = {..._screenStyles, tab: screenStyle};
    });
    if (tab == ElixTab.feed) {
      ElixThemeController.shared.usePersonalStyle(screenStyle.storageValue);
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_screenStyleKey(tab), screenStyle.storageValue);
  }

  Future<void> _loadBoardMotion() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_boardMotionKey);
    if (!mounted || saved == null) return;
    setState(() {
      _boardMotion = ElixBoardMotionUi.fromStorage(saved);
    });
  }

  Future<void> _setBoardMotion(ElixBoardMotion motion) async {
    setState(() => _boardMotion = motion);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_boardMotionKey, motion.storageValue);
  }

  void _handlePageChanged(int page) {
    final board = HomeBoard.values[page.clamp(0, HomeBoard.values.length - 1)];
    final tab = board == HomeBoard.forum ? ElixTab.circle : ElixTab.feed;
    if (_selectedBoard == board && _selectedTab == tab) return;
    setState(() {
      _mobileNavigationVisible = true;
      _selectedBoard = board;
      _selectedTab = tab;
    });
  }

  void _selectTab(ElixTab tab) {
    if (_selectedTab != tab) {
      setState(() {
        _mobileNavigationVisible = true;
        _selectedTab = tab;
      });
    }
    if (_pageController.hasClients) {
      unawaited(
        _pageController.animateToPage(
          tab.index,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  void _selectBoardSwipe(HomeBoard board) {
    if (_selectedBoard != board) {
      setState(() {
        _mobileNavigationVisible = true;
        _selectedBoard = board;
        _selectedTab = board == HomeBoard.forum ? ElixTab.circle : ElixTab.feed;
      });
    }
    _syncPagerToBoard(board);
  }

  /// Move the boards pager onto [board]. When the pager is already mounted we
  /// animate; when it is not (e.g. returning to the boards from the in-shell
  /// 通知/我 destinations, which un-mount it and reset the controller to its
  /// initial page) we jump once it reattaches on the next frame.
  void _syncPagerToBoard(HomeBoard board) {
    if (_pageController.hasClients) {
      unawaited(
        _pageController.animateToPage(
          board.index,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        ),
      );
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageController.hasClients) return;
      _pageController.jumpToPage(board.index);
    });
  }

  Future<void> _checkCoachmark() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final shown = prefs.getBool('elix_board_swipe_shown') ?? false;
    if (!shown) setState(() => _showCoachmark = true);
  }

  Future<void> _dismissCoachmark() async {
    setState(() => _showCoachmark = false);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('elix_board_swipe_shown', true);
  }

  void _openCircleScreen(
    BuildContext context,
    CircleTab initialTab, {
    bool openNoteEditorOnStart = false,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CircleFullScreen(
          did: widget.did,
          db: widget.db,
          initialTab: initialTab,
          contentItems: _contentItems,
          contentItemRepository: _contentItemRepo,
          murmurReferenceCounts: _murmurReferenceCounts,
          onContentItemsChanged: _loadData,
          onPublishContentItem: _publishContentItem,
          onSummonAiForNote: _startAiTransformation,
          openNoteEditorOnStart: openNoteEditorOnStart,
        ),
      ),
    );
  }

  void _openScreenStyleSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AnsibleDesign.paper,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => ScreenStyleSheet(
        personalStyle: _screenStyles[ElixTab.feed] ?? ElixScreenStyle.paper,
        forumStyle: _screenStyles[ElixTab.circle] ?? ElixScreenStyle.paper,
        motion: _boardMotion,
        onPersonalStyleSelected: (style) =>
            unawaited(_setScreenStyle(ElixTab.feed, style)),
        onForumStyleSelected: (style) =>
            unawaited(_setScreenStyle(ElixTab.circle, style)),
        onMotionSelected: (motion) => unawaited(_setBoardMotion(motion)),
      ),
    );
  }

  void _openCompose(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AnsibleDesign.paper,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.only(top: 10, bottom: 18),
              decoration: BoxDecoration(
                color: AnsibleDesign.rule,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            ComposeActionItem(
              icon: Icons.mic_outlined,
              title: context.uiCopy(zh: '構想', en: 'Idea'),
              subtitle: context.uiCopy(
                zh: '構想 · 文字或語音',
                en: 'IDEA · text or voice',
              ),
              onTap: () {
                Navigator.pop(context);
                _openCircleScreen(context, CircleTab.murmur);
              },
            ),
            const Divider(height: 0.5, color: AnsibleDesign.ruleSoft),
            ComposeActionItem(
              icon: Icons.edit_outlined,
              title: context.uiCopy(zh: '筆記', en: 'Note'),
              subtitle: context.uiCopy(
                zh: 'NOTE · 長文或想法',
                en: 'NOTE · long-form thought',
              ),
              onTap: () {
                Navigator.pop(context);
                _openCircleScreen(
                  context,
                  CircleTab.notes,
                  openNoteEditorOnStart: true,
                );
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _selectCircleTab(CircleTab tab) {
    setState(() => _selectedCircleTab = tab);
  }

  Future<void> _startAiTransformation({
    String? noteId,
    String? noteTitle,
    String? noteBody,
  }) async {
    final providers = await _aiProviderConfigRepo.list();
    if (!mounted) return;

    // Build provider from first configured provider (if any)
    AiProvider? aiProvider;
    AiProviderType aiProviderType = AiProviderType.manual;
    if (providers.isNotEmpty) {
      final config = providers.first;
      aiProviderType = config.providerType;
      final apiKey = await _aiProviderConfigStore.readApiKey(config);
      if (!mounted) return;
      if (config.providerType == AiProviderType.manual) {
        aiProvider = ManualAiProvider();
      } else if (config.baseUrl != null && config.modelName != null) {
        aiProvider = OpenAiCompatibleProvider(
          baseUrl: Uri.parse(config.baseUrl!),
          model: config.modelName!,
          apiKey: apiKey ?? '',
        );
      }
    }

    if (aiProvider == null) {
      // No provider configured — show setup sheet first
      final result = await showModalBottomSheet<AiProviderSetupResult>(
        context: context,
        backgroundColor: AnsibleDesign.paper,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (_) => const AiProviderSetupSheet(),
      );
      if (result == null) return;
      final savedConfig = await _aiProviderConfigStore.save(
        displayName: result.displayName,
        providerType: result.providerType,
        baseUrl: result.baseUrl,
        modelName: result.modelName,
        apiKey: result.apiKey,
        defaultForTransformations: true,
        defaultForSummaries: true,
      );
      if (!mounted) return;
      if (savedConfig.providerType == AiProviderType.manual) {
        aiProviderType = savedConfig.providerType;
        aiProvider = ManualAiProvider();
      } else if (savedConfig.baseUrl != null && savedConfig.modelName != null) {
        aiProviderType = savedConfig.providerType;
        aiProvider = OpenAiCompatibleProvider(
          baseUrl: Uri.parse(savedConfig.baseUrl!),
          model: savedConfig.modelName!,
          apiKey: result.apiKey ?? '',
        );
      }
    }

    final resolvedProvider = aiProvider;
    if (resolvedProvider == null) return;
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AnsibleDesign.paper,
      showDragHandle: false,
      isScrollControlled: true,
      builder: (_) => AgentSheet(
        searchService: _vectorSearchService,
        authorDid: widget.did,
        contentItemRepo: _contentItemRepo,
        contentRelationRepo: _contentRelationRepo,
        aiProvider: resolvedProvider,
        aiProviderType: aiProviderType,
        noteId: noteId,
        noteTitle: noteTitle,
        noteBody: noteBody,
        onNoteUpdated: _loadData,
      ),
    );
  }

  FollowFeedSource _localFollowFeedSource() => LocalDeltaFilterSource(
    postProjector: FollowFeedProjector(
      followRepository: _followRepo,
      boardRepository: _boardRepo,
      threadRepository: _threadRepo,
      postRepository: _postRepo,
    ),
    contentProjector: ContentItemFeedProjector(
      followRepository: _followRepo,
      contentItemRepository: _contentItemRepo,
    ),
  );

  /// Fetches the selected Relay's online timeline after local rows render.
  /// Preserve prod's follow-only source; discovery remains a separate screen.
  Future<List<FollowTimelineItem>> _fetchRemoteWallItems() async {
    final client = AppViewTimelineClient(
      baseUrl: AppEnvironment.socialRelayBaseUrl,
    );
    try {
      final source = AppViewTimelineSource(
        followRepository: _followRepo,
        fetcher: client.fetch,
      );
      final page = await source
          .fetch(followerDid: widget.did, limit: 100)
          .timeout(const Duration(seconds: 18));
      return page.items;
    } finally {
      client.close();
    }
  }

  String _timelineItemKey(FollowTimelineItem item) => switch (item) {
    PostTimelineItem(:final entry) => 'post:${entry.post.id}',
    ContentTimelineItem(:final entry) => 'content:${entry.item.id}',
  };

  List<PostCardData> _mergeDynamicWallCards(
    List<PostCardData> remote,
    List<PostCardData> local,
  ) {
    final merged = <PostCardData>[];
    final seen = <String>{};
    for (final card in [...remote, ...local]) {
      if (seen.add(card.thread.id)) merged.add(card);
    }
    merged.sort(_compareTimelineCards);
    return merged;
  }

  int _compareTimelineCards(PostCardData a, PostCardData b) =>
      _timelineSort == TimelineSort.newest
      ? b.sortTimestamp.compareTo(a.sortTimestamp)
      : a.sortTimestamp.compareTo(b.sortTimestamp);

  void _setTimelineSort(TimelineSort sort) {
    if (_timelineSort == sort) return;
    setState(() {
      _timelineSort = sort;
      _followingPosts = [..._followingPosts]..sort(_compareTimelineCards);
    });
  }

  Future<List<PostCardData>> _buildFollowingPostCards(
    List<FollowTimelineItem> items,
    Map<String, Board> boardMap,
  ) async {
    final cards = <PostCardData>[];
    final l10n = context.l10n;
    final postItemsByThread = <String, List<PostTimelineItem>>{};
    for (final item in items.whereType<PostTimelineItem>()) {
      postItemsByThread
          .putIfAbsent(item.entry.thread.id, () => <PostTimelineItem>[])
          .add(item);
    }
    final emittedThreadIds = <String>{};

    for (final item in items) {
      if (item is ContentTimelineItem) {
        final stored = await _contentItemRepo.getById(item.entry.item.id);
        if (stored != null &&
            (stored.isDeleted ||
                stored.status != ContentStatus.active ||
                stored.visibility == ContentVisibility.private)) {
          continue;
        }
        cards.add(
          await _contentFollowCard(
            stored ?? item.entry.item,
            signatureVerified:
                stored?.signatureVerified ?? item.signatureVerified,
            serverSigVerified:
                stored == null || stored.body == item.entry.item.body
                ? item.serverSigVerified
                : null,
            serverExternal: item.serverExternal,
            authorDisplayName: item.authorDisplayName,
            authorHandle: item.authorHandle,
            appViewReactionCount: item.reactionCount,
            appViewCommentCount: item.commentCount,
          ),
        );
        continue;
      }
      if (item is! PostTimelineItem) continue;
      final threadId = item.entry.thread.id;
      if (!emittedThreadIds.add(threadId)) continue;

      final threadItems = postItemsByThread[threadId] ?? [item];
      final storedThread = await _threadRepo.getById(threadId);
      final thread = storedThread ?? item.entry.thread;
      if (thread.isDeleted) continue;
      final storedPosts = await _postRepo.list(threadId: threadId);
      final activeStoredPosts =
          storedPosts.where((post) => !post.isDeleted).toList()
            ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      final timelinePostsById = <String, Post>{
        for (final timelineItem in threadItems)
          if (!timelineItem.entry.post.isDeleted)
            timelineItem.entry.post.id: timelineItem.entry.post,
      };
      final availablePosts = storedPosts.isNotEmpty
          ? activeStoredPosts
          : (timelinePostsById.values.toList()
              ..sort((a, b) => a.createdAt.compareTo(b.createdAt)));
      if (availablePosts.isEmpty) continue;

      // The first post is the thread's opening context. A followed user's
      // reply may be the newest timeline activity, but it must never replace
      // the OP as the card body.
      final openingPost = availablePosts.first;
      PostTimelineItem? openingTimelineItem;
      for (final timelineItem in threadItems) {
        if (timelineItem.entry.post.id == openingPost.id) {
          openingTimelineItem = timelineItem;
          break;
        }
      }

      // A newly created reply bumps the discussion. Edits and local sync time
      // do not: older app versions used sync time as lastEditAt for remote
      // posts, which made dormant threads look active after every fresh pull.
      final latestActivity = discussionFeedSortTimestamp([
        ...availablePosts,
        ...threadItems.map((timelineItem) => timelineItem.entry.post),
      ]);

      final relevantReplyIds = threadItems
          .map((timelineItem) => timelineItem.entry.post.id)
          .where((id) => id != openingPost.id)
          .toSet();
      final replyPosts =
          availablePosts
              .where((post) => relevantReplyIds.contains(post.id))
              .toList()
            ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      final metadataByPostId = {
        for (final timelineItem in threadItems)
          timelineItem.entry.post.id: timelineItem,
      };
      final replyPreviews = replyPosts
          .take(3)
          .map((post) {
            final metadata = metadataByPostId[post.id];
            return ThreadReplyPreview(
              id: post.id,
              author: post.authorId,
              content: post.content,
              timeAgo: _formatTimeAgo(post.createdAt),
              authorDisplayName: metadata?.authorDisplayName,
              authorHandle: metadata?.authorHandle,
              signatureVerified: post.signatureVerified,
              serverSigVerified:
                  metadata != null &&
                      metadata.entry.post.content == post.content &&
                      metadata.entry.post.authorId == post.authorId
                  ? metadata.serverSigVerified
                  : null,
            );
          })
          .toList(growable: false);

      final reactions = await _reactionRepo.listByTarget(
        store.TargetType.post.name,
        openingPost.id,
      );
      final localReactionUsers = reactions
          .map((reaction) => reaction.userId)
          .toSet();
      final appViewReactionCount = threadItems.fold<int>(
        0,
        (count, timelineItem) => timelineItem.reactionCount > count
            ? timelineItem.reactionCount
            : count,
      );
      final appViewCommentCount = threadItems.fold<int>(
        0,
        (count, timelineItem) => timelineItem.commentCount > count
            ? timelineItem.commentCount
            : count,
      );
      final reactionCount = appViewReactionCount > localReactionUsers.length
          ? appViewReactionCount
          : localReactionUsers.length;
      final localCommentCount = replyCountForPosts(availablePosts);
      final commentCount = appViewCommentCount > localCommentCount
          ? appViewCommentCount
          : localCommentCount;
      final board =
          openingTimelineItem?.entry.board ??
          item.entry.board ??
          boardMap[thread.boardId];
      cards.add(
        PostCardData(
          thread: thread,
          category: board?.title ?? l10n.uncategorized,
          title: thread.title,
          author: openingPost.authorId,
          board: board?.title ?? thread.boardId,
          timeAgo: _formatTimeAgo(openingPost.createdAt),
          sortTimestamp: latestActivity,
          content: openingPost.content,
          reactions: {'👍': reactionCount},
          comments: commentCount,
          reacted: localReactionUsers.any(_localDids.contains),
          openingPost: openingPost,
          signatureVerified: openingPost.signatureVerified,
          serverSigVerified:
              openingTimelineItem != null &&
                  openingTimelineItem.entry.post.content ==
                      openingPost.content &&
                  openingTimelineItem.entry.post.authorId ==
                      openingPost.authorId
              ? openingTimelineItem.serverSigVerified
              : null,
          serverExternal:
              openingTimelineItem != null &&
              openingTimelineItem.entry.post.content == openingPost.content &&
              openingTimelineItem.serverExternal,
          authorDisplayName: openingTimelineItem?.authorDisplayName,
          authorHandle: openingTimelineItem?.authorHandle,
          replyPreviews: replyPreviews,
        ),
      );
    }
    return cards;
  }

  /// Render a followed user's standalone murmur/note as a feed card. These have
  /// no board/thread, so a lightweight synthetic thread carries the card.
  Future<PostCardData> _contentFollowCard(
    ContentItem item, {
    bool? signatureVerified,
    bool? serverSigVerified,
    bool serverExternal = false,
    String? authorDisplayName,
    String? authorHandle,
    int appViewReactionCount = 0,
    int appViewCommentCount = 0,
  }) async {
    final localReactions = await _reactionRepo.listByTarget(
      store.TargetType.thread.name,
      item.id,
    );
    final localReactionUsers = localReactions
        .map((reaction) => reaction.userId)
        .toSet();
    final localComments = (await _postRepo.list(threadId: item.id))
        .where((post) => !post.isDeleted)
        .length;
    final reactionCount = appViewReactionCount > localReactionUsers.length
        ? appViewReactionCount
        : localReactionUsers.length;
    final commentCount = appViewCommentCount > localComments
        ? appViewCommentCount
        : localComments;
    final isNote = item.mode == ContentMode.note;
    final label = isNote ? 'NOTE' : 'MURMUR';
    final title = (item.title != null && item.title!.trim().isNotEmpty)
        ? item.title!
        : (isNote ? 'Note' : 'Murmur');
    return PostCardData(
      thread: Thread(
        id: item.id,
        boardId: '',
        title: title,
        authorId: item.authorDid,
        createdAt: item.createdAt,
        updatedAt: item.updatedAt,
      ),
      category: 'FOLLOWING · $label',
      title: title,
      author: item.authorDid,
      board: 'FOLLOWING · $label',
      timeAgo: _formatTimeAgo(item.publishedAt ?? item.createdAt),
      sortTimestamp: item.publishedAt ?? item.createdAt,
      content: item.body,
      reactions: {'👍': reactionCount},
      comments: commentCount,
      reacted: localReactionUsers.any(_localDids.contains),
      signatureVerified: signatureVerified ?? item.signatureVerified,
      serverSigVerified: serverSigVerified,
      serverExternal: serverExternal,
      authorDisplayName: authorDisplayName,
      authorHandle: authorHandle,
      // Murmur/note have no thread — tapping must not open an empty thread view.
      openableThread: false,
      contentKind: item.mode.name,
    );
  }

  /// Seeds the default relay node (from the build's relay URL) when the local
  /// node list is empty, so a fresh install can sync without the user having to
  /// manually add a relay in Sync settings. Idempotent + best-effort.
  Future<void> _ensureDefaultRelayNode() async {
    if (!widget.autoSeedDefaultRelay) return;
    try {
      final url = AppEnvironment.defaultRelayBaseUrl.trim();
      if (url.isEmpty) return;
      final defaultOrigin = _relayOrigin(url);
      final host = Uri.tryParse(url)?.host ?? '';
      final name = host.isNotEmpty ? host.split('.').first : 'Elix Relay';
      final now = DateTime.now();

      final existing = await _remoteNodeRepo.list();
      // The build-provided dev/staging relay is public. Clear credentials left
      // behind by an older localhost node; sending an invalid optional Bearer
      // token makes the otherwise-public delta endpoint return 401.
      final matching = existing
          .where((n) => _relayOrigin(n.url) == defaultOrigin)
          .toList();
      if (matching.isNotEmpty) {
        for (final node in matching.where((n) => n.accessToken != null)) {
          await _remoteNodeRepo.update(
            _relayNodeWithoutToken(node, url: url, name: name, now: now),
          );
        }
        return;
      }

      // Self-heal build-provided endpoints. Staging/prod can never use a local
      // relay, but older builds accidentally seeded 127.0.0.1 because the
      // ANSIBLE_RELAY_BASE_URL define was missing. Re-point that entry without
      // deleting the app's local-first data. Custom non-local hosts are kept.
      final stale = existing.where((n) {
        final h = Uri.tryParse(n.url)?.host ?? '';
        final isLocal =
            h == 'localhost' ||
            h == '::1' ||
            h.startsWith('127.') ||
            h.endsWith('.localhost');
        return h.endsWith('.run.app') ||
            (AppEnvironment.name != AppEnvironmentName.dev && isLocal);
      }).toList();
      if (stale.isNotEmpty) {
        for (final node in stale) {
          await _remoteNodeRepo.update(
            _relayNodeWithoutToken(node, url: url, name: name, now: now),
          );
        }
        return;
      }

      // Non-empty with no default and no run.app node → leave the user's setup
      // alone. Only seed on a truly fresh install.
      if (existing.isNotEmpty) return;
      // Compliance-review gap #2: capture the host-declared compliance level
      // at seed time (best-effort).
      final discoveryClient = RelayDiscoveryClient(baseUrl: url);
      final compliance = await discoveryClient
          .fetchHostConstitutionCompliance();
      discoveryClient.close();
      await _remoteNodeRepo.create(
        RemoteNode(
          id: now.millisecondsSinceEpoch.toString(),
          name: name,
          url: url,
          createdAt: now,
          updatedAt: now,
          isActive: true,
          constitutionCompliance: compliance,
        ),
      );
    } catch (_) {
      // Best-effort; the user can still add a relay manually in Sync settings.
    }
  }

  RemoteNode _relayNodeWithoutToken(
    RemoteNode node, {
    required String url,
    required String name,
    required DateTime now,
  }) {
    return RemoteNode(
      id: node.id,
      name: name,
      url: url,
      syncCursor: node.syncCursor,
      lastSyncAt: node.lastSyncAt,
      createdAt: node.createdAt,
      updatedAt: now,
      isActive: node.isActive,
      constitutionCompliance: node.constitutionCompliance,
    );
  }

  /// scheme://host:port for comparing relay URLs regardless of path/trailing
  /// slash. Returns the lowercased input on parse failure.
  String _relayOrigin(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.host.isEmpty) return url.trim().toLowerCase();
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme.toLowerCase()}://${uri.host.toLowerCase()}$port';
  }

  /// Best-effort: re-list the boards this DID created on each active forum host
  /// and rebuild the local board + projection + subscription for any that are
  /// missing. Board authorship is recorded host-side, but subscriptions are
  /// client-local — so after a reinstall the user would otherwise lose their own
  /// boards until manually re-subscribing via Discover.
  Future<void> _reconcileCreatedBoards() async {
    final did = widget.did;
    if (did.isEmpty) return;
    try {
      final hosts = (await _remoteNodeRepo.list())
          .where((node) => node.isActive)
          .toList();
      if (hosts.isEmpty) return;
      final existingLocalIds = (await _hostedBoardRepo.listProjections())
          .map((projection) => projection.localBoardId)
          .toSet();
      for (final host in hosts) {
        final client = ForumHostClient(baseUrl: host.url);
        try {
          final boards = await client.listBoardsCreatedBy(did);
          for (final board in boards) {
            final hostedBoardId =
                board['board_id']?.toString() ??
                board['hosted_board_id'] as String?;
            if (hostedBoardId == null || hostedBoardId.isEmpty) continue;
            final localBoardId = '${host.id}_$hostedBoardId';
            if (existingLocalIds.contains(localBoardId)) continue;
            await _restoreHostedBoard(host.id, hostedBoardId, board);
            existingLocalIds.add(localBoardId);
          }
        } catch (_) {
          // Per-host best-effort; a relay-only node 404s here — ignore.
        } finally {
          client.close();
        }
      }
    } catch (_) {
      // Best-effort; the user can still re-subscribe via Discover.
    }
  }

  Future<void> _restoreHostedBoard(
    String forumHostId,
    String hostedBoardId,
    Map<String, dynamic> board,
  ) async {
    final now = DateTime.now();
    final localBoardId = '${forumHostId}_$hostedBoardId';
    final title = board['title'] as String? ?? hostedBoardId;
    final description = board['description'] as String?;
    final localBoard = Board(
      id: localBoardId,
      slug: localBoardId,
      title: title,
      description: description,
      createdAt: now,
      updatedAt: now,
    );
    try {
      await _boardRepo.create(localBoard);
    } catch (_) {
      // Board row may already exist from a partial restore; continue.
    }
    await _hostedBoardRepo.upsertProjection(
      HostedBoardProjection(
        localBoardId: localBoardId,
        forumHostId: forumHostId,
        hostedBoardId: hostedBoardId,
        canonicalBoardUri: board['canonical_board_uri'] as String? ?? '',
        remoteSlug: board['slug'] as String? ?? hostedBoardId,
        localSlug: localBoard.slug,
        title: title,
        description: description,
        permissions: Map<String, Object?>.from(
          board['permissions'] as Map? ?? const {'read': true, 'write': true},
        ),
        postingPolicy: Map<String, Object?>.from(
          board['posting_policy'] as Map? ?? const {},
        ),
        accessPolicy: Map<String, Object?>.from(
          board['access_policy'] as Map? ?? const {},
        ),
        accessPolicyVersion: board['access_policy_version'] as int? ?? 1,
        contentVisibility: board['content_visibility'] as String? ?? 'public',
        encryptionEpoch: board['encryption_epoch'] as int? ?? 0,
        encryptionState: board['encryption_state'] as String? ?? 'disabled',
        federationPolicy: Map<String, Object?>.from(
          board['federation_policy'] as Map? ?? const {'mode': 'enabled'},
        ),
        createdAt: now,
        updatedAt: now,
      ),
    );
    await _hostedBoardRepo.upsertSubscription(
      BoardSubscription(
        subscriptionId: localBoardId,
        forumHostId: forumHostId,
        hostedBoardId: hostedBoardId,
        localBoardId: localBoardId,
        readEnabled: true,
        writeEnabled: true,
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  /// Idempotently anchors the local DID + public key with the active relay so
  /// the relay accepts the user's ops (boards, follows, profile, content). The
  /// app otherwise only anchors at registration, so a relay with a fresh DB (or
  /// a newly-pointed relay) doesn't know this DID and rejects every publish with
  /// `unknown_did`. Best-effort — failures surface when the user takes an action.
  Future<void> _ensureAnchored() async {
    final did = widget.did;
    if (did.isEmpty) return;
    try {
      await RelayIdentityBootstrapService.ensureVerified(
        did: did,
        baseUrl: AppEnvironment.atProtoBaseUrl,
        publicKeyHex: widget.publicKeyHex,
      );
    } catch (_) {
      // Best-effort; any failure is surfaced when the user performs an action.
    }
  }

  Future<void> _createBoard() async {
    final forumHosts = (await _remoteNodeRepo.list())
        .where((node) => node.isActive)
        .toList();
    if (forumHosts.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.l10n.addForumHostFirst)));
      return;
    }
    if (!mounted) return;
    final result = await showDialog<Map<String, String?>>(
      context: context,
      builder: (context) =>
          BoardFormDialog(forumHosts: forumHosts, requireForumHost: true),
    );
    if (result == null) return;
    final now = DateTime.now();
    final forumHostId = result['forumHostId'];
    final forumHost = forumHosts.firstWhere(
      (host) => host.id == forumHostId,
      orElse: () => forumHosts.first,
    );
    final title = result['title']!;
    final postingPolicy = Map<String, Object?>.from(
      jsonDecode(result['postingPolicyJson']!) as Map,
    );
    final accessPolicy = Map<String, Object?>.from(
      jsonDecode(result['accessPolicyJson']!) as Map,
    );
    final contentVisibility = result['contentVisibility']!;
    final federationPolicy = Map<String, Object?>.from(
      jsonDecode(result['federationPolicyJson']!) as Map,
    );
    final intentId = _uuid.v4();
    final createdAt = now.toUtc();
    final expiresAt = createdAt.add(const Duration(minutes: 5));
    final canonicalPayload = CreateHostedBoardIntent.canonicalPayload(
      intentId: intentId,
      authorDid: widget.did,
      targetForumHost: forumHost.url,
      title: title,
      description: result['description'],
      postingPolicy: postingPolicy.isEmpty ? null : postingPolicy,
      accessPolicy: accessPolicy,
      contentVisibility: contentVisibility,
      federationPolicy: federationPolicy,
      createdAt: createdAt,
      expiresAt: expiresAt,
    );
    try {
      final signature = await DidSignerImpl()
          .sign(utf8.encode(forumHostCanonicalJson(canonicalPayload)))
          .then((signature) => signature.hex);
      final forumHostClient = ForumHostClient(baseUrl: forumHost.url);
      final Map<String, dynamic> remoteBoard;
      try {
        remoteBoard = await forumHostClient.createHostedBoard(
          CreateHostedBoardIntent(
            intentId: intentId,
            authorDid: widget.did,
            targetForumHost: forumHost.url,
            signature: signature,
            title: title,
            description: result['description'],
            postingPolicy: postingPolicy,
            accessPolicy: accessPolicy,
            contentVisibility: contentVisibility,
            federationPolicy: federationPolicy,
            createdAt: createdAt,
            expiresAt: expiresAt,
          ),
        );
      } finally {
        forumHostClient.close();
      }
      final hostedBoardId =
          remoteBoard['board_id']?.toString() ??
          remoteBoard['hosted_board_id'] as String;
      final localBoardId = '${forumHost.id}_$hostedBoardId';
      final remoteSlug = remoteBoard['slug'] as String? ?? _slugify(title);
      final slug = _uniqueLocalBoardSlug(remoteSlug, localBoardId);
      final board = Board(
        id: localBoardId,
        slug: slug.isEmpty ? localBoardId : slug,
        title: remoteBoard['title'] as String? ?? title,
        description:
            remoteBoard['description'] as String? ?? result['description'],
        createdAt: now,
        updatedAt: now,
      );
      await _boardRepo.create(board);
      await _hostedBoardRepo.upsertProjection(
        HostedBoardProjection(
          localBoardId: board.id,
          forumHostId: forumHost.id,
          hostedBoardId: hostedBoardId,
          canonicalBoardUri: remoteBoard['canonical_board_uri'] as String,
          remoteSlug: remoteSlug,
          localSlug: board.slug,
          title: board.title,
          description: board.description,
          permissions: Map<String, Object?>.from(
            remoteBoard['permissions'] as Map? ??
                const {'read': true, 'write': true},
          ),
          postingPolicy: Map<String, Object?>.from(
            remoteBoard['posting_policy'] as Map? ?? postingPolicy,
          ),
          accessPolicy: Map<String, Object?>.from(
            remoteBoard['access_policy'] as Map? ?? accessPolicy,
          ),
          accessPolicyVersion:
              remoteBoard['access_policy_version'] as int? ?? 1,
          contentVisibility:
              remoteBoard['content_visibility'] as String? ?? contentVisibility,
          encryptionEpoch: remoteBoard['encryption_epoch'] as int? ?? 0,
          encryptionState:
              remoteBoard['encryption_state'] as String? ?? 'disabled',
          federationPolicy: Map<String, Object?>.from(
            remoteBoard['federation_policy'] as Map? ?? federationPolicy,
          ),
          createdAt: now,
          updatedAt: now,
        ),
      );
      await _hostedBoardRepo.upsertSubscription(
        BoardSubscription(
          subscriptionId: '${forumHost.id}_$hostedBoardId',
          forumHostId: forumHost.id,
          hostedBoardId: hostedBoardId,
          localBoardId: board.id,
          readEnabled: true,
          writeEnabled: true,
          createdAt: now,
          updatedAt: now,
        ),
      );
      await _loadData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.uiCopy(zh: '已建立看板「$title」', en: 'Board "$title" created'),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.uiCopy(zh: '建立看板失敗：$e', en: 'Could not create board: $e'),
          ),
        ),
      );
    }
  }

  Future<void> _createThread({
    ThreadComposerType type = ThreadComposerType.discussion,
  }) async {
    final dialogResult = await Navigator.of(context).push<Map<String, Object?>>(
      MaterialPageRoute(
        builder: (_) => ThreadComposerScreen(
          boards: _boards,
          initialBoardId: _selectedBoardId,
          authorDid: widget.did,
          db: widget.db,
          type: type,
        ),
      ),
    );
    if (dialogResult == null) return;
    final threadTitle = (dialogResult['title'] as String?)?.trim();
    final boardId = dialogResult['boardId'] as String?;
    final content = (dialogResult['content'] as String?)?.trim() ?? '';
    final crossPostTargetIds =
        (dialogResult['crossPostTargetIds'] as List?)?.cast<String>() ??
        const <String>[];
    final publicationDeferred =
        dialogResult['publicationDeferred'] as bool? ?? false;
    final poll = dialogResult['poll'] as Map<String, Object?>?;
    if (threadTitle == null ||
        threadTitle.isEmpty ||
        boardId == null ||
        boardId.isEmpty) {
      return;
    }
    final composedOps = <OpsQueueEntry>[];
    final localWrites = <Future<void> Function()>[];
    Future<void> queueComposedOp(
      OpsQueueEntry entry, {
      bool deferPublication = false,
    }) async {
      composedOps.add(entry.copyWith(status: 'awaiting_authorization'));
    }

    final now = DateTime.now();
    final thread = Thread(
      id: _uuid.v4(),
      boardId: boardId,
      title: threadTitle,
      authorId: widget.did,
      poll: poll,
      createdAt: now,
      updatedAt: now,
    );
    final projection = await _hostedBoardRepo.getProjectionByLocalBoardId(
      boardId,
    );
    localWrites.add(() async {
      await _threadRepo.create(thread);
    });

    // 建立首帖
    final post = Post(
      id: _uuid.v4(),
      threadId: thread.id,
      boardId: boardId,
      authorId: widget.did,
      content: content,
      createdAt: now,
      updatedAt: now,
      lastEditAt: now,
      parentPostId: null,
      signatureVerified: false, // becomes verified after signing succeeds
    );
    localWrites.add(() async {
      await _postRepo.create(post);
    });
    await queueComposedOp(
      projection?.contentVisibility == 'end_to_end_encrypted'
          ? await PrivateBoardOpFactory().createThread(
              board: projection!,
              authorDid: widget.did,
              entityId: thread.id,
              title: thread.title,
              createdAt: now,
            )
          : CrdtOpBuilder.createThread(
              authorDid: widget.did,
              entityId: thread.id,
              boardId: boardId,
              title: thread.title,
              poll: poll,
            ),
      deferPublication: publicationDeferred,
    );
    await queueComposedOp(
      projection?.contentVisibility == 'end_to_end_encrypted'
          ? await PrivateBoardOpFactory().createPost(
              board: projection!,
              authorDid: widget.did,
              entityId: post.id,
              threadId: thread.id,
              content: post.content,
              createdAt: now,
            )
          : CrdtOpBuilder.createPost(
              authorDid: widget.did,
              entityId: post.id,
              boardId: boardId,
              threadId: thread.id,
              content: post.content,
            ),
      deferPublication: publicationDeferred,
    );
    await widget.db.transaction(() async {
      for (final write in localWrites) {
        await write();
      }
      for (final op in composedOps) {
        await DriftOpsQueueRepository(widget.db).enqueue(op);
      }
    });
    final draftKey = dialogResult['draftKey'] as String?;
    if (draftKey != null) await ComposerDraftStore.shared.clear(draftKey);
    for (final entry in composedOps) {
      await _enqueueAndFlush(entry, deferPublication: publicationDeferred);
    }
    await _recordThreadPublicationTargets(
      threadId: thread.id,
      boardId: boardId,
      crossPostTargetIds: crossPostTargetIds,
    );
    await _loadData();
  }

  Future<void> _showCreateThreadMenu() async {
    final type = await showModalBottomSheet<ThreadComposerType>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              key: const Key('home_create_discussion_action'),
              leading: const Icon(Icons.forum_outlined),
              title: Text(context.uiCopy(zh: '新增討論', en: 'New discussion')),
              onTap: () =>
                  Navigator.of(sheetContext).pop(ThreadComposerType.discussion),
            ),
            ListTile(
              key: const Key('home_create_poll_action'),
              leading: const Icon(Icons.poll_outlined),
              title: Text(context.uiCopy(zh: '新增投票', en: 'New poll')),
              subtitle: Text(
                context.uiCopy(
                  zh: '設定投票題目與選項',
                  en: 'Set a question and voting options',
                ),
              ),
              onTap: () =>
                  Navigator.of(sheetContext).pop(ThreadComposerType.poll),
            ),
          ],
        ),
      ),
    );
    if (type != null && mounted) await _createThread(type: type);
  }

  /// Records hosted-board publication targets for a new thread (primary +
  /// selected cross-posts) and surfaces a non-blocking notice when some
  /// cross-post targets were rejected. Never blocks the primary publication.
  Future<void> _recordThreadPublicationTargets({
    required String threadId,
    required String boardId,
    required List<String> crossPostTargetIds,
  }) async {
    final service = ForumPublicationService(hostedBoards: _hostedBoardRepo);
    final result = await service.createThreadForLocalBoard(
      localDraftId: threadId,
      primaryLocalBoardId: boardId,
      crossPostTargetIds: crossPostTargetIds,
    );
    if (result == null) return;
    final failedCrossPosts = result.rejectedTargetIds
        .where(crossPostTargetIds.contains)
        .toList();
    if (failedCrossPosts.isEmpty) return;
    final titles = await service.boardTitlesForTargets(
      _boardRepo,
      failedCrossPosts,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          context.uiCopy(
            zh: '部分看板未能同時發佈：${titles.join('、')}',
            en: 'Could not cross-post to: ${titles.join(', ')}',
          ),
        ),
      ),
    );
  }

  Future<void> _enqueueAndFlush(
    OpsQueueEntry entry, {
    bool deferPublication = false,
  }) async {
    try {
      await _opsDispatchService.signAndEnqueue(entry);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.uiCopy(
                zh: '已存本機，請到傳送中心完成授權。',
                en: 'Saved locally. Complete authorization in the sending center.',
              ),
            ),
          ),
        );
      }
      return;
    }
    if (entry.entityType == 'post' && entry.opType != 'delete') {
      final post = await _postRepo.getById(entry.entityId);
      if (post != null) {
        await _postRepo.update(
          Post.fromJson({...post.toJson(), 'signatureVerified': true}),
        );
      }
    }
    if (deferPublication) return;
    unawaited(_flushPendingOps());
  }

  Future<void> _publishContentItem(
    ContentItem item,
    DistributionPreference distributionPreference,
  ) async {
    final result = await ContentPublicationService(
      contentItems: _contentItemRepo,
      publications: _publicationRepo,
      relaySettings: _nostrRelaySettingsStore,
      remoteNodes: _remoteNodeRepo,
      keyStore: _nostrKeyStore,
      signingBridge: const SchnorrSigningBridge(),
    ).publishContentItem(item, distributionPreference: distributionPreference);
    if (!mounted) return;
    if (result.published > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.syncedPublicCount(result.published)),
        ),
      );
    } else if (result.failed > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.publicQueuedRelayFailed)),
      );
    } else if (result.skippedReason == 'no_write_relays') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.noWritableNostrRelay)),
      );
    }
  }

  Future<void> _flushPendingOps() async {
    // A post remains in the local queue while offline and is delivered on the
    // next verified online transition. Do not start futile Relay requests.
    if (_networkStatusService.status != NetworkStatus.online) return;
    final activeNode = await _remoteNodeRepo.getActive();
    final service = activeNode == null
        ? _opsDispatchService
        : OpsDispatchService(
            repository: _opsQueueRepo,
            relayClient: RelayOpsClient(baseUrl: activeNode.url),
          );
    await service.flushPending();
  }

  AppSyncService _appSyncService({
    bool reuseHardwareAuthenticationContext = false,
  }) {
    final capabilities = PlatformCapabilities.current;
    final syncDidSigner = DidSignerImpl(
      reuseAuthenticationContext: reuseHardwareAuthenticationContext,
    );
    final boardAccess = BoardAccessPresentationService(
      walletRepository: DriftWalletRepository(widget.db),
      didSigner: syncDidSigner,
    );
    final boardCapabilities = <String, BoardAccessCapability>{};
    final preparedPrivateBoards = <String>{};
    final privateCrypto = PrivateBoardCryptoService();
    Future<Map<String, String>> authorizeBoard(
      HostedBoardProjection board,
      Uri requestUri,
      String action,
      String method,
    ) async {
      final cacheKey = '${board.hostedBoardId}:$action';
      var capability = boardCapabilities[cacheKey];
      if (capability == null ||
          capability.policyVersion != board.accessPolicyVersion ||
          !capability.expiresAt.isAfter(
            DateTime.now().toUtc().add(const Duration(seconds: 5)),
          )) {
        capability = await boardAccess.authorize(
          forumHost: requestUri.replace(path: '', query: null, fragment: null),
          boardId: board.hostedBoardId,
          action: action,
          reuseAuthenticationContext: reuseHardwareAuthenticationContext,
        );
        boardCapabilities[cacheKey] = capability;
      }
      final privateKey =
          '${board.hostedBoardId}:${board.encryptionEpoch}:${board.accessPolicyVersion}';
      if (action == 'read' &&
          board.contentVisibility == 'end_to_end_encrypted' &&
          !preparedPrivateBoards.contains(privateKey)) {
        final host = requestUri.replace(path: '', query: null, fragment: null);
        final keyClient = PrivateBoardKeyClient(
          forumHost: host,
          boardId: board.hostedBoardId,
          access: boardAccess,
        );
        final publicKey = await privateCrypto.ensureDeviceKey(
          board.hostedBoardId,
        );
        await keyClient.registerDevice(
          capability: capability,
          publicKeyHex: publicKey.publicKeyHex,
          reuseAuthenticationContext: reuseHardwareAuthenticationContext,
        );
        final envelope = await keyClient.currentEnvelope(
          capability: capability,
          reuseAuthenticationContext: reuseHardwareAuthenticationContext,
        );
        if (envelope.epoch != board.encryptionEpoch ||
            envelope.policyVersion != board.accessPolicyVersion) {
          throw const PrivateBoardCryptoException('stale_epoch_envelope');
        }
        await privateCrypto.unwrapEpochKey(envelope);
        preparedPrivateBoards.add(privateKey);
      }
      return boardAccess.proofHeaders(
        capability: capability,
        method: method,
        requestUri: requestUri,
        scope: action,
        reuseAuthenticationContext: reuseHardwareAuthenticationContext,
      );
    }

    return AppSyncService(
      remoteNodeRepo: _remoteNodeRepo,
      boardSyncConfigRepo: DriftBoardSyncConfigRepository(widget.db),
      hostedBoardRepo: DriftHostedBoardRepository(widget.db),
      boardRepo: _boardRepo,
      threadRepo: _threadRepo,
      postRepo: _postRepo,
      contentItemRepo: _contentItemRepo,
      publicationRepo: _publicationRepo,
      relaySettings: _nostrRelaySettingsStore,
      keyStore: _nostrKeyStore,
      followRepository: _followRepo,
      contactRepository: _contactRepo,
      didReputationRepo: _didReputationRepo,
      walletRepository: DriftWalletRepository(widget.db),
      profileCredentialPreferences:
          const SecurePublicProfileCredentialPreferenceStore(),
      followerDid: widget.did,
      notificationProjector: _notificationProjector,
      hostModerationSync: HostModerationSyncService(
        moderationRepo: store.DriftHostModerationStateRepository(widget.db),
        hostedBoardRepo: _hostedBoardRepo,
        threadRepo: _threadRepo,
        postRepo: _postRepo,
        notificationProjector: _notificationProjector,
        localDid: widget.did,
      ),
      remoteTombstoneRepository: DriftRemoteTombstoneRepository(widget.db),
      opsQueueRepo: _opsQueueRepo,
      opsDispatchService: OpsDispatchService(
        repository: _opsQueueRepo,
        signer: syncDidSigner,
      ),
      signingBridge: const SchnorrSigningBridge(),
      didSigner: syncDidSigner,
      reputationPresentationService: RelayReputationPresentationService(
        walletRepository: DriftWalletRepository(widget.db),
        reputationRepository: _didReputationRepo,
        didSigner: syncDidSigner,
      ),
      syncCapabilityService: (node) => _syncCapabilityServices.putIfAbsent(
        '${widget.did}\u0000${node.url}',
        () => SyncCapabilityService(
          baseUrl: node.url,
          holderDid: widget.did,
          platformCapabilities: capabilities,
          didSigner: syncDidSigner,
        ),
      ),
      allowIdentityWrites: capabilities.webAuthn,
      authorizeBoardRead: (board, requestUri) =>
          authorizeBoard(board, requestUri, 'read', 'GET'),
      authorizeBoardWrite: (board, requestUri) =>
          authorizeBoard(board, requestUri, 'post', 'POST'),
      selfBackfillState: const SharedPreferencesSelfBackfillStateStore(),
    );
  }

  /// Badge truth is local: the unread count comes from the device's
  /// notifications table, never a server.
  Future<void> _refreshNotificationUnread() async {
    final count = await _notificationRepo.unreadCount();
    if (!mounted || count == _notificationUnreadCount) return;
    setState(() => _notificationUnreadCount = count);
  }

  Future<void> _openNotifications() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => _buildNotifications(embedded: false)),
    );
    await _refreshNotificationUnread();
  }

  /// Notifications content, reused by the wide push and the compact 通知
  /// destination ([embedded] true — no back chrome, the bottom nav switches).
  Widget _buildNotifications({required bool embedded}) {
    return NotificationsScreen(
      db: widget.db,
      did: widget.did,
      embedded: embedded,
      messengerService: _messengerSyncService,
      onUnreadChanged: _refreshNotificationUnread,
    );
  }

  /// Settings content. The compact 我 destination uses [embedded] true (no back
  /// chrome — the bottom nav switches away); wide layouts that push it as a
  /// route pass false.
  Widget _buildSettings({required bool embedded}) {
    return SettingsHomeScreen(
      db: widget.db,
      did: widget.did,
      embedded: embedded,
      localeController: widget.localeController,
      readingPreferencesController: widget.readingPreferencesController,
      personalScreenStyle: _screenStyles[ElixTab.feed] ?? ElixScreenStyle.paper,
      forumScreenStyle: _screenStyles[ElixTab.circle] ?? ElixScreenStyle.paper,
      boardMotion: _boardMotion,
      onPersonalScreenStyleChanged: (style) =>
          unawaited(_setScreenStyle(ElixTab.feed, style)),
      onForumScreenStyleChanged: (style) =>
          unawaited(_setScreenStyle(ElixTab.circle, style)),
      onBoardMotionChanged: (motion) => unawaited(_setBoardMotion(motion)),
      onOpenPersonalBoard: () {
        // Leave the in-shell settings panel for the boards pager.
        setState(() => _dest = _ShellDest.board);
        _selectBoardSwipe(HomeBoard.personal);
      },
      onIdentityMigrated: widget.onIdentityMigrated,
    );
  }

  void _handleNetworkStatusChanged() {
    final current = _networkStatusService.status;
    final wasOnline = _lastNetworkStatus == NetworkStatus.online;
    _lastNetworkStatus = current;
    if (current != NetworkStatus.online || wasOnline) return;
    unawaited(_runAutoSyncIfConfigured());
  }

  Future<void> _runAutoSyncIfConfigured() async {
    if (_syncing) return;
    final now = DateTime.now();
    final last = _lastAutoSyncAt;
    if (last != null && now.difference(last) < const Duration(minutes: 2)) {
      return;
    }
    if (!await _hasConfiguredSyncTargets()) return;
    _lastAutoSyncAt = now;
    await _runForegroundPullIfConfigured();
    // Opening the app or regaining connectivity is not consent to create new
    // signatures. Only deliver operations the user already signed while
    // posting; other local changes stay queued for an explicit sync.
    await _flushPendingOps();
  }

  Future<void> _runForegroundPullIfConfigured() async {
    if (_pullRefreshing || _syncing) return;
    if (_networkStatusService.status != NetworkStatus.online) return;
    if (!await _hasActiveRelay()) return;
    _pullRefreshing = true;
    try {
      final runner = widget.pullRefreshRunner;
      final result = runner == null
          ? await _appSyncService().pullLatestFromRelays(
              allowBoardProofs: false,
            )
          : await runner();
      if (result.pulledActivities > 0) {
        await _loadData();
      }
    } finally {
      _pullRefreshing = false;
    }
  }

  Future<bool> _hasActiveRelay() async {
    final nodes = await _remoteNodeRepo.list();
    return nodes.any((node) => node.isActive);
  }

  Future<bool> _hasConfiguredSyncTargets() async {
    final nodes = await _remoteNodeRepo.list();
    if (nodes.any((node) => node.isActive)) return true;
    final relays = await _nostrRelaySettingsStore.list();
    return relays.any((relay) => relay.write);
  }

  Future<SyncAuthenticationSession?> _beginSyncAuthentication(
    String reason,
  ) async {
    final verifier = widget.userPresenceVerifier;
    if (verifier != null) {
      return await verifier.verify(reason: reason)
          ? const PresenceOnlySyncAuthenticationSession()
          : null;
    }
    final hardware = await HardwareAuthenticationSession.begin(
      localizedReason: reason,
    );
    if (hardware != null) return HardwareSyncAuthenticationSession(hardware);
    return await LocalDeviceUserPresenceVerifier().verify(reason: reason)
        ? const PresenceOnlySyncAuthenticationSession()
        : null;
  }

  AppSyncResult _mergePullResult(
    RelayPullSummary initialPull,
    AppSyncResult signedResult,
  ) {
    return AppSyncResult(
      pulledActivities:
          initialPull.pulledActivities + signedResult.pulledActivities,
      pullErrors: {
        ...initialPull.pullErrors,
        ...signedResult.pullErrors,
      }.toList(),
      reputationErrors: signedResult.reputationErrors,
      publishSummary: signedResult.publishSummary,
      opsSummary: signedResult.opsSummary,
    );
  }

  AppSyncResult _pullOnlyResult(RelayPullSummary pull) {
    return AppSyncResult(
      pulledActivities: pull.pulledActivities,
      pullErrors: pull.pullErrors,
      publishSummary: const PublicPublishSummary(publicItems: 0),
    );
  }

  Future<void> _runHeaderSync({
    bool showSnackBar = true,
    bool pullRemote = true,
    bool pushLocal = true,
    bool requireUserPresence = true,
  }) async {
    if (_syncing) return;
    final authenticationReason = context.uiCopy(
      zh: '即將以你的身分簽署並上傳待同步資料，或存取受保護看板。請確認由你本人操作。',
      en: 'Elix needs to sign pending sync data or access a protected board. Confirm that this is you.',
    );
    if (showSnackBar &&
        widget.syncRunner == null &&
        !await _hasConfiguredSyncTargets()) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(SubpageL10n.of(context).t('configureSyncTargets')),
        ),
      );
      return;
    }
    setState(() => _syncing = true);
    SyncAuthorizationGrant? authorizationGrant;
    try {
      final runner = widget.syncRunner;
      AppSyncResult result;
      if (runner != null) {
        // Injected runners are a test seam. A supplied verifier still exercises
        // the same short-lived authorization-window behavior.
        if (requireUserPresence && widget.userPresenceVerifier != null) {
          authorizationGrant = await _syncAuthorizationController.acquire(
            scope: widget.did,
            authenticate: () => _beginSyncAuthentication(authenticationReason),
          );
          if (authorizationGrant == null) {
            if (mounted && showSnackBar) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    context.uiCopy(
                      zh: '未完成裝置驗證，未上傳任何資料；本機資料未變更。',
                      en: 'Device authentication was not completed. Nothing was uploaded and local data was unchanged.',
                    ),
                  ),
                ),
              );
            }
            return;
          }
        }
        result = await runner();
      } else {
        // Always perform the public/read-only pull first. It does not create a
        // signature and therefore must not trigger Face ID.
        final planningService = _appSyncService();
        final initialPull = pullRemote
            ? await planningService.pullLatestFromRelays(
                allowBoardProofs: false,
              )
            : const RelayPullSummary(pulledActivities: 0);
        final requirement = requireUserPresence
            ? await planningService.authorizationRequirement(
                includeProtectedBoardReads: pullRemote,
                includeRelayWrites: pushLocal,
              )
            : const SyncAuthorizationRequirement();

        if (!requirement.isRequired) {
          result = _pullOnlyResult(initialPull);
        } else {
          authorizationGrant = await _syncAuthorizationController.acquire(
            scope: widget.did,
            authenticate: () => _beginSyncAuthentication(authenticationReason),
          );
          if (authorizationGrant == null) {
            if (initialPull.pulledActivities > 0) await _loadData();
            if (mounted && showSnackBar) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    context.uiCopy(
                      zh: '已完成公開資料拉取；未完成裝置驗證，因此未處理需簽署的同步項目。',
                      en: 'Public data was pulled. Signed sync work was skipped because device authentication was not completed.',
                    ),
                  ),
                ),
              );
            }
            return;
          }
          final signedResult =
              await _appSyncService(
                reuseHardwareAuthenticationContext:
                    authorizationGrant.reuseHardwareAuthenticationContext,
              ).syncAll(
                pullRemote: requirement.protectedBoardReads,
                pushLocal: requirement.relayWrites,
                allowBoardProofs: requirement.protectedBoardReads,
              );
          result = _mergePullResult(initialPull, signedResult);
        }
      }
      await _loadData();
      if (!mounted) return;
      if (showSnackBar) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              appSyncSummaryMessage(result, text: SubpageL10n.of(context)),
            ),
            backgroundColor: result.success
                ? null
                : Theme.of(context).colorScheme.error,
          ),
        );
      }
    } catch (error) {
      if (!mounted || !showSnackBar) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.syncFailedMessage(error.toString())),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    } finally {
      await authorizationGrant?.release();
      if (mounted) {
        setState(() => _syncing = false);
      }
    }
  }

  Future<void> _runGlobalSync() => _runHeaderSync();

  /// Opens the network DiscoverScreen so the user can find + subscribe to
  /// boards (討論區). Constructed exactly like the top-bar / Timeline entries
  /// (same deps, no onOpenBoard → board rows use DiscoverScreen's built-in
  /// subscribe flow). Reloads on return so newly-followed boards show up.
  Future<void> _openDiscover() async {
    if (MediaQuery.sizeOf(context).width < 720) {
      setState(() {
        _mobileNavigationVisible = true;
        _dest = _ShellDest.discover;
      });
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DiscoverScreen(
          db: widget.db,
          localDid: widget.did,
          client: _shellDiscoveryClient,
          onFollowCreated: () => _runHeaderSync(),
        ),
      ),
    );
    if (!mounted) return;
    await _loadData();
  }

  Future<void> _openManageBoards() async {
    await showDialog<void>(
      context: context,
      builder: (context) {
        final l10n = context.l10n;
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            return AlertDialog(
              title: Text(l10n.manageBoards),
              content: SizedBox(
                width: 400,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Hosted-board management (boards this DID created on a
                    // Forum Host) — distinct from the local/subscription list
                    // below, which stays the unsubscribe/rename surface.
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.dashboard_customize_outlined),
                      title: Text(
                        context.uiCopy(zh: '我主持的看板', en: 'Boards I host'),
                      ),
                      subtitle: Text(
                        context.uiCopy(
                          zh: '編輯你建立的託管看板',
                          en: 'Edit the hosted boards you created',
                        ),
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () {
                        Navigator.pop(context);
                        _openHostedBoards();
                      },
                    ),
                    const Divider(height: 1),
                    const SizedBox(height: 8),
                    Flexible(child: _buildManageBoardsList(setStateDialog)),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(l10n.close),
                ),
                FilledButton.icon(
                  onPressed: () async {
                    Navigator.pop(context);
                    await _createBoard();
                  },
                  icon: const Icon(Icons.add),
                  label: Text(l10n.addBoard),
                ),
              ],
            );
          },
        );
      },
    );
    await _loadData();
  }

  /// Pushes the "boards I host" management screen (hosted boards this DID
  /// created; edits go through signed update_board intents).
  Future<void> _openHostedBoards() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => HostedBoardsScreen(
          db: widget.db,
          did: widget.did,
          remoteNodeRepo: _remoteNodeRepo,
          hostedBoardRepo: _hostedBoardRepo,
          boardRepo: _boardRepo,
          onCreateBoard: _createBoard,
        ),
      ),
    );
    if (!mounted) return;
    await _loadData();
  }

  Widget _buildManageBoardsList(StateSetter setStateDialog) {
    final l10n = context.l10n;
    return _boards.isEmpty
        ? Text(l10n.noBoardsYet)
        : ListView.separated(
            shrinkWrap: true,
            itemCount: _boards.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final board = _boards[index];
              return ListTile(
                title: Text(board.title),
                subtitle: board.description != null
                    ? Text(board.description!)
                    : null,
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: context.uiCopy(zh: '編輯看板', en: 'Edit board'),
                      icon: const Icon(Icons.edit),
                      onPressed: () async {
                        final result = await showDialog<Map<String, String?>>(
                          context: context,
                          builder: (context) => BoardFormDialog(
                            initialTitle: board.title,
                            initialDescription: board.description,
                          ),
                        );
                        if (result != null) {
                          final now = DateTime.now();
                          final updatedSlug = _slugify(
                            result['title'] ?? board.title,
                          );
                          final uniqueUpdatedSlug = updatedSlug.isEmpty
                              ? board.slug
                              : _uniqueLocalBoardSlug(updatedSlug, board.id);
                          final updated = Board(
                            id: board.id,
                            slug: uniqueUpdatedSlug,
                            title: result['title'] ?? board.title,
                            description: result['description'],
                            createdAt: board.createdAt,
                            updatedAt: now,
                            isDeleted: board.isDeleted,
                          );
                          await _boardRepo.update(updated);
                          await _loadData();
                          setStateDialog(() {});
                        }
                      },
                    ),
                    IconButton(
                      tooltip: context.uiCopy(zh: '刪除看板', en: 'Delete board'),
                      icon: Icon(
                        Icons.delete,
                        color: Theme.of(context).colorScheme.error,
                      ),
                      onPressed: () async {
                        final confirm = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: Text(l10n.deleteBoard),
                            content: Text(l10n.deleteBoardConfirm(board.title)),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: Text(l10n.cancel),
                              ),
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                style: TextButton.styleFrom(
                                  foregroundColor: Theme.of(context)
                                      .colorScheme
                                      .error,
                                ),
                                child: Text(l10n.delete),
                              ),
                            ],
                          ),
                        );
                        if (confirm == true) {
                          await _boardRepo.delete(board.id);
                          // Also drop the hosted subscription so the
                          // board is truly unsubscribed (no resync).
                          await _hostedBoardRepo.removeForLocalBoard(board.id);
                          await _loadData();
                          setStateDialog(() {});
                        }
                      },
                    ),
                  ],
                ),
              );
            },
          );
  }

  String _slugify(String input) {
    return input
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
  }

  String _uniqueLocalBoardSlug(String desiredSlug, String boardId) {
    final base = desiredSlug.trim().isEmpty ? boardId : desiredSlug.trim();
    final usedByOtherId = {
      for (final board in _boards)
        if (board.id != boardId) board.slug,
    };
    if (!usedByOtherId.contains(base)) return base;

    var candidate = base;
    var attempt = 2;
    do {
      candidate = '$base-$attempt';
      attempt += 1;
    } while (usedByOtherId.contains(candidate));
    return candidate;
  }

  String _formatTimeAgo(DateTime dt) {
    final diff = DateTime.now().difference(dt);
    final l10n = context.l10n;
    if (diff.inMinutes < 1) return l10n.justNow;
    if (diff.inHours < 1) return l10n.minutesAgo(diff.inMinutes);
    if (diff.inDays < 1) return l10n.hoursAgo(diff.inHours);
    return l10n.daysAgo(diff.inDays);
  }

  bool _handleCompactScroll(ScrollNotification notification) {
    if (_dest == _ShellDest.discover ||
        notification.metrics.axis != Axis.vertical) {
      return false;
    }

    bool? shouldShow;
    if (notification.metrics.pixels <= 8) {
      shouldShow = true;
    } else if (notification is ScrollUpdateNotification) {
      final delta = notification.scrollDelta;
      if (delta != null && delta.abs() >= 0.5) {
        // Positive delta means the viewport advances into newer content: make
        // room for reading. Negative delta means the user is returning toward
        // the top: reveal navigation immediately.
        shouldShow = delta < 0;
      }
    } else if (notification is OverscrollNotification) {
      if (notification.overscroll < 0) shouldShow = true;
    }

    if (shouldShow == null) return false;
    final desiredVisibility = shouldShow;
    if (desiredVisibility != _mobileNavigationVisible) {
      setState(() => _mobileNavigationVisible = desiredVisibility);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final currentScreenStyle =
        (_screenStyles[_selectedTab] ?? ElixScreenStyle.paper).dataFor(
          MediaQuery.platformBrightnessOf(context),
        );
    // Phone layout uses the bottom icon nav (Threads-style); wide keeps the
    // sidebar + top header.
    final compactShell = MediaQuery.sizeOf(context).width < 720;
    final shell = Scaffold(
      appBar: compactShell
          ? PreferredSize(
              preferredSize: const Size.fromHeight(60),
              child: SafeArea(
                bottom: false,
                child: HomeCompactHeader(
                  colors: _dest == _ShellDest.board
                      ? currentScreenStyle
                      : ElixScreenStyle.forAppBrightness(
                          Theme.of(context).brightness,
                        ).dataFor(MediaQuery.platformBrightnessOf(context)),
                  onSearch: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          SearchScreen(db: widget.db, localDid: widget.did),
                    ),
                  ),
                  onSync: () => _runHeaderSync(),
                  syncing: _syncing,
                  unreadCount: _notificationUnreadCount,
                  notificationsActive: _dest == _ShellDest.notifications,
                  onNotifications: () {
                    setState(() {
                      _mobileNavigationVisible = true;
                      _dest = _ShellDest.notifications;
                    });
                    unawaited(_refreshNotificationUnread());
                  },
                ),
              ),
            )
          : null,
      bottomNavigationBar: compactShell
          ? AutoHidingHomeBottomBar(
              visible: _mobileNavigationVisible,
              child: HomeBottomBar(
                selectedBoard: _selectedBoard,
                boardActive: _dest == _ShellDest.board,
                meActive: _dest == _ShellDest.me,
                discoverActive: _dest == _ShellDest.discover,
                onDiscover: _openDiscover,
                onSelectBoard: (board) {
                  setState(() {
                    _mobileNavigationVisible = true;
                    _dest = _ShellDest.board;
                  });
                  if (board == HomeBoard.forum) _selectBoard(null);
                  _selectBoardSwipe(board);
                },
                onCompose: () => _selectedBoard == HomeBoard.forum
                    ? _showCreateThreadMenu()
                    : _openCompose(context),
                onProfile: () => setState(() {
                  _mobileNavigationVisible = true;
                  _dest = _ShellDest.me;
                }),
              ),
            )
          : null,
      body: SafeArea(
        child: Container(
          color: currentScreenStyle.background,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxWidth < 720;
              final mainPanel = MainPanel(
                db: widget.db,
                did: widget.did,
                localeController: widget.localeController,
                readingPreferencesController:
                    widget.readingPreferencesController,
                opsQueueRepo: _opsQueueRepo,
                opsDispatchService: _opsDispatchService,
                messengerSyncService: _messengerSyncService,
                contactAvailabilityResolver:
                    _messengerContactResolver.resolveAvailability,
                contactInputResolver: _contactResolver.resolveInput,
                hasActiveRelay: _hasActiveMessengerRelay,
                showFirstRunDiscovery: _showFirstRunDiscovery,
                firstRunDiscovery: _relayDiscovery,
                firstRunDiscoveryLoading: _relayDiscoveryLoading,
                onOpenDiscoveredForumHost: _openDiscoveredForumHost,
                onFlushPendingOps: _flushPendingOps,
                onSync: () => _runHeaderSync(),
                syncing: _syncing,
                notificationUnreadCount: _notificationUnreadCount,
                onOpenNotifications: _openNotifications,
                atProtoClient: _atProtoClient,
                onClearIdentity: widget.onClearIdentity,
                loading: _loading,
                timelineRefreshing: _refreshingTimeline,
                posts: _posts,
                followingPosts: _followingPosts,
                timelineSort: _timelineSort,
                onTimelineSortChanged: _setTimelineSort,
                onRefresh: _loadData,
                onCreateThread: _showCreateThreadMenu,
                onCreateBoard: _createBoard,
                onManageBoards: _openManageBoards,
                onDiscoverBoards: _openDiscover,
                onOpenBoard: _openBoard,
                bottomNav: compactShell,
                onOpenBoards: compact ? () => _openBoardsSheet(context) : null,
                feedFilter: _feedFilter,
                onFeedFilterChanged: _selectFeedFilter,
                personalFilter: _personalFilter,
                onPersonalFilterChanged: _selectPersonalFilter,
                hasSelectedBoard: _selectedBoardId != null,
                selectedBoardId: _selectedBoardId,
                boards: _boards,
                networkStatusService: _networkStatusService,
                pageController: _pageController,
                selectedTab: _selectedBoard == HomeBoard.personal
                    ? ElixTab.feed
                    : ElixTab.circle,
                onTabChanged: _selectTab,
                onPageChanged: _handlePageChanged,
                selectedBoard: _selectedBoard,
                onBoardChanged: _selectBoardSwipe,
                showCoachmark: _showCoachmark,
                onDismissCoachmark: _dismissCoachmark,
                onOpenCircle: (ctx, tab) => _openCircleScreen(ctx, tab),
                onComposeTap: () => _openCompose(context),
                onScreenStyleTap: () => _openScreenStyleSheet(context),
                onPersonalScreenStyleChanged: (style) =>
                    unawaited(_setScreenStyle(ElixTab.feed, style)),
                onForumScreenStyleChanged: (style) =>
                    unawaited(_setScreenStyle(ElixTab.circle, style)),
                onBoardMotionChanged: (motion) =>
                    unawaited(_setBoardMotion(motion)),
                screenStyles: _screenStyles,
                boardMotion: _boardMotion,
                selectedCircleTab: _selectedCircleTab,
                onCircleTabChanged: _selectCircleTab,
                contentItemRepository: _contentItemRepo,
                contentItems: _contentItems,
                murmurReferenceCounts: _murmurReferenceCounts,
                onContentItemsChanged: _loadData,
                onPublishContentItem: _publishContentItem,
                onStartAiAction: _startAiTransformation,
                onSummonAiForNote: ({noteId, noteTitle, noteBody}) =>
                    _startAiTransformation(
                      noteId: noteId,
                      noteTitle: noteTitle,
                      noteBody: noteBody,
                    ),
              );

              if (compact) {
                // In-shell destinations keep the bottom nav mounted.
                final destination = switch (_dest) {
                  _ShellDest.discover => DiscoverScreen(
                    db: widget.db,
                    localDid: widget.did,
                    client: _shellDiscoveryClient,
                    embedded: true,
                    onOpenSubscriptions: () {
                      setState(() => _dest = _ShellDest.board);
                      _selectBoardSwipe(HomeBoard.forum);
                    },
                    onFollowCreated: () => _runHeaderSync(),
                  ),
                  _ShellDest.notifications => _buildNotifications(
                    embedded: true,
                  ),
                  _ShellDest.me => _buildSettings(embedded: true),
                  _ShellDest.board => mainPanel,
                };
                return NotificationListener<ScrollNotification>(
                  onNotification: _handleCompactScroll,
                  child: destination,
                );
              }

              return Row(
                children: [
                  SizedBox(
                    width: 280,
                    child: HomeSidebar(
                      onDiscover: _openDiscover,
                      boards: _boards,
                      selectedBoardId: _selectedBoardId,
                      onSelectBoard: (boardId) {
                        if (boardId == null) {
                          _selectBoard(null);
                        } else {
                          _openBoard(boardId);
                        }
                      },
                      onManageBoards: _loadData,
                    ),
                  ),
                  Expanded(child: mainPanel),
                ],
              );
            },
          ),
        ),
      ),
    );
    return DesktopShortcutScope(
      onCompose: () {
        if (_selectedBoard == HomeBoard.forum) {
          unawaited(_showCreateThreadMenu());
        } else {
          _openCompose(context);
        }
      },
      // Refresh is read-only. Pulling remote data must never require a fresh
      // biometric/device ceremony or silently upload local operations.
      onRefresh: () => unawaited(
        _runHeaderSync(
          showSnackBar: false,
          pullRemote: true,
          pushLocal: false,
          requireUserPresence: false,
        ),
      ),
      child: shell,
    );
  }

  Future<void> _openBoardsSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AnsibleDesign.paper,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * 0.72,
            child: HomeSidebar(
              onDiscover: () {
                Navigator.of(sheetContext).pop();
                _openDiscover();
              },
              boards: _boards,
              selectedBoardId: _selectedBoardId,
              onSelectBoard: (boardId) {
                Navigator.of(sheetContext).pop();
                if (boardId == null) {
                  _selectBoard(null);
                } else {
                  _openBoard(boardId);
                }
              },
              onManageBoards: () {
                Navigator.of(sheetContext).pop();
                _openManageBoards();
              },
            ),
          ),
        );
      },
    );
  }
}
