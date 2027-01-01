import 'dart:io';
import 'dart:convert';

import 'package:ansible_node/config/app_environment.dart';
import 'package:ansible_node/l10n/drafts_copy.dart';
import 'package:ansible_node/services/composer_draft_store.dart';
import 'package:ansible_node/screens/v3_draft_recovery_ui.dart';
import 'package:ansible_node/screens/v3_public_composer.dart';
import 'package:ansible_node/services/terms_acceptance_store.dart';
import 'package:ansible_node/services/v3_draft_recovery.dart';
import 'package:ansible_node/services/v3_drafts_client.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'v3_native_lifecycle_test.dart' as fixture;

class Backend {
  Map<String, dynamic> settings = {'configured': false, 'enabled': false};
  final drafts = <String, Map<String, dynamic>>{};
  final envelopes = <Map<String, dynamic>>[];
  String? keyId;
  int generation = 0;
  int? consentFailure;
  int? draftFailure;
  bool envelopeFailure = false;

  Future<http.Response?> handle(http.Request r) async {
    final path = r.url.path;
    final body = r.body.isEmpty
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(jsonDecode(r.body) as Map);
    if (path == '/api/v3/draft-sync') {
      if (consentFailure != null) {
        return fixture.jsonResponse({
          'error': 'draft_sync_not_enabled',
        }, consentFailure!);
      }
      if (r.method == 'PUT') {
        if (body['only_if_unset'] == true && settings['configured'] == true) {
          return fixture.jsonResponse(settings);
        }
        final enabled = body['enabled'] == true;
        settings = {
          'configured': true,
          'enabled': enabled,
          'consent_version': 'v1',
          'updated_at': '2027-01-01T00:00:00Z',
        };
        if (!enabled) {
          drafts.clear();
          if (body['delete_envelopes'] == true) {
            envelopes.clear();
            keyId = null;
            generation = 0;
          }
        }
      }
      return fixture.jsonResponse(settings);
    }
    if (path == '/api/v3/draft-keys') {
      return fixture.jsonResponse(keyState());
    }
    if (path.startsWith('/api/v3/draft-keys/envelopes/')) {
      if (r.method == 'DELETE') {
        throw StateError('Recovery envelopes must be replaced atomically');
      }
      if (envelopeFailure) {
        return fixture.jsonResponse({'error': 'internal_error'}, 500);
      }
      keyId = body['key_id'] as String;
      if (generation == 0) generation = 1;
      final id = path.split('/').last;
      if (body['replace_existing'] == true) {
        final index = envelopes.indexWhere((e) => e['envelope_id'] == id);
        if (index < 0 ||
            envelopes[index]['nonce'] != body['previous_envelope_nonce']) {
          return fixture.jsonResponse({
            'error': 'draft_key_generation_conflict',
          }, 409);
        }
        envelopes.removeAt(index);
      }
      envelopes.add({
        ...body,
        'envelope_id': path.split('/').last,
        'generation': generation,
      });
      return fixture.jsonResponse(keyState());
    }
    if (path == '/api/v3/drafts') {
      return fixture.jsonResponse({
        'drafts': drafts.values.toList(),
        'next_cursor': null,
      });
    }
    if (path.startsWith('/api/v3/drafts/')) {
      final id = path.split('/').last;
      if (r.method == 'DELETE') {
        drafts.remove(id);
        return fixture.jsonResponse({});
      }
      if (draftFailure != null || settings['enabled'] != true) {
        return fixture.jsonResponse({
          'error': 'draft_sync_not_enabled',
        }, draftFailure ?? 403);
      }
      final draft = <String, dynamic>{
        'id': id,
        'kind': body['kind'],
        'envelope': body['envelope'],
        'revision': ((drafts[id]?['revision'] as int?) ?? 0) + 1,
      };
      drafts[id] = draft;
      return fixture.jsonResponse({'draft': draft});
    }
    return null;
  }

  Map<String, dynamic> keyState() => {
    'generation': generation,
    'key_id': keyId,
    'envelopes': envelopes,
  };
}

Future<List<int>> fastDerive(String code, List<int> salt) async {
  final hash = await Sha256().hash([...utf8.encode(code), ...salt]);
  return hash.bytes;
}

