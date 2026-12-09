import 'dart:convert';

import 'package:ansible_node/l10n/app_localizations.dart';
import 'package:ansible_node/screens/google_play_review_screen.dart';
import 'package:ansible_node/services/discovery_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets(
    'Guests can page, submit a search and read a current public post',
    (tester) async {
      final urls = <Uri>[];
      var failNextPage = true;
      var withdrawn = false;
      Map<String, dynamic> post(
        String id,
        String body, {
        String? visibility = 'public',
      }) => {
        'entity_id': id,
        'entity_type': 'note',
        'author_did': 'did:example:reader',
        'visibility': visibility,
        'payload': {'body': body},
      };
      http.Response json(Object data) =>
          http.Response.bytes(utf8.encode(jsonEncode(data)), 200);
      final client = DiscoveryClient(
        relayBaseUrl: 'https://relay.example',
        appViewBaseUrl: '',
        client: MockClient((req) async {
          final url = req.url;
          urls.add(url);
          expect(req.method, 'GET');
          expect(url.host, 'relay.example');
          switch (url.path) {
            case '/api/v1/explore':
              if (url.queryParameters.containsKey('cursor')) {
                expect(url.queryParameters['cursor'], '42');
                if (failNextPage) {
                  failNextPage = false;
                  return http.Response('', 503);
                }
                return json({
                  'items': [post('2', 'Second result')],
                  'has_more': false,
                });
              }
              return json({
                'items': [post('1', 'Unlisted', visibility: 'unlisted')],
                'next_cursor': 42,
                'has_more': true,
              });
            case '/api/v1/search':
              expect(url.queryParameters['q'], 'garden');
              return json({
                'posts': [
                  post('3', 'Excerpt'),
                  post('4', 'Hidden', visibility: null),
                  {
                    ...post('5', 'Hidden'),
                    'payload': {
                      'body': 'Private text',
                      'visibility': 'private',
                    },
                  },
                ],
              });
            case '/api/v1/content/note/3':
              return json({
                'item': post(
                  '3',
                  'Full updated article',
                  visibility: withdrawn ? 'unlisted' : 'public',
                ),
              });
            default:
              throw StateError('Unexpected guest request: $url');
          }
        }),
      );
      addTearDown(client.close);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: GooglePlayReviewScreen(client: client),
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Unlisted'), findsNothing);
      await tester.enterText(find.byType(TextField), 'garden');
      expect(urls.length, 1);
      await tester.tap(find.text('Load more public posts'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Second result'), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.text('Second result'), findsNothing);
      expect(find.text('Hidden'), findsNothing);
      expect(find.text('Private text'), findsNothing);
      await tester.tap(find.text('Excerpt'));
      await tester.pumpAndSettle();
      expect(find.text('Full updated article'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      withdrawn = true;
      await tester.tap(find.text('Excerpt'));
      await tester.pumpAndSettle();
      expect(
        find.text('This post is no longer publicly available.'),
        findsOneWidget,
      );
      expect(find.text('Full updated article'), findsNothing);
    },
  );
}
