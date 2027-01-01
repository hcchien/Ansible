import 'package:ansible_node/l10n/app_localizations.dart';
import 'package:ansible_node/l10n/trust_copy.dart';
import 'package:ansible_node/l10n/user_facing_error.dart';
import 'package:ansible_node/screens/credential_detail_screen.dart';
import 'package:ansible_node/screens/wallet_screen.dart';
import 'package:ansible_node/services/forum_host_client.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

const legacy = '自然人憑證隱私真人驗證';
const holder = 'did:elix:citizen-card-test';

WalletCredential credential(
  String id,
  String name, {
  String type = 'TrisAuraHumanityCredential',
}) => WalletCredential(
  credentialId: id,
  issuerDid: 'did:web:issuer.elix.cool',
  holderDid: holder,
  credentialType: type,
  status: WalletCredentialStatus.active,
  validFrom: DateTime.utc(2026, 5, 4),
  validUntil: DateTime.utc(2028, 8, 2),
  displayName: name,
  createdAt: DateTime.utc(2026, 5, 4),
  updatedAt: DateTime.utc(2026, 5, 4),
);

Widget host(Widget child, String language) => MaterialApp(
  locale: Locale(language),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: child,
);

Future<void> scrollWallet(WidgetTester tester, Finder target) async {
  await tester.scrollUntilVisible(
    target,
    220,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  for (final language in ['zh', 'en']) {
    final expected = language == 'zh'
        ? '自然人憑證 NFC 驗證'
        : 'Citizen Digital Certificate NFC check';

    for (final stored in [
      legacy,
      '自然人憑證 NFC 驗證',
      'Citizen Digital Certificate NFC check',
    ]) {
      testWidgets(
        'Wallet and details localize citizen card ($language, $stored)',
        (tester) async {
          final saved = credential('urn:uuid:citizen', stored);
          final repo = InMemoryWalletRepository();
          await repo.saveCredential(
            metadata: saved,
            encryptedPayload: 'unchanged-encrypted-payload',
            encryptionVersion: 'test',
          );
          await tester.pumpWidget(
            host(WalletScreen(holderDid: holder, repository: repo), language),
          );
          await tester.pumpAndSettle();
          await scrollWallet(tester, find.text(expected));
          expect(find.text(expected), findsOneWidget);
          if (stored != expected) expect(find.text(stored), findsNothing);

          final actions = find.byKey(
            const ValueKey('credential_actions_urn:uuid:citizen'),
          );
          await tester.ensureVisible(actions);
          await tester.tap(actions);
          await tester.pumpAndSettle();
          await tester.tap(find.text(language == 'zh' ? '查看詳情' : 'Details'));
          await tester.pumpAndSettle();
          expect(find.byType(CredentialDetailScreen), findsOneWidget);
          expect(
            find.descendant(
              of: find.byType(CredentialDetailScreen),
              matching: find.text(expected),
            ),
            findsWidgets,
          );

          final after = (await repo.listCredentials()).single;
          expect(identical(after, saved), isTrue);
          expect(after.displayName, stored);
          expect(after.credentialType, 'TrisAuraHumanityCredential');
          expect(
            await repo.getEncryptedPayload(saved.credentialId),
            'unchanged-encrypted-payload',
          );
        },
      );
    }

    testWidgets('other Wallet credentials keep their own names ($language)', (
      tester,
    ) async {
      final items = [
        credential('a', 'Verified Human'),
        credential('b', 'MobileMoica Verified Human'),
        credential('c', legacy, type: 'CustomCredential'),
      ];
      final names = [
        language == 'zh' ? 'Lv.2 證件驗證' : 'Lv.2 ID check',
        'MobileMoica Verified Human',
        legacy,
      ];
      for (var i = 0; i < items.length; i++) {
        await tester.pumpWidget(const SizedBox.shrink());
        final saved = items[i];
        final repo = InMemoryWalletRepository.withCredentials([saved]);
        await tester.pumpWidget(
          host(WalletScreen(holderDid: holder, repository: repo), language),
        );
        await tester.pumpAndSettle();
        await scrollWallet(
          tester,
          find.byKey(ValueKey('credential_actions_' + saved.credentialId)),
        );
        expect(find.text(names[i]), findsOneWidget);
        expect(find.text(expected), findsNothing);
        expect(
          (await repo.listCredentials()).single.displayName,
          saved.displayName,
        );
      }
    });

    testWidgets('missing tier data uses bilingual fallback ($language)', (
      tester,
    ) async {
      late BuildContext ctx;
      await tester.pumpWidget(
        host(
          Builder(
            builder: (context) {
              ctx = context;
              return const SizedBox.shrink();
            },
          ),
          language,
        ),
      );
      await tester.pumpAndSettle();
      final message = language == 'zh'
          ? '此看板需要較高的驗證等級才能發文。請到「驗證等級」完成驗證後再試一次。'
          : 'This board requires a higher verification level to post. Go to “Verification level” to complete verification, then try again.';
      expect(trustCopy(ctx, 'error.postingRequiresTier.fallback'), message);
      expect(
        userFacingError(
          ctx,
          const ForumHostException(
            statusCode: 403,
            error: 'posting_requires_tier',
            body: {'error': 'posting_requires_tier'},
          ),
        ),
        message,
      );
      expect(
        trustCopy(ctx, 'reply.blocked.lv2.action.app'),
        language == 'zh' ? '開始證件驗證' : 'Start ID check',
      );
    });
  }
}