void main() {
  late Backend backend;
  late fixture.Harness h;

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      TermsAcceptanceStore.preferenceKey: TermsAcceptanceStore.currentVersion,
    });
    backend = Backend();
    h = fixture.Harness(
      serverDrafts: true,
      draftRecoveryCrypto: const V3DraftRecoveryCrypto(derive: fastDerive),
    );
    h.tier = 2;
    h.override = backend.handle;
  });

  tearDown(() => h.dispose());

  Future<void> settle() async {
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Iterable<http.Request> consentWrites() => h.requests.where(
    (r) => r.url.path == '/api/v3/draft-sync' && r.method == 'PUT',
  );

  test('build flag remains off by default', () {
    expect(AppEnvironment.enableServerDrafts, isFalse);
  });

  test('signed-in account automatically enables unset sync', () async {
    await h.login();
    await settle();
    expect(h.service.isServerDraftsActive, isTrue);
    expect(consentWrites(), hasLength(1));
    final body = jsonDecode(consentWrites().single.body) as Map;
    expect(body['enabled'], isTrue);
    expect(body['only_if_unset'], isTrue);
    expect(body['expected_author_did'], fixture.alice);
    expect(await h.service.draftKeyStore.load(fixture.alice), isNotNull);
    expect(h.service.draftRecoveryStatus, V3DraftRecoveryStatus.missing);
  });

  test('explicitly disabled account stays disabled after sign-in', () async {
    backend.settings = {
      'configured': true,
      'enabled': false,
      'consent_version': 'v1',
    };
    await h.login();
    await settle();
    expect(h.service.isServerDraftsActive, isFalse);
    expect(consentWrites(), isEmpty);
    expect(await h.service.draftKeyStore.load(fixture.alice), isNull);
  });

  test('parses legacy unset and disabled consent responses', () {
    expect(V3DraftSyncSettings.fromJson({'enabled': false}).isUnset, isTrue);
    expect(V3DraftSyncSettings.fromJson({'enabled': null}).isUnset, isTrue);
    expect(
      V3DraftSyncSettings.fromJson({'enabled': false, 'consent_version': 'v1'})
          .isUnset,
      isFalse,
    );
    expect(
      () => V3DraftSyncSettings.fromJson({}),
      throwsA(isA<V3DraftsException>()),
    );
  });

  test('disabled build flag makes no draft requests', () async {
    final off = fixture.Harness(serverDrafts: false);
    off.override = backend.handle;
    await off.login();
    await settle();
    expect(off.service.isServerDraftsActive, isFalse);
    expect(
      off.requests.where((r) => r.url.path.startsWith('/api/v3/draft')),
      isEmpty,
    );
    off.dispose();
  });

  test('403 consent failure is not retried automatically', () async {
    backend.consentFailure = 403;
    await h.login();
    await settle();
    expect(h.service.isServerDraftsActive, isFalse);
    expect(h.service.serverDraftsError, 'draft_sync_not_enabled');
    final count = h.requests
        .where((r) => r.url.path == '/api/v3/draft-sync')
        .length;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(
      h.requests.where((r) => r.url.path == '/api/v3/draft-sync').length,
      count,
    );
    backend.consentFailure = null;
    expect(await h.service.retryServerDraftSync(), isTrue);
  });

  test(
    'recovery code wraps the key and restores it on another device',
    () async {
      await h.login();
      await settle();
      final original = await h.service.draftKeyStore.load(fixture.alice);
      final code = h.service.generateDraftRecoveryCode();
      await h.service.saveDraftRecoveryCode(code);
      expect(h.service.draftRecoveryStatus, V3DraftRecoveryStatus.configured);
      expect(jsonEncode(backend.envelopes), isNot(contains(code)));

      await h.service.draftKeyStore.delete(fixture.alice);
      await h.service.refreshDraftRecovery();
      expect(h.service.draftRecoveryStatus, V3DraftRecoveryStatus.locked);
      await expectLater(
        h.service.unlockDraftsWithRecoveryCode(
          '00000-00000-00000-00000-00000-0',
        ),
        throwsA(anything),
      );
      expect(await h.service.draftKeyStore.load(fixture.alice), isNull);
      await h.service.unlockDraftsWithRecoveryCode(code.toLowerCase());
      final restored = await h.service.draftKeyStore.load(fixture.alice);
      expect(restored!.keyId, original!.keyId);
      expect(restored.keyBytes, original.keyBytes);
    },
  );

  test(
    'production Recovery Code uses Argon2id and binds the account',
    () async {
      final key = await h.service.draftKeyStore.ensure(fixture.alice);
      const crypto = V3DraftRecoveryCrypto();
      final code = h.service.generateDraftRecoveryCode();
      final empty = V3DraftKeyState.fromJson(backend.keyState());
      final wrapped = await crypto.wrap(
        did: fixture.alice,
        key: key,
        recoveryCode: code,
        server: empty,
      );
      final server = V3DraftKeyState.fromJson({
        'generation': 1,
        'key_id': key.keyId,
        'envelopes': [
          {...wrapped.body, 'envelope_id': wrapped.envelopeId, 'generation': 1},
        ],
      });
      final restored = await crypto.unwrap(
        did: fixture.alice,
        server: server,
        recoveryCode: code,
      );
      expect(restored.keyBytes, key.keyBytes);
    },
  );

  Future<void> openComposer(WidgetTester tester) async {
    await tester.runAsync(() async {
      await h.login();
      await settle();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: V3PublicComposer(
            service: h.service,
            boards: const [],
            initialType: 'murmur',
          ),
        ),
      ),
    );
    await tester.runAsync(settle);
    await tester.pumpAndSettle();
  }

  Future<void> saveText(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const Key('v3_compose_content')), text);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.runAsync(settle);
    await tester.pump(const Duration(seconds: 2));
    await tester.runAsync(settle);
    await tester.pump();
  }

  testWidgets('skipping recovery allows writing and encrypted sync', (
    tester,
  ) async {
    await openComposer(tester);
    expect(find.byKey(const Key('v3_draft_recovery_prompt')), findsOneWidget);
    expect(
      find.byKey(const Key('v3_draft_recovery_skip_explanation')),
      findsOneWidget,
    );
    await tester.ensureVisible(find.byKey(const Key('v3_draft_recovery_skip')));
    await tester.tap(find.byKey(const Key('v3_draft_recovery_skip')));
    await tester.runAsync(settle);
    await tester.pump();
    expect(
      find.text(draftsCopyZh['drafts.recovery.skippedWarning']!),
      findsOneWidget,
    );

    await saveText(tester, 'default encrypted draft');
    expect(backend.drafts, hasLength(1));
    expect(
      jsonEncode(backend.drafts.values.toList()),
      isNot(contains('default encrypted draft')),
    );
    expect(find.text('已加密同步'), findsOneWidget);
    final details = find.byKey(const Key('v3_draft_status_details'));
    final detailText = draftsCopyZh['drafts.privacy.syncedDetail']!;
    expect(find.text(detailText), findsNothing);
    await tester.ensureVisible(details);
    await tester.tap(details);
    await tester.pumpAndSettle();
    expect(find.text(detailText), findsOneWidget);
    await tester.tap(find.text('伺服器看得到什麼？'));
    await tester.pumpAndSettle();
    expect(find.text(draftsCopyZh['drafts.privacy.metadata']!), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('403 during upload keeps local draft and pauses sync', (
    tester,
  ) async {
    await openComposer(tester);
    backend.draftFailure = 403;
    await saveText(tester, 'keep this locally');
    expect(h.service.isServerDraftsActive, isFalse);
    final local = await tester.runAsync(
      () => h.service.localDraftStore.listForAccount(fixture.alice),
    );
    expect(local!.single.body, 'keep this locally');
    final before = h.requests
        .where(
          (r) => r.method == 'PUT' && r.url.path.startsWith('/api/v3/drafts/'),
        )
        .length;
    await saveText(tester, 'keep this locally too');
    final after = h.requests
        .where(
          (r) => r.method == 'PUT' && r.url.path.startsWith('/api/v3/drafts/'),
        )
        .length;
    expect(after, before);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('settings disable requires confirmation and keeps local copy', (
    tester,
  ) async {
    await openComposer(tester);
    await tester.runAsync(
      () => h.service.saveDraftRecoveryCode(
        h.service.generateDraftRecoveryCode(),
      ),
    );
    await saveText(tester, 'retain after disabling');
    expect(backend.drafts, hasLength(1));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [V3DraftSyncSettingsSection(service: h.service)],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => h.service.localDraftStore.listForAccount(fixture.alice).then((
        records,
      ) async {
        for (final record in records) {
          await h.service.localDraftStore.delete(fixture.alice, record.id);
        }
      }),
    );

    final toggle = find.byKey(const Key('v3_server_drafts_opt_in'));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(h.service.isServerDraftsActive, isTrue);
    expect(backend.drafts, hasLength(1));

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('v3_draft_sync_disable_confirm')));
      await settle();
      await settle();
    });
    await tester.pumpAndSettle();

    for (var i = 0; i < 5 && backend.drafts.isNotEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(settle);
    }
    expect(h.service.isServerDraftsActive, isFalse);
    expect(backend.drafts, isEmpty);
    expect(backend.envelopes, isEmpty);
    final last = jsonDecode(consentWrites().last.body) as Map;
    expect(last['delete_envelopes'], isTrue);
    final local = await tester.runAsync(
      () => h.service.localDraftStore.listForAccount(fixture.alice),
    );
    expect(local!.single.body, 'retain after disabling');
    expect(local.single.dirty, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  Future<void> pumpWork(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(settle);
    }
    await tester.pumpAndSettle();
  }

  Future<void> openSettings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [V3DraftSyncSettingsSection(service: h.service)],
          ),
        ),
      ),
    );
    await tester.runAsync(settle);
    await tester.pumpAndSettle();
  }

  testWidgets('settings sets up, copies, and regenerates Recovery Code', (
    tester,
  ) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.runAsync(() async {
      await h.login();
      await settle();
      await h.service.skipDraftRecovery();
    });
    await openSettings(tester);
    final row = find.byKey(const Key('v3_settings_recovery_code'));
    expect(find.text('未設定'), findsOneWidget);
    await tester.tap(row);
    await tester.pump();

    String shown() => tester
        .widget<SelectableText>(find.byKey(const Key('v3_draft_recovery_code')))
        .data!;
    final first = shown();
    final finish = find.byKey(const Key('v3_draft_recovery_save'));
    final confirm = find.byKey(const Key('v3_draft_recovery_confirm'));
    expect(tester.widget<TextButton>(finish).onPressed, isNull);
    await tester.tap(find.byKey(const Key('v3_draft_recovery_copy')));
    await tester.pump();
    expect(copied, first);
    expect(find.text('已複製'), findsOneWidget);
    expect(backend.envelopes, isEmpty);

    await tester.tap(confirm);
    await tester.pump();
    await tester.tap(finish);
    await pumpWork(tester);
    expect(backend.envelopes, hasLength(1));
    expect(find.text('已設定'), findsOneWidget);
    final old = Map<String, dynamic>.from(backend.envelopes.single);

    await tester.tap(row);
    await tester.pump();
    expect(
      find.byKey(const Key('v3_draft_recovery_replace_warning')),
      findsOneWidget,
    );
    expect(backend.envelopes.single, old);
    await tester.tap(find.byKey(const Key('v3_draft_recovery_cancel')));
    await tester.pump();
    expect(backend.envelopes.single, old);

    await tester.tap(row);
    await tester.pump();
    final second = shown();
    expect(second, isNot(first));
    expect(tester.widget<TextButton>(finish).onPressed, isNull);
    await tester.tap(confirm);
    await tester.pump();

    backend.envelopeFailure = true;
    await tester.tap(finish);
    await pumpWork(tester);
    expect(backend.envelopes.single, old);
    expect(shown(), second);

    backend.envelopeFailure = false;
    await tester.tap(finish);
    await pumpWork(tester);
    expect(backend.envelopes, hasLength(1));
    expect(backend.envelopes.single['envelope_id'], old['envelope_id']);
    expect(backend.envelopes.single['wrapped_key'], isNot(old['wrapped_key']));

    await tester.runAsync(() async {
      await h.service.draftKeyStore.delete(fixture.alice);
      await expectLater(
        h.service.unlockDraftsWithRecoveryCode(first),
        throwsA(
          isA<V3DraftRecoveryException>().having(
            (e) => e.failure,
            'failure',
            V3DraftUnlockFailure.wrongCode,
          ),
        ),
      );
      await h.service.unlockDraftsWithRecoveryCode(second);
    });
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('locked device without Recovery Code has no input field', (
    tester,
  ) async {
    backend.keyId = 'dk_other_device';
    backend.generation = 1;
    await tester.runAsync(() async {
      await h.login();
      await settle();
    });
    await openSettings(tester);
    expect(h.service.draftRecoveryStatus, V3DraftRecoveryStatus.locked);
    expect(find.byKey(const Key('v3_draft_unlock_input')), findsNothing);
    expect(find.text(draftsCopyZh['drafts.unlock.noCode']!), findsOneWidget);
    await tester.tap(find.byKey(const Key('v3_draft_unlock_continue_local')));
    await tester.pump();
    expect(
      await tester.runAsync(() => h.service.draftKeyStore.load(fixture.alice)),
      isNull,
    );
    expect(backend.keyId, 'dk_other_device');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('unlock failures show the corresponding cause', (tester) async {
    await tester.runAsync(() async {
      await h.login();
      await settle();
      await h.service.saveDraftRecoveryCode(
        h.service.generateDraftRecoveryCode(),
      );
      await h.service.draftKeyStore.delete(fixture.alice);
      await h.service.refreshDraftRecovery();
    });
    await openSettings(tester);
    final input = find.byKey(const Key('v3_draft_unlock_input'));
    final submit = find.byKey(const Key('v3_draft_unlock_submit'));
    await tester.enterText(input, '00000-00000-00000-00000-00000-0');

    Future<void> attempt(String key) async {
      await tester.tap(submit);
      await pumpWork(tester);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('v3_draft_unlock_error')))
            .data,
        draftsCopyZh[key],
      );
    }

    await attempt('drafts.unlock.wrongCode');
    h.override = (r) async => r.url.path == '/api/v3/draft-keys'
        ? fixture.jsonResponse({'error': 'rate_limited'}, 429)
        : backend.handle(r);
    await attempt('drafts.unlock.rateLimited');
    h.override = (r) async {
      if (r.url.path == '/api/v3/draft-keys') {
        throw const SocketException('offline');
      }
      return backend.handle(r);
    };
    await attempt('drafts.unlock.network');
    h.override = backend.handle;
    backend.envelopes.single['wrapped_key'] = 'broken';
    await attempt('drafts.unlock.corrupted');
    backend.envelopes.single['envelope_version'] = 2;
    await attempt('drafts.unlock.unsupported');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('logout warns before deleting local key and can be cancelled', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await h.login();
      await settle();
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => confirmAndLogoutWithDrafts(context, h.service),
              child: const Text('logout'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('logout'));
    await pumpWork(tester);
    expect(find.byKey(const Key('v3_logout_warning')), findsOneWidget);
    expect(
      find.textContaining(draftsCopyZh['drafts.logout.noCode']!),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('v3_logout_warning_cancel')));
    await pumpWork(tester);
    expect(h.service.isAuthenticated, isTrue);
    expect(
      await tester.runAsync(() => h.service.draftKeyStore.load(fixture.alice)),
      isNotNull,
    );

    await tester.tap(find.text('logout'));
    await pumpWork(tester);
    await tester.tap(find.byKey(const Key('v3_logout_warning_confirm')));
    await pumpWork(tester);
    expect(h.service.isAuthenticated, isFalse);
    expect(
      await tester.runAsync(() => h.service.draftKeyStore.load(fixture.alice)),
      isNull,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('logout with unsynced drafts offers three choices', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await h.login();
      await settle();
    });
    await tester.runAsync(() async {
      await h.service.localDraftStore.write(
        V3LocalDraftRecord(
          id: 'unsynced',
          ownerDid: fixture.alice,
          kind: 'post',
          postType: 'note',
          body: 'unsynced text',
          dirty: true,
        ),
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => confirmAndLogoutWithDrafts(context, h.service),
              child: const Text('logout'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('logout'));
    await pumpWork(tester);
    expect(find.byKey(const Key('v3_logout_draft_cancel')), findsOneWidget);
    expect(find.byKey(const Key('v3_logout_draft_keep')), findsOneWidget);
    expect(find.byKey(const Key('v3_logout_draft_discard')), findsOneWidget);
    expect(
      find.textContaining(draftsCopyZh['drafts.logout.body']!),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('v3_logout_draft_keep')));
    await pumpWork(tester);
    expect(h.service.isAuthenticated, isFalse);
    expect(
      await tester.runAsync(() => h.service.draftKeyStore.load(fixture.alice)),
      isNotNull,
    );
    await tester.pumpWidget(const SizedBox());
  });

  test('shared draft copy contains the same zh and en keys', () {
    expect(draftsCopyZh.keys.toSet(), draftsCopyEn.keys.toSet());
    expect(draftsCopyZh.keys.every((k) => k.startsWith('drafts.')), isTrue);
    expect(draftsCopyEn['drafts.recovery.copy'], 'Copy');
  });
}
