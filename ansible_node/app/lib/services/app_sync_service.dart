import 'dart:convert';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_nostr/ansible_nostr.dart';
import 'package:ansible_store/ansible_store.dart';

import '../l10n/subpage_l10n.dart';
import 'canonical_identity_store.dart';
import 'content_publication_service.dart';
import 'fediverse_preferences_controller.dart';
import 'host_moderation_sync_service.dart';
import 'issuer_attestation_service.dart';
import 'notification_projector.dart';
import 'nostr_publication_service.dart';
import 'nostr_relay_settings_store.dart';
import 'ops_dispatch_service.dart';
import 'public_profile_credential_preferences.dart';
import 'relay_identity_client.dart';
import 'relay_ops_client.dart';
import 'remote_sync_service.dart';
import 'relay_reputation_presentation_service.dart';
import 'sync_capability_service.dart';
import 'self_backfill_state_store.dart';

bool isPublishableContentForDid(ContentItem item, String localDid) {
  return item.authorDid == localDid &&
      item.visibility != ContentVisibility.private &&
      !item.localOnly;
}

class AppSyncResult {
  const AppSyncResult({
    required this.pulledActivities,
    required this.publishSummary,
    this.opsSummary = const OpsDispatchSummary(),
    this.pullErrors = const [],
    this.reputationErrors = const [],
  });

  final int pulledActivities;
  final PublicPublishSummary publishSummary;
  final OpsDispatchSummary opsSummary;
  final List<String> pullErrors;
  final List<String> reputationErrors;

  bool get success =>
      pullErrors.isEmpty &&
      reputationErrors.isEmpty &&
      opsSummary.rejected == 0 &&
      opsSummary.retryPending == 0;
}

class PublicPublishSummary {
  const PublicPublishSummary({
    required this.publicItems,
    this.enqueued = 0,
    this.published = 0,
    this.failed = 0,
    this.skipped = 0,
    this.skippedReasons = const {},
    this.failureReasons = const {},
    this.errorMessage,
  });

  final int publicItems;
  final int enqueued;
  final int published;
  final int failed;
  final int skipped;
  final Set<String> skippedReasons;
  final Set<String> failureReasons;
  final String? errorMessage;
}

class RelayPullSummary {
  const RelayPullSummary({
    required this.pulledActivities,
    this.pullErrors = const [],
  });

  final int pulledActivities;
  final List<String> pullErrors;

  bool get success => pullErrors.isEmpty;
}

class SyncAuthorizationRequirement {
  const SyncAuthorizationRequirement({
    this.protectedBoardReads = false,
    this.relayWrites = false,
  });

  final bool protectedBoardReads;
  final bool relayWrites;

  bool get isRequired => protectedBoardReads || relayWrites;
}

class AppSyncService {
  AppSyncService({
    required RemoteNodeRepository remoteNodeRepo,
    required BoardSyncConfigRepository boardSyncConfigRepo,
    HostedBoardRepository? hostedBoardRepo,
    required BoardRepository boardRepo,
    required ThreadRepository threadRepo,
    required PostRepository postRepo,
    ReactionRepository? reactionRepository,
    required ContentItemRepository contentItemRepo,
    required PublicationRepository publicationRepo,
    required NostrRelaySettingsStore relaySettings,
    required NostrKeyStore keyStore,
    FollowRepository? followRepository,
    ContactRepository? contactRepository,
    DidReputationRepository? didReputationRepo,
    WalletRepository? walletRepository,
    PublicProfileCredentialPreferenceStore? profileCredentialPreferences,
    String? followerDid,
    NotificationProjector? notificationProjector,
    HostModerationSyncService? hostModerationSync,
    RemoteTombstoneRepository? remoteTombstoneRepository,
    OpsQueueRepository? opsQueueRepo,
    OpsDispatchService? opsDispatchService,
    NostrSigningBridge signingBridge = const SchnorrSigningBridge(),
    DidSigner? didSigner,
    NostrRelayClient? relayClient,
    RelayPublicationClient? relayPublicationClient,
    RelayIdentityClient? identityClient,
    RelayReputationPresentationService? reputationPresentationService,
    SyncCapabilityService Function(RemoteNode node)? syncCapabilityService,
    bool allowIdentityWrites = true,
    BoardReadAuthorization? authorizeBoardRead,
    BoardWriteAuthorization? authorizeBoardWrite,
    SelfBackfillStateStore selfBackfillState =
        const CompletedSelfBackfillStateStore(),
    FediversePreferencesStore fediversePreferencesStore =
        const SharedPreferencesFediversePreferencesStore(),
    CanonicalIdentityStore canonicalIdentityStore =
        const SecureCanonicalIdentityStore(),
    bool thinClientMode = false,
  }) : _remoteNodeRepo = remoteNodeRepo,
       _followRepository = followRepository,
       _contactRepository = contactRepository,
       _didReputationRepo = didReputationRepo,
       _walletRepository = walletRepository,
       _profileCredentialPreferences = profileCredentialPreferences,
       _followerDid = followerDid,
       _notificationProjector = notificationProjector,
       _hostModerationSync = hostModerationSync,
       _remoteTombstoneRepository = remoteTombstoneRepository,
       _opsQueueRepo = opsQueueRepo,
       _opsDispatchService = opsDispatchService,
       _boardSyncConfigRepo = boardSyncConfigRepo,
       _hostedBoardRepo = hostedBoardRepo,
       _boardRepo = boardRepo,
       _threadRepo = threadRepo,
       _postRepo = postRepo,
       _reactionRepository = reactionRepository,
       _contentItemRepo = contentItemRepo,
       _publicationRepo = publicationRepo,
       _relaySettings = relaySettings,
       _keyStore = keyStore,
       _signingBridge = signingBridge,
       _didSigner = didSigner,
       _relayClient = relayClient,
       _relayPublicationClient = relayPublicationClient,
       _identityClient = identityClient,
       _reputationPresentationService = reputationPresentationService,
       _syncCapabilityService = syncCapabilityService,
       _allowIdentityWrites = allowIdentityWrites,
       _authorizeBoardRead = authorizeBoardRead,
       _authorizeBoardWrite = authorizeBoardWrite,
       _selfBackfillState = selfBackfillState,
       _fediversePreferencesStore = fediversePreferencesStore,
       _canonicalIdentityStore = canonicalIdentityStore,
       _thinClientMode = thinClientMode;

