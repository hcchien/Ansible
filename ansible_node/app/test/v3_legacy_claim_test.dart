import 'dart:convert';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_node/l10n/app_localizations.dart';
import 'package:ansible_node/screens/legacy_claim_screen.dart';
import 'package:ansible_node/services/canonical_identity_store.dart';
import 'package:ansible_node/services/legacy_claim.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'v3_native_lifecycle_test.dart' as fixture;

const source = CanonicalIdentity(
  did: 'did:elix:zold',
  handle: 'old',
  publicKeyHex: '00',
);

class Store extends Fake implements CanonicalIdentityStore {
  Store(this.identity);
  final CanonicalIdentity? identity;
  @override
  Future<CanonicalIdentity?> load() async => identity;
}

class Signer implements DidSigner {
  final messages = <String>[];
  @override
  Future<Ed25519Signature> sign(List<int> message) async {
    messages.add(utf8.decode(message));
    return Ed25519Signature('ab' * 64);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late fixture.Harness h;
  late Signer signer;
  late LegacyClaim flow;
  late int expiry;
  late String target;
  late List<String> steps;

  Future<void> login() async {
    SharedPreferences.setMockInitialValues({});
    h = fixture.Harness();
    signer = Signer();
    steps = [];
    target = fixture.alice;
    h.override = (r) async {
      if (r.url.path != '/api/v3/legacy-claim') return null;
      if (r.method == 'GET') {
        return fixture.jsonResponse({'target_did': target, 'claims': []});
      }
      final body = jsonDecode(r.body);
      final step = body['step'];
      steps.add(step);
      if (step != 'start') expect(body['client_integrity'], isNotNull);
      return fixture.jsonResponse({
        'target_did': target,
        'source_did': source.did,
        'step': step == 'start'
            ? 'preview'
            : step == 'preview'
            ? 'apply'
            : 'complete',
        'nonce': 'n' * 43,
        'expires_at': expiry,
        'snapshot': step == 'start' ? '-' : 'f' * 64,
        'publications': 2,
        'outgoing_follows': 1,
        'skipped': 0,
      });
    };

    await h.login();
    flow = LegacyClaim(h.service, fixture.alice, signer: signer);
    expiry = DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300;
  }

  test('wrong target, expiry and closed page prevent signing', () async {
    await login();
    target = fixture.bob;
    await expectLater(flow.preview(source), throwsStateError);
    target = fixture.alice;
    expiry -= 400;
    await expectLater(flow.preview(source), throwsStateError);
    flow.close();
    await expectLater(flow.preview(source), throwsStateError);
    expect(signer.messages, isEmpty);
    h.dispose();
  });
  test('changing accounts invalidates review', () async {
    await login();
    final p = await flow.preview(source);
    await h.service.logout();
    h.did = fixture.bob;
    await h.login();
    await expectLater(flow.confirm(source, p), throwsStateError);
    expect(signer.messages, hasLength(1));
    h.dispose();
  });
  for (final hasKey in [true, false]) {
    testWidgets(
      'opening never signs, two explicit approvals required, key=$hasKey',
      (tester) async {
        await login();
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: LegacyClaimScreen(
              service: h.service,
              owner: target,
              flow: flow,
              store: Store(hasKey ? source : null),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(steps, isEmpty);
        expect(signer.messages, isEmpty);
        if (hasKey) {
          for (final label in [
            'Sign to preview',
            'Confirm and link accounts',
          ]) {
            await tester.ensureVisible(find.text(label));
            await tester.tap(find.text(label));
            await tester.pumpAndSettle();
            expect(signer.messages.length, label.startsWith('Sign') ? 1 : 2);
          }
          expect(steps, ['start', 'preview', 'apply']);
          expect(signer.messages.map((m) => m.split('\n')[1]), [
            'preview',
            'apply',
          ]);
          expect(signer.messages.last.split('\n').last, 'f' * 64);
          expect(find.textContaining('Account linked.'), findsOneWidget);
        } else {
          expect(find.text('Sign to preview'), findsNothing);
          expect(find.textContaining('holding your V2 key'), findsOneWidget);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        h.dispose();
      },
    );
  }
}
