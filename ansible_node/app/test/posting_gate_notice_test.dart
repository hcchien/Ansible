import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ansible_node/widgets/posting_gate_notice.dart';

void main() {
  testWidgets('restricted boards never route readers to document issuance', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: PostingGateNotice()),
      ),
    );
    expect(find.byIcon(Icons.verified_outlined), findsOneWidget);
    expect(find.byType(FilledButton), findsNothing);
  });
}