  final bool _thinClientMode;

  final RemoteNodeRepository _remoteNodeRepo;
  final FollowRepository? _followRepository;
  final ContactRepository? _contactRepository;
  final DidReputationRepository? _didReputationRepo;
  final WalletRepository? _walletRepository;
  final PublicProfileCredentialPreferenceStore? _profileCredentialPreferences;
  final String? _followerDid;
  final NotificationProjector? _notificationProjector;
  final HostModerationSyncService? _hostModerationSync;
  final RemoteTombstoneRepository? _remoteTombstoneRepository;
  final OpsQueueRepository? _opsQueueRepo;
  final OpsDispatchService? _opsDispatchService;
  final BoardSyncConfigRepository _boardSyncConfigRepo;
  final HostedBoardRepository? _hostedBoardRepo;
  final BoardRepository _boardRepo;
  final ThreadRepository _threadRepo;
  final PostRepository _postRepo;
  final ReactionRepository? _reactionRepository;
  final ContentItemRepository _contentItemRepo;
  final PublicationRepository _publicationRepo;
  final NostrRelaySettingsStore _relaySettings;
  final NostrKeyStore _keyStore;
  final NostrSigningBridge _signingBridge;
  final DidSigner? _didSigner;
  final NostrRelayClient? _relayClient;
  final RelayPublicationClient? _relayPublicationClient;
  final RelayIdentityClient? _identityClient;
  final RelayReputationPresentationService? _reputationPresentationService;
  final SyncCapabilityService Function(RemoteNode node)? _syncCapabilityService;
  final bool _allowIdentityWrites;
  final BoardReadAuthorization? _authorizeBoardRead;
  final BoardWriteAuthorization? _authorizeBoardWrite;
  final SelfBackfillStateStore _selfBackfillState;
  final FediversePreferencesStore _fediversePreferencesStore;
  final CanonicalIdentityStore _canonicalIdentityStore;

  // Portable issuer re-verification (federation trust): one service per
  // relay node, kept for the AppSyncService lifetime so its per-DID verified
  // cache survives across sync passes.
  final Map<String, IssuerAttestationService> _attestationServices = {};

  IssuerAttestationService _attestationServiceFor(String nodeUrl) {
    return _attestationServices.putIfAbsent(
      nodeUrl,
      () => IssuerAttestationService(relayBaseUrl: nodeUrl),
    );
  }

  /// Determines whether the next explicit sync needs a fresh local
  /// user-presence grant. This is a read-only planning pass: it never creates
  /// signatures, capabilities, Relay registrations, or outbound requests.
  ///
  /// Public Relay pulls are intentionally excluded. Protected-board reads and
  /// any local Relay write remain explicit signed actions. Detection fails
  /// closed: an unexpected local repository error asks for authorization
  /// rather than silently skipping user-selected outbound work.
  Future<SyncAuthorizationRequirement> authorizationRequirement({
    bool includeProtectedBoardReads = true,
    bool includeRelayWrites = true,
    String? remoteNodeId,
  }) async {
    try {
      final protectedBoardReads =
          includeProtectedBoardReads &&
          await _hasProtectedBoardReads(remoteNodeId: remoteNodeId);
      final relayWrites =
          includeRelayWrites &&
          _allowIdentityWrites &&
          await _hasRelayWriteWork();
      return SyncAuthorizationRequirement(
        protectedBoardReads: protectedBoardReads,
        relayWrites: relayWrites,
      );
    } catch (_) {
      return SyncAuthorizationRequirement(
        protectedBoardReads: includeProtectedBoardReads,
        relayWrites: includeRelayWrites && _allowIdentityWrites,
      );
    }
  }

