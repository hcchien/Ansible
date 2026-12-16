import 'package:ansible_node/screens/v3_notifications_screen.dart';
import 'package:ansible_node/services/v3_notifications.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Inbox extends ChangeNotifier implements V3Notifications {
  @override
  final categories = {'reply': true};
  @override
  final items = <Map<String, dynamic>>[];
  @override
  bool busy = false, pushBusy = false, pushEnabled = false, failedMore = false;
  @override
  String? error, nextCursor;
  @override
  bool isRead(Map<String, dynamic> item) => false;
  @override
  int get unread => items.length;
  bool? retryMore;
  @override
  Future<void> refresh({bool more = false}) async {
    retryMore = more;
  }

  @override
  Future<void> setPush(bool enabled) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('retry preserves page and unread context at large text sizes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final inbox = _Inbox()..error = 'notifications_unavailable';
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
          child: V3NotificationsScreen(
            notifications: inbox,
            onOpen: (_) async {},
          ),
        ),
      ),
    );
    expect(find.text('目前沒有通知'), findsNothing);
    expect(find.byIcon(Icons.done_all), findsNothing);
    await tester.tap(find.text('重試'));
    expect(inbox.retryMore, false);
    inbox.items.add({
      'actorHandle': 'Alice',
      'id': 'a',
      'createdAt': '2026-12-13T15:00:00Z',
      'type': 'mention',
    });
    inbox.failedMore = true;
    inbox.nextCursor = 'more';
    inbox.notifyListeners();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.done_all), findsOneWidget);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.textContaining('2026'), findsOneWidget);
    await tester.ensureVisible(find.text('重試'));
    await tester.tap(find.text('重試'));
    expect(inbox.retryMore, true);
    expect(tester.takeException(), isNull);
  });
}
