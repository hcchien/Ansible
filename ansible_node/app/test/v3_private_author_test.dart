import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:ansible_node/screens/v3_thin_client_shell.dart';

import 'v3_native_lifecycle_test.dart' as fixture;

void main() {
  testWidgets(
    'signed-in home opens a legacy byline and refreshes after private follow changes',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final h = fixture.Harness();
      const author = 'did:elix:legacy';
      const item = {
        'author_did': author,
        'author_handle': 'legacy.elix.cool',
        'entity_type': 'murmur',
        'entity_id': 'one',
        'payload': {'body': 'Private home sample'},
        'engagement_loaded': false,
      };
      var active = true;
      h.override = (r) async {
        switch (r.url.path) {
          case '/api/v3/home':
            expect(r.headers['authorization'], startsWith('Bearer token-'));
            return fixture.jsonResponse({
              'items': active ? [item] : [],
            });
          case '/api/v1/timeline':
            return fixture.jsonResponse({
              'items': [item],
            });
          case '/api/v3/private-authors':
            expect(r.headers['authorization'], startsWith('Bearer token-'));
            final data = jsonDecode(r.body) as Map;
            expect(data['author_did'], author);
            expect(data['expected_author_did'], h.service.account!.did);
            active = data['subscribed'] as bool? ?? active;
            return fixture.jsonResponse({
              'author_did': author,
              'subscribed': active,
            });
        }
        return null;
      };
      await h.login();
      await tester.pumpWidget(
        V3ThinClientApp(service: h.service, locale: const Locale('en')),
      );
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.text('Private home sample'), findsOneWidget);
      await tester.tap(find.textContaining('legacy.elix.cool').first);
      await tester.pumpAndSettle();
      for (final label in [
        'Stop private follow',
        'Follow privately',
        'Stop private follow',
      ]) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      expect(active, false);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Private home sample'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      h.dispose();
    },
  );
}