  Future<bool> _hasProtectedBoardReads({String? remoteNodeId}) async {
    final follows = _followRepository;
    final followerDid = _followerDid;
    if (follows != null && followerDid != null) {
      final accepted = await follows.listFollowing(
        followerDid,
        targetType: FollowTargetType.user,
      );
      for (final edge in accepted) {
        if (edge.visibility != FollowVisibility.federated) continue;
        final target = await follows.getTarget(edge.targetId);
        if ((target?.did ?? '').startsWith('did:')) return true;
      }
    }
    final hostedBoards = _hostedBoardRepo;
    if (hostedBoards == null) return false;
    final subscriptions = await hostedBoards.listSubscriptions(
      forumHostId: remoteNodeId,
    );
    if (!subscriptions.any((item) => item.readEnabled)) return false;
    final projections = await hostedBoards.listProjections(
      forumHostId: remoteNodeId,
    );
    final projectionById = {
      for (final projection in projections)
        projection.hostedBoardId: projection,
    };
    for (final subscription in subscriptions.where(
      (item) => item.readEnabled,
    )) {
      final projection = projectionById[subscription.hostedBoardId];
      if (projection == null) continue;
      if (projection.contentVisibility != 'public') return true;
      final read = projection.accessPolicy['read'];
      if (read is Map && read['requirement'] != 'public') return true;
    }
    return false;
  }

  Future<List<OpsQueueEntry>> _localOperationHistory(OpsQueueRepository queue) {
    final did = _followerDid;
    if (queue is DriftOpsQueueRepository && did != null) {
      return queue.listAuthorHistory(did);
    }
    return queue.listAll(limit: 1000000);
  }

  Future<bool> _hasRelayWriteWork() async {
    final queue = _opsQueueRepo;
    final dispatch = _opsDispatchService;
    if (queue == null || dispatch == null) return false;
    final existingOps = await _localOperationHistory(queue);
    if (existingOps.any(
      (op) => op.status == 'pending' || op.status == 'blocked',
    )) {
      return true;
    }
    if (await _hasUnsignedPublicContent(existingOps)) return true;
    if (await _hasUnpublishedFederatedFollow(existingOps)) return true;
    return _hasUnpublishedProfile(existingOps);
  }

  Future<bool> _hasUnsignedPublicContent(
    List<OpsQueueEntry> existingOps,
  ) async {
    final existingEntityIds = {for (final op in existingOps) op.entityId};
    final items = await _contentItemRepo.list();
    return items.any((item) {
      final isFeedMode =
          item.mode == ContentMode.murmur || item.mode == ContentMode.note;
      return isFeedMode &&
          (_followerDid == null ||
              isPublishableContentForDid(item, _followerDid)) &&
          item.visibility != ContentVisibility.private &&
          !item.localOnly &&
          item.status == ContentStatus.active &&
          !item.isDeleted &&
          !existingEntityIds.contains(item.id);
    });
  }

  Future<bool> _hasUnpublishedFederatedFollow(
    List<OpsQueueEntry> existingOps,
  ) async {
    final follows = _followRepository;
    final followerDid = _followerDid;
    if (follows == null || followerDid == null || followerDid.isEmpty) {
      return false;
    }
    final desired = <String>{};
    final edges = await follows.listOutbound(
      followerDid,
      targetType: FollowTargetType.user,
    );
    for (final edge in edges.where(
      (item) =>
          (item.status == FollowStatus.pending ||
              item.status == FollowStatus.accepted) &&
          item.visibility == FollowVisibility.federated,
    )) {
      final target = await follows.getTarget(edge.targetId);
      final did = target?.did ?? target?.canonicalUri;
      if (did != null && did.isNotEmpty) desired.add(did);
    }
    final latest = <String, OpsQueueEntry>{};
    for (final op in existingOps.where((item) => item.entityType == 'follow')) {
      final previous = latest[op.entityId];
      if (previous == null || op.createdAt.isAfter(previous.createdAt)) {
        latest[op.entityId] = op;
      }
    }
    if (desired.any((did) => latest[did]?.opType != 'insert')) return true;
    return latest.entries.any(
      (entry) => entry.value.opType == 'insert' && !desired.contains(entry.key),
    );
  }

