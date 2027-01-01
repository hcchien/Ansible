import 'dart:convert';

import 'package:ansible_node/config/app_environment.dart';
import 'package:ansible_node/screens/v3_draft_recovery_ui.dart';
import 'package:ansible_node/screens/v3_public_composer.dart';
import 'package:ansible_node/services/terms_acceptance_store.dart';
import 'package:ansible_node/services/v3_draft_recovery.dart';
import 'package:ansible_node/services/v3_drafts_client.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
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
      keyId = body['key_id'] as String;
      if (generation == 0) generation = 1;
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

  test('production Recovery Code uses Argon2id and binds the account', () async {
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
  });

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
    await tester.tap(find.byKey(const Key('v3_draft_recovery_skip')));
    await tester.runAsync(settle);
    await tester.pump();
    expect(find.textContaining('此裝置遺失後伺服器草稿無法還原'), findsOneWidget);

    await saveText(tester, 'default encrypted draft');
    expect(backend.drafts, hasLength(1));
    expect(
      jsonEncode(backend.drafts.values.toList()),
      isNot(contains('default encrypted draft')),
    );
    expect(
      find.textContaining('尚未公開。草稿預設以端對端加密儲存並同步，可在設定中關閉同步。'),
      findsOneWidget,
    );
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
}
