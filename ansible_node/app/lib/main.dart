import 'screens/public_browse_screen.dart';
import 'screens/public_content_screen.dart';
import 'services/discovery_client.dart';
import 'dart:async';
import 'dart:io';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:app_links/app_links.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'config/app_environment.dart';
import 'l10n/app_l10n.dart';
import 'l10n/app_localizations.dart';
import 'screens/home_shell.dart';
import 'widgets/global_sync_shortcut.dart';
import 'screens/identity_backup_screen.dart'; // Backup blob creation (nag-once)
import 'screens/edit_profile_screen.dart';
import 'screens/onboarding_backup_step_screen.dart'; // Post-registration backup + initial anchor
import 'screens/onboarding_intro_screen.dart';
import 'screens/passkeys_registration_screen.dart'; // V2.0: Passkeys registration
// Public browsing is available to every build.
import 'screens/posts_view_screen.dart';
import 'screens/recovery_wizard_screen.dart'; // Restore-from-backup recovery
import 'screens/threads_list_screen.dart';
import 'screens/terms_acceptance_screen.dart';
import 'screens/v3_thin_client_shell.dart';
import 'screens/web_session_approval_screen.dart';
import 'services/identity_anchor_service.dart';
import 'services/recovery_readiness_store.dart';
import 'services/relay_anchor_client.dart';
import 'services/secure_device_key_store.dart';
import 'services/platform_capabilities.dart';
import 'services/app_locale_controller.dart';
import 'services/backup_policy_service.dart';
import 'services/canonical_identity_store.dart';
import 'services/local_identity_reset_service.dart';
import 'services/elix_content_link.dart';
import 'services/elix_content_router.dart';
import 'services/error_reporter.dart';
import 'services/reading_preferences_controller.dart';
import 'services/relay_identity_client.dart';
import 'services/terms_acceptance_store.dart';
import 'theme/elix_screen_style.dart';
import 'services/web_session_approval_client.dart';
import 'services/web_session_grant_service.dart';
import 'theme/ansible_design.dart';

final ElixThemeController themeController = ElixThemeController.shared;
final ValueNotifier<String> _bootstrapStage = ValueNotifier<String>(
  'Starting Elix',
);

void main() {
  // Route every uncaught error through the single ErrorReporter seam. By
  // default this only logs (no telemetry); an operator can install a real
  // backend once via `ErrorReporter.instance = ...` (see error_reporter.dart).
  // Framework errors (build/layout/paint) and async/platform errors both flow
  // here, so there is one place to plug in crash reporting.
  runZonedGuarded(_bootstrap, (error, stack) {
    ErrorReporter.instance.report(error, stack, fatal: true, context: 'zone');
  });
}