  Future<bool> _hasUnpublishedProfile(List<OpsQueueEntry> existingOps) async {
    final contacts = _contactRepository;
    final did = _followerDid;
    if (contacts == null || did == null || did.isEmpty) return false;
    final self = await contacts.contactForDid(did);
    final handle = _blank(self?.handle);
    final displayName = _blank(self?.displayName);
    final avatarUrl = _blank(self?.avatarUrl);
    final credentialTypes = await _selectedPublicCredentialTypes();

    OpsQueueEntry? latest;
    for (final op in existingOps.where(
      (item) => item.entityType == 'profile',
    )) {
      if (latest == null || op.createdAt.isAfter(latest.createdAt)) {
        latest = op;
      }
    }
    if (latest == null) {
      return handle != null ||
          displayName != null ||
          (credentialTypes?.isNotEmpty ?? false);
    }
    final previous = CrdtOpBuilder.decodePayload(latest.payload);
    return _blank(previous['handle'] as String?) != handle ||
        _blank(previous['displayName'] as String?) != displayName ||
        _blank(previous['avatarUrl'] as String?) != avatarUrl ||
        (credentialTypes != null &&
            !_sameStringList(previous['credentialTypes'], credentialTypes));
  }

  Future<AppSyncResult> syncAll({
    bool pullRemote = true,
    bool pushLocal = true,
    bool allowBoardProofs = true,
  }) async {
    // V3 Thin Client freezes local Drift/SQLite delta sync & OpsQueue dispatch.
    if (_thinClientMode) {
      return const AppSyncResult(
        pulledActivities: 0,
        publishSummary: PublicPublishSummary(publicItems: 0),
      );
    }
    final reputationErrors = <String>[];
    final capabilities = <String, String>{};
    var opsSummary = const OpsDispatchSummary();
    final effectivePushLocal = pushLocal && _allowIdentityWrites;
    if (allowBoardProofs || effectivePushLocal) {
      final nodes = await _remoteNodeRepo.list();
      for (final node in nodes.where((item) => item.isActive)) {
        try {
          final capabilityService = _syncCapabilityService;
          if (capabilityService != null) {
            capabilities[node.id] = (await capabilityService(
              node,
            ).authorize()).token;
          }
        } on Object catch (error) {
          reputationErrors.add('${node.name}: $error');
        }
      }
    }
    final pullSummary = pullRemote
        ? await pullLatestFromRelays(
            allowBoardProofs: allowBoardProofs,
            syncCapabilities: capabilities,
          )
        : const RelayPullSummary(pulledActivities: 0);

    if (effectivePushLocal) {
      final presenter = _reputationPresentationService;
      final holderDid = _followerDid;
      if (presenter != null && holderDid != null) {
        final nodes = await _remoteNodeRepo.list();
        for (final node in nodes.where((item) => item.isActive)) {
          try {
            await presenter.present(holderDid: holderDid, node: node);
          } on Object catch (error) {
            reputationErrors.add('${node.name}: $error');
          }
        }
      }
      await _enqueueLocalRelayOps();
      final activeNode = await _remoteNodeRepo.getActive();
      if (activeNode != null) {
        opsSummary = await _flushLocalOpsTo(
          activeNode,
          accessToken: capabilities[activeNode.id],
        );
      }
    }
    // Synchronisation is confined to the Relay operation stream.  External
    // distribution (ActivityPub and Nostr) is a separate, user-initiated
    // action: its availability or delivery outcome must never make Relay
    // synchronisation look failed or trigger an unexpected publication.
    final publishSummary = PublicPublishSummary(
      publicItems: 0,
      skippedReasons: pushLocal && !effectivePushLocal
          ? const {'webauthnUnavailable'}
          : const {'externalPublicationSeparate'},
    );
    return AppSyncResult(
      pulledActivities: pullSummary.pulledActivities,
      pullErrors: pullSummary.pullErrors,
      reputationErrors: reputationErrors,
      publishSummary: publishSummary,
      opsSummary: opsSummary,
    );
  }

  /// Sends the locally queued Relay operation stream to [node]. This is an
  /// explicit Relay-sync boundary: only public or unlisted, non-local content
  /// is enqueued; private content remains on-device. It deliberately does not
  /// invoke ActivityPub or Nostr publication, whose consent and delivery
  /// lifecycle are separate from Relay sync.
  Future<OpsDispatchSummary> pushLocalOpsTo(
    RemoteNode node, {
    String? accessToken,
  }) async {
    if (!_allowIdentityWrites) return const OpsDispatchSummary();

    await _enqueueLocalRelayOps();
    return _flushLocalOpsTo(node, accessToken: accessToken);
  }

