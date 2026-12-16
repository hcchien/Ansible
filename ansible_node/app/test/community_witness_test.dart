import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ansible_node/screens/community_witness_preview.dart';
import 'package:qr_flutter/qr_flutter.dart';

void main() {
  testWidgets('large text in dark mode keeps the QR action reachable', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: CommunityWitnessPreview(clock: tester.binding.clock.now),
      ),
    );
    final start = find.text('了解並同意，開始模擬');
    await tester.ensureVisible(start);
    await tester.pumpAndSettle();
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets(
    'single-use QR consent, rejection, expiration and private withdrawal',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: CommunityWitnessPreview(clock: tester.binding.clock.now),
        ),
      );
      Future<void> tap(String text) async {
        final target = find.text(text).first;
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap('了解並同意，開始模擬');
      expect(find.byType(QrImageView), findsOneWidget);
      await tester.pump(const Duration(seconds: 121));
      expect(find.byType(QrImageView), findsNothing);
      await tap('產生新 QR');
      await tap('模擬另一支手機掃描');
      await tap('拒絕');
      expect(find.text('申請進度 0/2'), findsOneWidget);
      for (int i = 1; i <= 2; i++) {
        await tap('產生新 QR');
        await tap('模擬另一支手機掃描');
        await tap('申請人已確認雙端代碼一致');
        await tap('我在現實中認識申請人，相信對方為獨立真人，未收取報酬');
        await tap('模擬重新授權與簽署');
        expect(find.text('申請進度 $i/2'), findsOneWidget);
      }
      expect(find.byType(Chip), findsNothing);
      await tap('公開社群見證');
      expect(find.byType(Chip), findsOneWidget);
      await tap('模擬見證人本人 · 私人收據');
      await tap('撤回本次見證');
      await tap('返回');
      expect(find.text('申請進度 2/2'), findsOneWidget);
      await tap('撤回本次見證');
      await tap('確認撤回本次見證');
      expect(find.text('申請進度 0/2'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