Future<void> _bootstrap() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Flutter framework errors (widget build/layout exceptions): keep the default
  // console dump in debug, and forward to the reporter for potential upload.
  final previousOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    previousOnError?.call(details);
    ErrorReporter.instance.report(
      details.exception,
      details.stack,
      context: 'flutter',
    );
  };

  // Uncaught errors that reach the platform dispatcher (e.g. from platform
  // channels / microtasks outside a guarded zone). Returning true marks them
  // handled so they don't also crash the isolate.
  PlatformDispatcher.instance.onError = (error, stack) {
    ErrorReporter.instance.report(
      error,
      stack,
      fatal: true,
      context: 'platform',
    );
    return true;
  };

  try {
    // Mount a Flutter frame before touching native identity/storage bridges.
    // Otherwise a stalled platform call leaves iOS displaying the static
    // launch storyboard forever, with no indication of which stage is stuck.
    runApp(const _BootstrapProgressApp());
    await WidgetsBinding.instance.endOfFrame.timeout(
      const Duration(seconds: 5),
      onTimeout: () {},
    );

    // V3 Phase 1 Thin Client mode: skip Rust FFI & Drift SQLite business sync
    // completely and boot directly into the stateless AppView/Relay shell.
    if (AppEnvironment.useV3ThinClient) {
      await _runBootstrapStage(
        'Loading appearance',
        themeController.load,
        timeout: const Duration(seconds: 10),
      );
      runApp(const V3ThinClientApp());
      return;
    }

    AppEnvironment.validateRuntimeReadiness(
      isReleaseBuild: kReleaseMode,
      usesDevelopmentRustBridge: !AppEnvironment.hasRealRustBridge,
    );

    // Initialise the Rust native library (Ed25519, did:key, signing).
    // initRustBridge() picks the right loader per platform: iOS resolves the
    // statically-linked symbols from the process, others open the dynamic lib.
    await _runBootstrapStage(
      'Initializing secure identity runtime',
      initRustBridge,
      timeout: const Duration(seconds: 20),
    );
    await _runBootstrapStage(
      'Loading local identity',
      _resetLocalIdentityIfRequested,
      timeout: const Duration(seconds: 15),
    );

    // Load persisted theme before the first frame.
    await _runBootstrapStage(
      'Loading appearance',
      themeController.load,
      timeout: const Duration(seconds: 10),
    );

    // Initialise local SQLite store (Drift schema v7).
    // No username/password — identity is DID-based.
    final storagePaths = await _runBootstrapStage(
      'Preparing local-first storage',
      BackupPolicyService().prepareStorage,
      timeout: const Duration(seconds: 15),
    );
    final db = await _runBootstrapStage(
      'Opening local database',
      () => _openAppDatabase(storagePaths: storagePaths),
      timeout: const Duration(seconds: 15),
    );

    final capabilities = PlatformCapabilities.current;
    runApp(
      MyApp(
        db: db,
        webSessionLinks: capabilities.appLinks
            ? AppLinks().uriLinkStream
            : const Stream<Uri>.empty(),
      ),
    );
  } catch (error, stack) {
    // A failure before runApp() otherwise shows a blank screen with no clue.
    // Surface it on-device so startup problems are diagnosable, and report it.
    ErrorReporter.instance.report(
      error,
      stack,
      fatal: true,
      context: 'startup',
    );
    runApp(_BootErrorApp(error: error, stack: stack));
  }
}

Future<T> _runBootstrapStage<T>(
  String stage,
  Future<T> Function() operation, {
  required Duration timeout,
}) async {
  _bootstrapStage.value = stage;
  // Give the progress frame a chance to paint before invoking a native bridge.
  await Future<void>.delayed(Duration.zero);
  try {
    return await operation().timeout(timeout);
  } on TimeoutException {
    throw TimeoutException('$stage timed out', timeout);
  }
}