  Future<OpsDispatchSummary> retryLocalOpTo(
    RemoteNode node,
    OpsQueueEntry entry, {
    String? accessToken,
  }) async {
    final queue = _opsQueueRepo;
    if (queue case final DriftOpsQueueRepository drift) {
      final fresh = await drift.deliveryOp(entry.opId);
      if (fresh == null) return const OpsDispatchSummary();
      entry = fresh;
    }
    if (queue == null ||
        !_allowIdentityWrites ||
        entry.authorDid != _followerDid ||
        ['synced', 'cancelled', 'rejected'].contains(entry.status)) {
      return const OpsDispatchSummary();
    }
    final service = OpsDispatchService(
      repository: queue,
      signer: _didSigner,
      relayClient: RelayOpsClient(
        baseUrl: node.url,
        accessToken: accessToken,
        requestHeaders: _boardWriteHeaders,
      ),
    );
    final signed =
        entry.signature.isEmpty || entry.status == 'awaiting_authorization'
        ? await service.sign(entry)
        : entry;
    final pending = signed.copyWith(status: 'pending');
    if (queue is DriftOpsQueueRepository) {
      if (!await queue.prepareRetry(pending)) return const OpsDispatchSummary();
    } else {
      await queue.enqueue(pending);
    }
    return service.dispatchEntries([pending]);
  }

  Future<void> _enqueueLocalRelayOps() async {
    final queue = _opsQueueRepo;
    if (queue != null) {
      final service = OpsDispatchService(repository: queue, signer: _didSigner);
      for (final entry in await _localOperationHistory(queue)) {
        if (entry.authorDid == _followerDid &&
            entry.status == 'awaiting_authorization') {
          final signed = (await service.sign(
            entry,
          )).copyWith(status: 'pending');
          if (queue is DriftOpsQueueRepository) {
            await queue.prepareRetry(signed);
          } else {
            await queue.enqueue(signed);
          }
        }
      }
    }
    await _enqueuePublicContentOps();
    await _enqueueFederatedFollowOps();
    await _enqueueProfileOp();
  }

  Future<OpsDispatchSummary> _flushLocalOpsTo(
    RemoteNode node, {
    String? accessToken,
  }) async {
    final queue = _opsQueueRepo;
    if (queue == null) return const OpsDispatchSummary();

    // A manual sync is an explicit retry boundary. Policy-blocked local
    // content remains on-device and is retried only here, after credentials
    // or the board policy may have changed.
    await queue.retryBlocked();
    return OpsDispatchService(
      repository: queue,
      signer: _didSigner,
      relayClient: RelayOpsClient(
        baseUrl: node.url,
        accessToken: accessToken,
        requestHeaders: _boardWriteHeaders,
      ),
    ).flushPending();
  }

