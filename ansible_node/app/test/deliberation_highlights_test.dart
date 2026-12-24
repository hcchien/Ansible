import 'package:ansible_node/screens/deliberation_highlights.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const id = '00000000-0000-4000-8000-000000000000';
  test('only public directory and topic universal links open the app', () {
    for (final suffix in ['', '/$id']) {
      expect(
        isPublicDeliberationLink(
          Uri.parse('https://elix.cool/deliberations$suffix'),
        ),
        isTrue,
      );
    }
    for (final suffix in ['/login', '/review', '/bad', '/$id/foo']) {
      expect(
        isPublicDeliberationLink(
          Uri.parse('https://elix.cool/deliberations$suffix'),
        ),
        isFalse,
      );
    }
  });
  testWidgets('both lists are bounded and open topic or directory', (
    tester,
  ) async {
    final rows = List.generate(
      7,
      (i) => {
        'id': '00000000-0000-4000-8000-00000000000$i',
        'title': 'Topic $i',
        'prompt': '公開問題 $i',
        'closes_at': '2030-12-31T08:00:00Z',
      },
    );
    final opened = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DeliberationHighlights(
              data: {
                'enabled': true,
                'latest': rows,
                'hot': rows.reversed.toList(),
              },
              open: opened.add,
            ),
          ),
        ),
      ),
    );
    expect(find.byType(ListTile), findsNWidgets(7));
    expect(find.text('Topic 0'), findsOneWidget);
    expect(find.text('公開問題 0'), findsOneWidget);
    expect(find.textContaining('16:00（台北時間）'), findsOneWidget);
    expect(find.text('Topic 6'), findsOneWidget);
    await tester.tap(find.text('Topic 0'));
    await tester.tap(find.text('查看全部'));
    expect(opened, [id, null]);
  });
  testWidgets('a single topic is shown once with no empty popular section', (
    tester,
  ) async {
    final t = {'id': id, 'title': 'Only topic', 'prompt': 'Question'};
    final data = <String, dynamic>{
      'enabled': true,
      'latest': [t, t],
      'hot': [t, t],
    };
    expect(selectHighlights(data).ids, {id});
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeliberationHighlights(data: data, open: (_) {}),
        ),
      ),
    );
    expect(find.text('Only topic'), findsOneWidget);
    expect(find.text('熱門話題'), findsNothing);
    expect(find.text('Popular'), findsNothing);
    expect(find.byType(ListTile), findsOneWidget);
  });

  test(
    'newest lead is reserved, popular retains order, and remaining latest is unique',
    () {
      final rows = List.generate(
        12,
        (i) => {
          'id':
              '00000000-0000-4000-8000-0000000000${i.toString().padLeft(2, '0')}',
          'title': 'Topic $i',
        },
      );
      final selection = selectHighlights({
        'enabled': true,
        'latest': rows,
        'hot': rows.reversed.toList(),
      });
      expect(selection.latest.length, 5);
      expect(selection.hot.length, 5);
      expect(selection.ids.length, 10);
      expect(selection.latest.first, rows.first);
      expect(selection.hot.first, rows.last);
    },
  );
}