class _BootstrapProgressApp extends StatelessWidget {
  const _BootstrapProgressApp();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: AnsibleDesign.darkPaper,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Elix',
                    style: TextStyle(
                      fontFamily: AnsibleDesign.display,
                      color: AnsibleDesign.darkOchre,
                      fontSize: 44,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -1.2,
                    ),
                  ),
                  const SizedBox(height: 28),
                  const SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AnsibleDesign.darkOchre,
                    ),
                  ),
                  const SizedBox(height: 20),
                  ValueListenableBuilder<String>(
                    valueListenable: _bootstrapStage,
                    builder: (context, stage, child) => Text(
                      stage,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontFamily: AnsibleDesign.sans,
                        color: AnsibleDesign.darkInkMuted,
                        fontSize: 15,
                      ),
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

/// Minimal app shown when startup fails before the real UI can mount.
class _BootErrorApp extends StatelessWidget {
  final Object error;
  final StackTrace stack;
  const _BootErrorApp({required this.error, required this.stack});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: AnsibleDesign.darkPaperDeep,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Startup failed',
                    style: TextStyle(
                      fontFamily: AnsibleDesign.display,
                      color: AnsibleDesign.darkEmber,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SelectableText(
                    '$error',
                    style: const TextStyle(
                      color: AnsibleDesign.darkInk,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SelectableText(
                    '$stack',
                    style: const TextStyle(
                      color: AnsibleDesign.darkInkMuted,
                      fontSize: 11,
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

Future<AppDatabase> _openAppDatabase({BackupPolicyPaths? storagePaths}) async {
  final dbFolder =
      storagePaths?.canonicalDirectory ??
      await getApplicationSupportDirectory();
  await dbFolder.create(recursive: true);
  final file = File(p.join(dbFolder.path, 'ansible.db'));
  return AppDatabase(NativeDatabase.createInBackground(file));
}

Future<void> _resetLocalIdentityIfRequested() async {
  const reset = AppEnvironment.resetLocalIdentityOnStart;
  if (!reset) return;

  await LocalIdentityResetService().eraseLocalIdentity();
}

class MyApp extends StatefulWidget {
  final AppDatabase db;
  final DidManager? didManager;
  final DidPlcManager? didPlcManager;
  final CanonicalIdentityStore? canonicalIdentityStore;
  final DidSigner? didSigner;
  final AppLocaleController? localeController;
  final ReadingPreferencesController? readingPreferencesController;
  final TermsAcceptanceStore? termsAcceptanceStore;
  final Stream<Uri>? webSessionLinks;
  // ignore: unused_field — kept for V1 test-injection compatibility; V2.0 uses AtProtoClient
  final RelayIdentityClient? relayIdentityClient;

  /// Board shown on launch (forwarded to [HomeShell]). Defaults to the Timeline.
  final HomeBoard initialBoard;

  /// Test seam for the Google Play review-only public-content entry point.
  /// Production configuration controls this unless a widget test overrides it.
  final bool? googlePlayReviewAccessEnabled;

  const MyApp({
    super.key,
    required this.db,
    this.didManager,
    this.didPlcManager,
    this.canonicalIdentityStore,
    this.didSigner,
    this.localeController,
    this.readingPreferencesController,
    this.termsAcceptanceStore,
    this.webSessionLinks,
    this.relayIdentityClient,
    this.initialBoard = HomeBoard.timeline,
    this.googlePlayReviewAccessEnabled,
  });

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  // Identity state: null = not anchored, non-null = DID string
  String? _anchoredDid;
  String? _anchoredPublicKeyHex;
  List<String> _identityAliases = const [];
  bool _loadingIdentity = true;
  bool _loadingTerms = true;
  bool _termsAccepted = false;
  // First-run: show the onboarding intro (Welcome/Promise) before the passkey
  // ("first key") screen.
  bool _introDone = false;
  late final DidManager _didManager;
  late final DidPlcManager _didPlcManager;
  late final CanonicalIdentityStore _canonicalIdentityStore;
  late final AppLocaleController _localeController;
  late final bool _ownsLocaleController;
  late final ReadingPreferencesController _readingPreferencesController;
  late final TermsAcceptanceStore _termsAcceptanceStore;
  late final bool _ownsReadingPreferencesController;
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _scaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();
  final _globalSyncController = ElixGlobalSyncController();
  StreamSubscription<Uri>? _webSessionLinkSubscription;

  @override
  void initState() {
    super.initState();
    _didManager = widget.didManager ?? DidManagerImpl();
    _didPlcManager = widget.didPlcManager ?? DidPlcManagerImpl();
    _canonicalIdentityStore =
        widget.canonicalIdentityStore ?? const SecureCanonicalIdentityStore();
    _localeController = widget.localeController ?? AppLocaleController();
    _ownsLocaleController = widget.localeController == null;
    _readingPreferencesController =
        widget.readingPreferencesController ?? ReadingPreferencesController();
    _termsAcceptanceStore =
        widget.termsAcceptanceStore ?? const TermsAcceptanceStore();
    _ownsReadingPreferencesController =
        widget.readingPreferencesController == null;
    _localeController.load();
    _readingPreferencesController.load();
    _loadPersistedIdentity();
    _loadTermsAcceptance();
    _webSessionLinkSubscription = widget.webSessionLinks?.listen(
      _handleWebSessionLink,
    );
  }

  Future<void> _loadTermsAcceptance() async {
    final accepted = await _termsAcceptanceStore.hasAcceptedCurrent();
    if (!mounted) return;
    setState(() {
      _termsAccepted = accepted;
      _loadingTerms = false;
    });
  }

  void _acceptTerms() {
    setState(() => _termsAccepted = true);
  }

  @override
  void dispose() {
    if (_ownsLocaleController) {
      _localeController.dispose();
    }
    if (_ownsReadingPreferencesController) {
      _readingPreferencesController.dispose();
    }
    _webSessionLinkSubscription?.cancel();
    _globalSyncController.dispose();
    super.dispose();
  }

  void _showSyncUnavailable() {
    _scaffoldMessengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text(
          _localeController.locale?.languageCode == 'zh'
              ? '建立本機身分後即可同步；目前未上傳任何資料。'
              : 'Create a local identity before syncing. Nothing was uploaded.',
        ),
      ),
    );
  }

  void _handleWebSessionLink(Uri uri) {
    if (_isMobileMoicaCallbackLink(uri)) {
      return;
    }

    // Outbound sharing loop (PM review finding #2): a tapped Elix board/thread
    // link opens the app and routes to that content.
    final contentRef = ElixContentLink.parse(
      uri,
      allowLocalHttp: !AppEnvironment.isProduction,
    );
    if (contentRef != null) {
      unawaited(_handleContentLink(contentRef));
      return;
    }

    WebSessionApprovalLink link;
    try {
      link = WebSessionApprovalLink.parse(
        uri,
        allowedRelayOrigins: const {AppEnvironment.defaultRelayBaseUrl},
        allowLocalHttp: !AppEnvironment.isProduction,
      );
    } catch (_) {
      _showWebSessionMessage('Invalid web session request.');
      return;
    }

    final did = _anchoredDid;
    if (did == null) {
      _showWebSessionMessage(
        'Create an app identity before approving web sessions.',
      );
      return;
    }

    _navigatorKey.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) => WebSessionApprovalScreen(
          challengeId: link.challengeId,
          currentDid: did,
          client: WebSessionApprovalClient(baseUrl: link.relayOrigin),
        ),
      ),
    );
  }

  /// Resolves an inbound Elix content link against the local store and routes
  /// to the matching screen. Content that is not available locally surfaces a
  /// graceful message rather than a dead end.
  Future<void> _handleContentLink(ElixContentRef ref) async {
    final resolution = await ElixContentRouter(widget.db).resolve(ref);
    if (!mounted) return;
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    final screenStyle = ElixScreenStyle.forAppBrightness(
      Theme.of(navigator.context).brightness,
    );

    switch (resolution) {
      case ResolvedThread(:final thread):
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => PostsViewScreen(
              db: widget.db,
              thread: thread,
              authorDid: _anchoredDid,
              screenStyle: screenStyle,
            ),
          ),
        );
      case ResolvedBoard(:final board):
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => ThreadsListScreen(
              db: widget.db,
              board: board,
              localDid: _anchoredDid,
              screenStyle: screenStyle,
            ),
          ),
        );
      case ContentUnavailable():
        if (ref.isThread || ref.isStandalone) {
          final post = DiscoveredPost(
            entityType: ref.kind,
            entityId: ref.threadId!,
            authorDid: '',
            payload: const {},
            boardId: ref.isThread ? ref.boardId : null,
            threadId: ref.isThread ? ref.threadId : null,
          );
          final client = DiscoveryClient(appViewBaseUrl: '');
          await navigator.push(
            MaterialPageRoute<void>(
              builder: (_) => PublicContentScreen(
                post: post,
                client: client,
                db: widget.db,
                localDid: _anchoredDid,
                onInteract: _anchoredDid == null
                    ? () {
                        _pendingPublicPost = post;
                        navigator.popUntil((route) => route.isFirst);
                        setState(() => _introDone = true);
                      }
                    : null,
              ),
            ),
          );
          client.close();
        } else {
          _showContentUnavailableMessage();
        }
    }
  }

  void _showContentUnavailableMessage() {
    final context = _navigatorKey.currentContext;
    final message = context != null
        ? context.uiCopy(
            zh: '這個連結指向的內容尚未同步到這台裝置',
            en: 'That link points to content not yet on this device',
          )
        : 'That link points to content not yet on this device';
    _showWebSessionMessage(message);
  }

  bool _isMobileMoicaCallbackLink(Uri uri) {
    return uri.scheme == 'trisaura' &&
        uri.host == 'mobilemoica' &&
        (uri.path == '/callback' || uri.path.startsWith('/callback/'));
  }

  void _showWebSessionMessage(String message) {
    _scaffoldMessengerKey.currentState?.showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _loadPersistedIdentity() async {
    try {
      // Canonical did:elix is the source of truth. Guard its own load so a
      // missing/unavailable store falls through to the legacy DID managers
      // rather than aborting the whole identity load.
      CanonicalIdentity? canonical;
      try {
        canonical = await _canonicalIdentityStore.load();
      } catch (_) {
        canonical = null;
      }
      if (canonical != null) {
        final c = canonical;
        if (!mounted) return;
        setState(() {
          _anchoredDid = c.did;
          _anchoredPublicKeyHex = c.publicKeyHex;
          _identityAliases = c.legacyDids;
          _loadingIdentity = false;
        });
        unawaited(_maybeNagForBackup());
        return;
      }

      // Legacy fallback: pre-did:elix accounts (did:plc stub / did:key).
      final plcDid = await _didPlcManager.loadDid();
      final ownedDid = plcDid == null ? await _didManager.load() : null;
      if (!mounted) return;
      setState(() {
        _anchoredDid = plcDid?.did ?? ownedDid?.did;
        _anchoredPublicKeyHex = plcDid?.publicKeyHex ?? ownedDid?.publicKeyHex;
        _identityAliases = const [];
        _loadingIdentity = false;
      });
      // recovery design Task 2 "nag-once": a user who skipped the at-creation
      // backup gets re-prompted on a later launch (exactly once). Never blocks
      // the app — it is a soft prompt opened over the home shell.
      unawaited(_maybeNagForBackup());
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _anchoredDid = null;
        _anchoredPublicKeyHex = null;
        _identityAliases = const [];
        _loadingIdentity = false;
      });
    }
  }

  // After the v2 challenge-anchor succeeds (handle claimed), route through the
  // onboarding backup step rather than straight into the app. The backup step
  // (a) publishes the initial self-certifying anchor and (b) strongly offers a
  // skippable backup, then completes into the app via [_completeOnboarding].
  IdentityAnchorService _buildAnchorService() {
    return IdentityAnchorService(
      relayClient: RelayAnchorClient(),
      anchorRepository: DriftIdentityAnchorRepository(widget.db),
      deviceKeyStore: const SecureDeviceKeyStore(),
      readinessStore: const SharedPreferencesRecoveryReadinessStore(),
    );
  }

  void _handleRegistered(String did, String handle) {
    // recovery design Task 2 + 3: present the onboarding backup step (which
    // publishes the initial anchor + offers the backup) before entering the app.
    _navigatorKey.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) => OnboardingBackupStepScreen(
          did: did,
          handle: handle,
          anchorService: _buildAnchorService(),
          canonicalIdentityStore: _canonicalIdentityStore,
          onComplete: _completeOnboarding,
        ),
      ),
    );
  }

  DiscoveredPost? _pendingPublicPost;

  void _completeOnboarding(String did) {
    // Pop the onboarding backup step (if still on the stack) and enter the app.
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    setState(() {
      _anchoredDid = did;
      _identityAliases = const [];
    });
    // Being listed in Discover is an explicit, skippable choice. Offer it at
    // onboarding instead of requiring a user to discover a Settings subpage.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final navigator = _navigatorKey.currentState;
      if (navigator == null) return;
      final pending = _pendingPublicPost;
      if (pending != null) {
        _pendingPublicPost = null;
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => PublicContentScreen(
              post: pending,
              db: widget.db,
              localDid: did,
              client: DiscoveryClient(
                appViewBaseUrl: '',
                relayBaseUrl: AppEnvironment.socialRelayBaseUrl,
              ),
            ),
          ),
        );
        return;
      }
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) =>
              EditProfileScreen(db: widget.db, did: did, isOnboarding: true),
        ),
      );
    });
  }

  /// Nag-once: if the user skipped the at-creation backup, open the backup
  /// screen once over the home shell on this launch (then never again).
  Future<void> _maybeNagForBackup() async {
    final did = _anchoredDid;
    if (did == null) return;
    const store = SharedPreferencesRecoveryReadinessStore();
    if (!await store.shouldNagForBackup()) return;
    await store.markNagShown();
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => IdentityBackupScreen(
          did: did,
          identityPrivateKeyHex: () =>
              const FlutterSecureStorage().read(key: 'ansible_did_private_key'),
          readinessStore: store,
        ),
      ),
    );
  }

  Future<void> _installRecoveredKey(String privateKeyHex) {
    return const FlutterSecureStorage().write(
      key: 'ansible_did_private_key',
      value: privateKeyHex,
    );
  }

  void _openRecoveryWizard() {
    _navigatorKey.currentState?.push(
      MaterialPageRoute<void>(
        builder: (_) => RecoveryWizardScreen(
          service: _buildAnchorService(),
          installRecoveredKey: _installRecoveredKey,
          // Recover INTO the recovered account (same DID, same handle): enter
          // the app exactly as a fresh registration would, no new account.
          onRecovered: (did) {
            _navigatorKey.currentState?.popUntil((route) => route.isFirst);
            setState(() => _anchoredDid = did);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        _localeController,
        themeController,
        _readingPreferencesController,
      ]),
      builder: (context, _) {
        return MaterialApp(
          navigatorKey: _navigatorKey,
          scaffoldMessengerKey: _scaffoldMessengerKey,
          title: AnsibleDesign.brandName,
          theme: AnsibleDesign.theme(),
          darkTheme: AnsibleDesign.darkTheme(),
          themeMode: themeController.mode,
          locale: _localeController.locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          builder: (context, child) {
            final mediaQuery = MediaQuery.of(context);
            final effectiveScale = mediaQuery.textScaler.scale(
              _readingPreferencesController.textScaleFactor,
            );
            final scaledMediaQuery = mediaQuery.copyWith(
              textScaler: TextScaler.linear(effectiveScale),
            );
            final topInset = scaledMediaQuery.padding.top;
            return MediaQuery(
              data: scaledMediaQuery.copyWith(
                padding: scaledMediaQuery.padding.copyWith(top: 0),
              ),
              child: ColoredBox(
                color: Theme.of(context).scaffoldBackgroundColor,
                child: Column(
                  children: [
                    SizedBox(height: topInset),
                    ElixGlobalSyncShortcutRow(
                      controller: _globalSyncController,
                      onUnavailable: _showSyncUnavailable,
                    ),
                    Expanded(child: child ?? const SizedBox.shrink()),
                  ],
                ),
              ),
            );
          },
          home: _loadingIdentity || _loadingTerms
              ? const Scaffold(body: Center(child: CircularProgressIndicator()))
              : _anchoredDid != null
              ? !_termsAccepted
                    ? TermsAcceptanceScreen(
                        store: _termsAcceptanceStore,
                        onAccepted: _acceptTerms,
                      )
                    : HomeShell(
                        key: ValueKey(_anchoredDid),
                        db: widget.db,
                        did: _anchoredDid!,
                        publicKeyHex: _anchoredPublicKeyHex,
                        identityAliases: _identityAliases,
                        onIdentityMigrated: (identity) {
                          setState(() {
                            _anchoredDid = identity.did;
                            _anchoredPublicKeyHex = identity.publicKeyHex;
                            _identityAliases = identity.legacyDids;
                          });
                        },
                        localeController: _localeController,
                        readingPreferencesController:
                            _readingPreferencesController,
                        onClearIdentity: () =>
                            setState(() => _anchoredDid = null),
                        initialBoard: widget.initialBoard,
                        globalSyncController: _globalSyncController,
                      )
              : _introDone && !_termsAccepted
              ? TermsAcceptanceScreen(
                  store: _termsAcceptanceStore,
                  onAccepted: _acceptTerms,
                )
              : _introDone
              ? PasskeysRegistrationScreen(
                  onRegistered: _handleRegistered,
                  onRecoverExistingAccount: _openRecoveryWizard,
                )
              : OnboardingIntroScreen(
                  onContinue: () => setState(() => _introDone = true),
                  reviewPublicContent: () => _navigatorKey.currentState?.push(
                    MaterialPageRoute<void>(
                      builder: (_) => PublicBrowseScreen(
                        onRegister: (post) {
                          _pendingPublicPost = post;
                          _navigatorKey.currentState?.popUntil(
                            (route) => route.isFirst,
                          );
                          setState(() => _introDone = true);
                        },
                      ),
                    ),
                  ),
                ),
        );
      },
    );
  }
}