  Future<Map<String, String>> _boardWriteHeaders(
    OpsQueueEntry entry,
    Uri requestUri,
  ) async {
    final authorize = _authorizeBoardWrite;
    final hostedBoards = _hostedBoardRepo;
    if (authorize == null || hostedBoards == null) return const {};
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(base64Decode(entry.payload)));
    } on Object {
      return const {};
    }
    if (decoded is! Map || decoded['boardId'] is! String) return const {};
    final rawBoardId = decoded['boardId'] as String;
    final projections = await hostedBoards.listProjections();
    HostedBoardProjection? projection;
    for (final candidate in projections) {
      if (rawBoardId == candidate.hostedBoardId ||
          rawBoardId.endsWith('_${candidate.hostedBoardId}')) {
        projection = candidate;
        break;
      }
    }
    if (projection == null) return const {};
    final post = projection.accessPolicy['post'];
    if (post is! Map ||
        post['requirement'] == 'public' ||
        post['requirement'] == 'posting_policy') {
      return const {};
    }
    return authorize(projection, requestUri);
  }

  /// Enqueues relay ops for the user's public/unlisted murmur and note content
  /// so it propagates through the op stream into followers' feeds. Idempotent:
  /// an entity that already has an op (any status) is skipped. Best-effort —
  /// failures never break the rest of the sync. Flushing the queue is the
  /// existing ops-dispatch responsibility.
  Future<int> _enqueuePublicContentOps() async {
    final dispatch = _opsDispatchService;
    final queue = _opsQueueRepo;
    if (dispatch == null || queue == null) return 0;

    try {
      final items = (await _contentItemRepo.list()).where((item) {
        final isFeedMode =
            item.mode == ContentMode.murmur || item.mode == ContentMode.note;
        return isFeedMode &&
            (_followerDid == null ||
                isPublishableContentForDid(item, _followerDid)) &&
            item.visibility != ContentVisibility.private &&
            !item.localOnly &&
            item.status == ContentStatus.active &&
            !item.isDeleted;
      }).toList();
      if (items.isEmpty) return 0;

      final existingEntityIds = {
        for (final op in await _localOperationHistory(queue)) op.entityId,
      };

      var enqueued = 0;
      for (final item in items) {
        if (existingEntityIds.contains(item.id)) continue;
        final entry = item.mode == ContentMode.note
            ? CrdtOpBuilder.createNote(
                authorDid: item.authorDid,
                entityId: item.id,
                body: item.body,
                title: item.title,
                visibility: item.visibility.name,
                publishedAt: item.publishedAt,
                contentCreatedAt: item.createdAt,
              )
            : CrdtOpBuilder.createMurmur(
                authorDid: item.authorDid,
                entityId: item.id,
                text: item.body,
                visibility: item.visibility.name,
                publishedAt: item.publishedAt,
                contentCreatedAt: item.createdAt,
              );
        await dispatch.signAndEnqueue(entry);
        await _contentItemRepo.update(item.copyWith(signatureVerified: true));
        enqueued += 1;
      }
      return enqueued;
    } catch (_) {
      // Best-effort: never let op enqueueing break sync.
      return 0;
    }
  }

  /// Enqueues relay ops announcing the user's **federated** follow edges so the
  /// AppView can build its follow graph and fan content out to this reader's home
  /// timeline. Only federated follows are published; `localOnly` follows never
  /// leave the device. Converges to the current edge set: a target whose latest
  /// published follow op no longer matches its desired state gets an
  /// insert/delete op. Best-effort — never breaks the rest of sync.
  Future<int> _enqueueFederatedFollowOps() async {
    final dispatch = _opsDispatchService;
    final queue = _opsQueueRepo;
    final follows = _followRepository;
    final followerDid = _followerDid;
    if (dispatch == null ||
        queue == null ||
        follows == null ||
        followerDid == null ||
        followerDid.isEmpty) {
      return 0;
    }

    try {
      final edges = await follows.listOutbound(
        followerDid,
        targetType: FollowTargetType.user,
      );

      // Pending native edges are signed follow requests. Acceptance arrives
      // separately as a target-authored FollowGrantCredential.
      final desired = <String>{};
      for (final edge in edges.where(
        (e) =>
            (e.status == FollowStatus.pending ||
                e.status == FollowStatus.accepted) &&
            e.visibility == FollowVisibility.federated,
      )) {
        final target = await follows.getTarget(edge.targetId);
        final did = target?.did ?? target?.canonicalUri;
        if (did != null && did.isNotEmpty) desired.add(did);
      }

      // Latest published follow-op type per target (entityId == targetDid).
      final latestOp = <String, OpsQueueEntry>{};
      for (final op in await _localOperationHistory(queue)) {
        if (op.entityType != 'follow') continue;
        final prev = latestOp[op.entityId];
        if (prev == null || op.createdAt.isAfter(prev.createdAt)) {
          latestOp[op.entityId] = op;
        }
      }

      var enqueued = 0;

      // Follow: desired targets whose latest op is not an active insert.
      for (final did in desired) {
        if (latestOp[did]?.opType == 'insert') continue;
        await dispatch.signAndEnqueue(
          CrdtOpBuilder.createFollow(followerDid: followerDid, targetDid: did),
        );
        enqueued += 1;
      }

      // Unfollow: previously-followed targets no longer desired.
      for (final entry in latestOp.entries) {
        if (entry.value.opType == 'insert' && !desired.contains(entry.key)) {
          await dispatch.signAndEnqueue(
            CrdtOpBuilder.deleteFollow(
              followerDid: followerDid,
              targetDid: entry.key,
            ),
          );
          enqueued += 1;
        }
      }

      return enqueued;
    } catch (_) {
      // Best-effort: never let follow-op enqueueing break sync.
      return 0;
    }
  }

  /// Publishes the user's own **public** profile (handle / display name / avatar)
  /// as a `profile` op so they are findable in the actor directory. Only the
  /// public subset of the self ContactRecord is published; re-publishes only when
  /// that subset changes. Best-effort.
  Future<int> _enqueueProfileOp() async {
    final dispatch = _opsDispatchService;
    final queue = _opsQueueRepo;
    final contacts = _contactRepository;
    final did = _followerDid;
    if (dispatch == null ||
        queue == null ||
        contacts == null ||
        did == null ||
        did.isEmpty) {
      return 0;
    }

    try {
      final self = await contacts.contactForDid(did);

      final canonical = await _canonicalIdentityStore.load();
      final canonicalHandle = canonical?.did == did
          ? _blank(canonical!.handle)
          : null;
      final handle = canonicalHandle ?? _blank(self?.handle);
      final displayName = _blank(self?.displayName);
      final avatarUrl = _blank(self?.avatarUrl);
      final selectedCredentialTypes = await _selectedPublicCredentialTypes();

      // Skip if the last published profile already matches the public subset.
      OpsQueueEntry? latest;
      for (final op in await _localOperationHistory(queue)) {
        if (op.entityType != 'profile') continue;
        if (latest == null || op.createdAt.isAfter(latest.createdAt)) {
          latest = op;
        }
      }
      final previous = latest == null
          ? null
          : CrdtOpBuilder.decodePayload(latest.payload);
      // A sync surface without Wallet/preferences access must preserve the
      // last explicit disclosure state. Only an available preference source
      // returning an empty list means the user deliberately removed badges.
      final credentialTypes =
          selectedCredentialTypes ??
          _normalizedStringList(previous?['credentialTypes']);
      // Nothing public to announce yet and no earlier profile to retract.
      if (latest == null &&
          handle == null &&
          displayName == null &&
          credentialTypes.isEmpty) {
        return 0;
      }
      if (latest != null) {
        if (_blank(previous?['handle'] as String?) == handle &&
            _blank(previous?['displayName'] as String?) == displayName &&
            _blank(previous?['avatarUrl'] as String?) == avatarUrl &&
            _sameStringList(previous?['credentialTypes'], credentialTypes)) {
          return 0;
        }
      }

      await dispatch.signAndEnqueue(
        CrdtOpBuilder.createProfile(
          authorDid: did,
          handle: handle,
          displayName: displayName,
          avatarUrl: avatarUrl,
          credentialTypes: credentialTypes,
        ),
      );
      return 1;
    } catch (_) {
      // Best-effort: never let profile publishing break sync.
      return 0;
    }
  }

  static String? _blank(String? value) {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    return trimmed;
  }

  Future<List<String>?> _selectedPublicCredentialTypes() async {
    final wallet = _walletRepository;
    final preferences = _profileCredentialPreferences;
    final did = _followerDid;
    if (wallet == null || preferences == null || did == null || did.isEmpty) {
      return null;
    }
    final selected = await preferences.selectedCredentialIds(did);
    if (selected.isEmpty) return const <String>[];
    final now = DateTime.now();
    final types =
        (await wallet.listCredentials())
            .where(
              (credential) =>
                  selected.contains(credential.credentialId) &&
                  credential.status == WalletCredentialStatus.active &&
                  credential.validUntil.isAfter(now) &&
                  isPublicProfileCredentialType(credential.credentialType),
            )
            .map((credential) => credential.credentialType)
            .toSet()
            .toList()
          ..sort();
    return types;
  }

  static bool _sameStringList(Object? raw, List<String> expected) {
    final actual = _normalizedStringList(raw);
    return actual.length == expected.length &&
        actual.indexed.every((entry) => entry.$2 == expected[entry.$1]);
  }

  static List<String> _normalizedStringList(Object? raw) {
    return raw is List
        ? (raw.whereType<String>().toSet().toList()..sort())
        : <String>[];
  }

  /// Read-only refreshes must not mint a new protected-board proof. Callers
  /// enable [allowBoardProofs] only after explicit user-presence consent.
  Future<RelayPullSummary> pullLatestFromRelays({
    bool allowBoardProofs = true,
    Map<String, String> syncCapabilities = const {},
  }) async {
    if (_thinClientMode) {
      return const RelayPullSummary(pulledActivities: 0);
    }
    final nodes = await _remoteNodeRepo.list();
    var pulledActivities = 0;
    final pullErrors = <String>[];
    for (final node in nodes.where((node) => node.isActive)) {
      final client = RelayApiClient(baseUrl: node.url);
      final capability = syncCapabilities[node.id] ?? node.accessToken;
      if (capability != null) {
        client.setAccessToken(capability);
      }
      final result = await RemoteSyncService(
        remoteNodeRepo: _remoteNodeRepo,
        boardSyncConfigRepo: _boardSyncConfigRepo,
        hostedBoardRepo: _hostedBoardRepo,
        boardRepo: _boardRepo,
        threadRepo: _threadRepo,
        postRepo: _postRepo,
        reactionRepository: _reactionRepository,
        followRepository: _followRepository,
        contentItemRepo: _contentItemRepo,
        didReputationRepo: _didReputationRepo,
        followerDid: _followerDid,
        allowFollowerReads: syncCapabilities.containsKey(node.id),
        notificationProjector: _notificationProjector,
        remoteTombstoneRepository: _remoteTombstoneRepository,
        issuerAttestationService: _attestationServiceFor(node.url),
        identityClient: _identityClient,
        authorizeBoardRead: allowBoardProofs ? _authorizeBoardRead : null,
        selfBackfillState: _selfBackfillState,
      ).syncFromNode(client, node, requireBoardSyncConfig: false);
      if (result.success) {
        pulledActivities += result.activitiesProcessed;
      } else {
        pullErrors.add('${node.name}: ${result.errorMessage}');
      }
      // After the node's op pull: refresh the host moderation overlay for
      // its subscribed hosted boards. Strictly best-effort — the service
      // swallows its own errors, and the extra guard here keeps any future
      // surprise from ever failing a sync pass.
      try {
        await _hostModerationSync?.syncForNode(node);
      } catch (_) {
        // Never let the moderation overlay break sync.
      }
    }
    return RelayPullSummary(
      pulledActivities: pulledActivities,
      pullErrors: pullErrors,
    );
  }

  Future<PublicPublishSummary> publishPublicContent({
    Map<String, String> syncCapabilities = const {},
  }) async {
    final publicItems = (await _contentItemRepo.list())
        .where(
          (item) => _followerDid == null
              ? item.visibility != ContentVisibility.private && !item.localOnly
              : isPublishableContentForDid(item, _followerDid),
        )
        .toList();
    if (publicItems.isEmpty) {
      return const PublicPublishSummary(publicItems: 0);
    }

    final distributionPreference = await _configuredDistributionPreference();
    if (distributionPreference == DistributionPreference.localOnly) {
      return PublicPublishSummary(
        publicItems: publicItems.length,
        skipped: publicItems.length,
        skippedReasons: const {'localOnly'},
      );
    }

    final activeNode = await _remoteNodeRepo.getActive();
    final publicationClient =
        _relayPublicationClient ??
        HttpRelayPublicationClient(
          accessToken: activeNode == null
              ? null
              : syncCapabilities[activeNode.id],
        );
    final service = ContentPublicationService(
      contentItems: _contentItemRepo,
      publications: _publicationRepo,
      relaySettings: _relaySettings,
      remoteNodes: _remoteNodeRepo,
      keyStore: _keyStore,
      signingBridge: _signingBridge,
      didSigner: _didSigner,
      relayClient: _relayClient,
      relayPublicationClient: publicationClient,
    );

    var published = 0;
    var failed = 0;
    var enqueued = 0;
    var skipped = 0;
    final skippedReasons = <String>{};
    final failureReasons = <String>{};
    for (final item in publicItems) {
      final result = await service.publishContentItem(
        item,
        distributionPreference: distributionPreference,
      );
      published += result.published;
      failed += result.failed;
      enqueued += result.enqueued;
      failureReasons.addAll(result.errors);
      if (result.enqueued == 0 && result.published == 0 && result.failed == 0) {
        skipped += 1;
        if (result.skippedReason != null) {
          skippedReasons.add(result.skippedReason!);
        }
      }
    }

    return PublicPublishSummary(
      publicItems: publicItems.length,
      enqueued: enqueued,
      published: published,
      failed: failed,
      skipped: skipped,
      skippedReasons: skippedReasons,
      failureReasons: failureReasons,
    );
  }

  Future<DistributionPreference> _configuredDistributionPreference() async {
    final nostrRelays = await _relaySettings.list();
    final hasNostr = nostrRelays.any((relay) => relay.write);
    final did = _followerDid;
    final activityPubEnabled =
        did != null && (await _fediversePreferencesStore.load(did)).enabled;
    if (hasNostr && activityPubEnabled) {
      return DistributionPreference.nostrAndActivityPub;
    }
    if (hasNostr) return DistributionPreference.nostr;
    if (activityPubEnabled) return DistributionPreference.activityPub;
    return DistributionPreference.localOnly;
  }
}

