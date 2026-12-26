import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:ansible_node/screens/v3_thin_client_shell.dart';

import 'v3_native_lifecycle_test.dart' as fixture;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('subscriptions load privately, switch idempotently, and preserve state on failed write', () async {
    final h = fixture.Harness();
    addTearDown(h.dispose);
    var selected = <String>{'general'};
    var fail = false;
    h.override = (r) async {
      if (r.url.path != '/api/v3/board-subscriptions') return null;
      expect(r.headers['authorization'], startsWith('Bearer token-'));
      if (r.method == 'GET') {
        return fixture.jsonResponse({'board_ids': selected.toList()});
      }
      if (fail) return fixture.jsonResponse({'error': 'unavailable'}, 503);
      final body = jsonDecode(r.body) as Map;
      if (body['subscribed'] == true) {
        selected.add(body['board_id'] as String);
      } else {
        selected.remove(body['board_id']);
      }
      return fixture.jsonResponse(body);
    };
    await h.service.fetchHomeFeed(cursor: 21);
    final guest = h.requests.lastWhere((r) => r.url.path == '/api/v1/explore');
    expect(guest.url.queryParameters['scope'], 'boards');
    expect(guest.url.queryParameters['cursor'], '21');
    expect(guest.headers['authorization'], isNull);
    await h.service.fetchExploreFeed();
    expect(h.requests.last.url.queryParameters['scope'], isNull);
    await h.login();
    await Future<void>.delayed(Duration.zero);
    expect(h.service.subscriptionsReady, true);
    expect(h.service.subscribedBoards, {'general'});
    await h.service.setBoardSubscription('general', false);
    expect(h.service.subscribedBoards, isEmpty);
    await h.service.setBoardSubscription('general', true);
    fail = true;
    await expectLater(
      h.service.setBoardSubscription('general', false),
      throwsException,
    );
    expect(h.service.subscribedBoards, {'general'});
    expect(h.service.subscriptionSaving, false);
    await h.service.fetchHomeFeed();
    final home = h.requests.lastWhere((r) => r.url.path == '/api/v3/home');
    expect(home.headers['authorization'], 'Bearer token-1');
    expect(home.url.queryParameters['include_engagement'], 'false');
    expect(home.url.queryParameters['limit'], '10');

    await h.service.fetchHomeFeed(cursor: 42, minTrustTier: 2);
    final older = h.requests.lastWhere((r) => r.url.path == '/api/v3/home');
    expect(older.headers['authorization'], 'Bearer token-1');
    expect(older.url.queryParameters['cursor'], '42');
    expect(older.url.queryParameters['limit'], '50');
    expect(older.url.queryParameters['min_trust_tier'], '2');
  });

  test('late reads do not undo a successful change', () async {
    final h = fixture.Harness();
    addTearDown(h.dispose);
    await h.login();
    await Future<void>.delayed(Duration.zero);
    final pending = Completer<http.Response>();
    h.override = (r) async {
      if (r.url.path != '/api/v3/board-subscriptions') return null;
      return r.method == 'GET'
          ? pending.future
          : fixture.jsonResponse(jsonDecode(r.body));
    };
    final old = h.service.reloadSubscriptions();
    await h.service.setBoardSubscription('general', true);
    pending.complete(fixture.jsonResponse({'board_ids': []}));
    await old;
    expect(h.service.subscribedBoards, {'general'});
  });

  test('account switch resets subscriptions and discards previous response; failed loads are retryable', () async {
    final h = fixture.Harness();
    addTearDown(h.dispose);
    await h.login();
    await Future<void>.delayed(Duration.zero);
    final pending = Completer<http.Response>();
    var fail = true;
    h.override = (r) async {
      if (r.url.path != '/api/v3/board-subscriptions') return null;
      if (r.headers['authorization'] == 'Bearer token-1') return pending.future;
      return fail
          ? fixture.jsonResponse({}, 503)
          : fixture.jsonResponse({
              'board_ids': ['science'],
            });
    };
    final old = h.service.reloadSubscriptions();
    await h.service.logout();
    h.did = fixture.bob;
    await h.login();
    await Future<void>.delayed(Duration.zero);
    pending.complete(
      fixture.jsonResponse({
        'board_ids': ['general'],
      }),
    );
    await old;
    expect(h.service.subscriptionsReady, false);
    expect(h.service.subscriptionsFailed, true);
    expect(h.service.subscribedBoards, isEmpty);
    fail = false;
    await h.service.reloadSubscriptions();
    expect(h.service.subscribedBoards, {'science'});
  });

  testWidgets(
    'board directory filters and detail share the subscription toggle',
    (tester) async {
      final h = (await tester.runAsync(() async => fixture.Harness()))!;
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      var selected = <String>{'general'};
      h.override = (r) async {
        if (r.url.path == '/api/v3/board-subscriptions') {
          if (r.method == 'GET') {
            return fixture.jsonResponse({'board_ids': selected.toList()});
          }
          final body = jsonDecode(r.body) as Map;
          if (body['subscribed'] == true) {
            selected.add(body['board_id'] as String);
          } else {
            selected.remove(body['board_id']);
          }
          return fixture.jsonResponse(body);
        }
        if (r.url.path == '/api/v1/forum-host/boards') {
          return fixture.jsonResponse({
            'boards': [
              {
                'hosted_board_id': 'general',
                'title': 'General',
                'description': 'Public discussion',
                'posting_policy': {'min_post_tier': 2},
              },
              {
                'hosted_board_id': 'science',
                'title': 'Science',
                'posting_policy': {'min_post_tier': 0},
              },
            ],
          });
        }
        return null;
      };
      await tester.runAsync(h.login);
      await tester.pumpWidget(
        V3ThinClientApp(service: h.service, locale: const Locale('en')),
      );
      await tester.pump();
      await tester.runAsync(() async {});
      await tester.pumpAndSettle();
      await tester.tap(find.text('Boards').last);
      await tester.pump();
      await tester.runAsync(() async {});
      await tester.pumpAndSettle();
      expect(find.text('Subscribed (1)'), findsOneWidget);
      expect(find.text('Other boards (1)'), findsOneWidget);
      await tester.tap(find.text('Subscribed (1)'));
      await tester.pump();
      await tester.runAsync(() async {});
      await tester.pumpAndSettle();
      expect(find.text('Science'), findsNothing);
      await tester.tap(find.byKey(const Key('v3_subscribe_general')));
      await tester.pump();
      await tester.runAsync(() async {});
      await tester.pumpAndSettle();
      expect(selected, isEmpty);
      expect(find.text('No subscribed boards yet'), findsOneWidget);
      await tester.tap(find.text('Other boards (2)'));
      await tester.pump();
      await tester.runAsync(() async {});
      await tester.pumpAndSettle();
      await tester.tap(find.text('General'));
      await tester.pump();
      await tester.runAsync(() async {});
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('v3_subscribe_general')));
      await tester.pump();
      await tester.runAsync(() async {});
      await tester.pumpAndSettle();
      expect(find.text('Subscribed'), findsOneWidget);
      expect(selected, {'general'});
      await tester.pumpWidget(const SizedBox.shrink());
      h.dispose();
      await tester.pump();
    },
  );
}
