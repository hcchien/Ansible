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
    expect(find.byType(ListTile), findsNWidgets(10));
    expect(find.text('Topic 0'), findsOneWidget);
    expect(find.text('公開問題 0'), findsOneWidget);
    expect(find.textContaining('16:00（台北時間）'), findsOneWidget);
    expect(find.text('Topic 6'), findsOneWidget);
    await tester.tap(find.text('Topic 0'));
    await tester.tap(find.text('查看全部'));
    expect(opened, [id, null]);
  });
}