Future<PublicPublishSummary> bestEffortPublicPublish(
  Future<PublicPublishSummary> Function() publish,
) async {
  try {
    return await publish();
  } catch (error) {
    return PublicPublishSummary(
      publicItems: 0,
      failed: 1,
      errorMessage: error.toString(),
    );
  }
}

String publicPublishSummaryMessage(
  PublicPublishSummary summary, {
  SubpageL10n text = const SubpageL10n('en'),
}) {
  if (summary.errorMessage != null) {
    return text.f('publishFailed', {'error': summary.errorMessage!});
  }
  if (summary.publicItems == 0) {
    return text.t('publishNoPublic');
  }
  if (summary.enqueued == 0 && summary.published == 0 && summary.failed == 0) {
    final reasons = summary.skippedReasons.isEmpty
        ? text.t('publishNoNewTargetsReason')
        : summary.skippedReasons.join(', ');
    return text.f('publishNoNewTargets', {'reasons': reasons});
  }
  if (summary.failed > 0 && summary.failureReasons.isNotEmpty) {
    return text.f('publishResultReason', {
      'published': summary.published,
      'enqueued': summary.enqueued,
      'failed': summary.failed,
      'reason': summary.failureReasons.first,
    });
  }
  return text.f('publishResult', {
    'published': summary.published,
    'enqueued': summary.enqueued,
    'failed': summary.failed,
  });
}

String appSyncSummaryMessage(
  AppSyncResult result, {
  SubpageL10n text = const SubpageL10n('en'),
}) {
  var message = text.f('syncAllComplete', {'count': result.pulledActivities});
  if (result.pullErrors.isNotEmpty) {
    message += text.f('syncAllPullErrors', {
      'errors': result.pullErrors.join('; '),
    });
  }
  if (result.reputationErrors.isNotEmpty) {
    message += text.f('syncAllCredentialErrors', {
      'errors': result.reputationErrors.join('; '),
    });
  }
  if (result.opsSummary.hasActivity) {
    message += text.f('syncAllOpsSummary', {
      'sent': result.opsSummary.sent,
      'rejected': result.opsSummary.rejected,
      'retry': result.opsSummary.retryPending,
      'reason':
          result.opsSummary.retryReason ??
          (result.opsSummary.rejectionReasons.isNotEmpty
              ? result.opsSummary.rejectionReasons.join('; ')
              : text.t('syncAllOpsUnknownReason')),
    });
  }
  return message;
}
