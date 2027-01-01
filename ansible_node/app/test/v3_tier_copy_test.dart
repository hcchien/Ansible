import 'package:ansible_node/l10n/app_l10n.dart';
import 'package:ansible_node/l10n/app_localizations.dart';
import 'package:ansible_node/l10n/trust_copy.dart';
import 'package:ansible_node/l10n/user_facing_error.dart';
import 'package:ansible_node/screens/v3_board_requirements.dart';
import 'package:ansible_node/screens/v3_content_info.dart';
import 'package:ansible_node/screens/v3_editorial_widgets.dart';
import 'package:ansible_node/screens/v3_verification_widgets.dart';
import 'package:ansible_node/services/content_signature_source.dart';
import 'package:ansible_node/services/discovery_client.dart';
import 'package:ansible_node/services/forum_host_client.dart';
import 'package:ansible_node/services/v3_session_store.dart';
import 'package:ansible_node/widgets/board_gate_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget host(Widget child, {Locale locale = const Locale('zh')}) => MaterialApp(
  locale: locale,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: Center(child: child)),
);

Map<String, dynamic> credentialBoard({
  String read = 'public',
  String post = 'nationality',
  Object? tier,
}) => {
  'posting_policy': <String, dynamic>{if (tier != null) 'min_post_tier': tier},
  'access_policy': <String, dynamic>{
    'read': {'requirement': read},
    'post': {'requirement': post},
    'requirements': <String, dynamic>{
      'nationality': {
        'credential_type': 'NationalityCredential',
        'claims': {'nationality': 'TWN'},
      },
      'adult': {'credential_type': 'AgeOver18Credential'},
    },
  },
};

void main() {
  testWidgets('tier names and nationality in Chinese and English', (
    tester,
  ) async {
    for (final english in [false, true]) {
      await tester.pumpWidget(
        host(
          Builder(
            builder: (context) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final tier in V3TrustTier.values)
                  V3VerificationBadge(
                    tier: tier,
                    surface: V3TrustSurface.publicProfile,
                  ),
                Text(trustCopy(context, 'board.attribute.nationality')),
                V3VerifiedFilter(selected: false, onSelected: (_) {}),
              ],
            ),
          ),
          locale: Locale(english ? 'en' : 'zh'),
        ),
      );
      await tester.pumpAndSettle();
      final labels = english
          ? ['Lv.0 Basic account', 'Lv.1 Account check', 'Lv.2 ID check']
          : ['Lv.0 基本帳號', 'Lv.1 帳號驗證', 'Lv.2 證件驗證'];
      for (final label in labels) {
        expect(find.text(label), findsOneWidget);
      }
      expect(
        find.text(english ? 'Taiwanese nationality' : '台灣國籍'),
        findsOneWidget,
      );
      expect(find.text(english ? 'Lv.2 only' : '只看 Lv.2'), findsOneWidget);
    }
    expect(knownTrustTier(null), isNull);
    expect(knownTrustTier('unknown'), isNull);
    expect(knownTrustTier('sms_verified'), V3TrustTier.lv1SmsHuman);
    expect(V3TrustTier.lv1SmsHuman.reputationTier, 'sms_verified');
    const expected = {
      'ja': '台湾国籍',
      'ko': '대만 국적',
      'fr': 'Nationalité taïwanaise',
      'es': 'Nacionalidad taiwanesa',
      'de': 'Taiwanische Staatsangehörigkeit',
      'it': 'Nazionalità taiwanese',
    };
    for (final entry in expected.entries) {
      expect(localizeUiCopy(entry.key, 'Taiwanese nationality'), entry.value);
    }
  });

  testWidgets('Lv.0 is limited to public profiles and own settings', (
    tester,
  ) async {
    for (final surface in V3TrustSurface.values) {
      if (surface == V3TrustSurface.boardHeader) continue;
      await tester.pumpWidget(
        host(V3VerificationBadge(tier: V3TrustTier.lv0Guest, surface: surface)),
      );
      await tester.pumpAndSettle();
      final visible =
          surface == V3TrustSurface.publicProfile ||
          surface == V3TrustSurface.ownSettings;
      expect(
        find.text('Lv.0 基本帳號'),
        visible ? findsOneWidget : findsNothing,
        reason: surface.name,
      );
      expect(find.byType(Icon), findsNothing);
    }

    await tester.pumpWidget(
      host(
        const V3ProfileHeader(
          did: 'did:elix:other',
          tier: V3TrustTier.lv0Guest,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('驗證等級'), findsOneWidget);
    expect(find.text('Lv.0 基本帳號'), findsOneWidget);

    await tester.pumpWidget(
      host(const V3ProfileHeader(did: 'did:elix:unknown')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Lv.'), findsNothing);

    await tester.pumpWidget(
      host(
        const V3VerificationBadge(
          tier: V3TrustTier.lv2StrongHuman,
          anonymous: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Lv.'), findsNothing);
  });

  testWidgets('badge explanations exclude SMS and signature status', (
    tester,
  ) async {
    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      for (final tier in V3TrustTier.values) {
        await tester.pumpWidget(
          host(
            Theme(
              data: ThemeData(platform: platform),
              child: V3VerificationBadge(
                tier: tier,
                surface: V3TrustSurface.publicProfile,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final badge = find.byKey(Key('v3_badge_lv' + tier.level.toString()));
        final minimum = platform == TargetPlatform.android ? 48.0 : 44.0;
        final size = tester.getSize(badge);
        expect(size.width, greaterThanOrEqualTo(minimum));
        expect(size.height, greaterThanOrEqualTo(minimum));
        await tester.tap(badge);
        await tester.pumpAndSettle();
        final texts = tester
            .widgetList<Text>(find.byType(Text))
            .map((t) => t.data ?? '')
            .join(' ');
        expect(texts, isNot(contains('簽章')));
        expect(texts, isNot(contains('內容自發布後')));
        expect(texts, isNot(contains('門號')));
        expect(texts, isNot(contains('SMS')));
        if (tier == V3TrustTier.lv1SmsHuman) {
          expect(texts, contains('Google'));
          expect(texts, contains('GitHub'));
        }
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
      }
    }
  });

  testWidgets('credential boards separate reading and posting requirements', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            V3HumanBadge(
              tier: V3TrustTier.lv2StrongHuman,
              board: credentialBoard(read: 'adult'),
            ),
            const V3VerificationBadge(tier: V3TrustTier.lv1SmsHuman),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('閱讀需持有 年滿 18 歲 · 發文需持有 台灣國籍'), findsOneWidget);
    expect(find.byKey(const Key('v3_board_requirements')), findsOneWidget);
    expect(find.byKey(const Key('v3_badge_lv1')), findsOneWidget);
    expect(find.textContaining('Lv.2'), findsNothing);
    expect(find.textContaining('公開閱讀'), findsNothing);

    var selected = false;
    late BuildContext ctx;
    await tester.pumpWidget(
      host(
        Builder(
          builder: (context) {
            ctx = context;
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                V3VerifiedFilter(
                  selected: false,
                  onSelected: (value) => selected = value,
                ),
                const BoardGateBadge(),
              ],
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      V3BoardRequirements(credentialBoard()).summary(ctx),
      '公開閱讀 · 發文需持有 台灣國籍',
    );
    expect(
      V3BoardRequirements(credentialBoard(tier: 'verified_human')).summary(ctx),
      contains('Lv.2 證件驗證'),
    );
    final unknown = V3BoardRequirements(
      credentialBoard(read: 'secret-read', post: 'secret-post'),
    ).summary(ctx);
    expect(unknown, contains('此看板指定的憑證'));
    expect(unknown, isNot(contains('secret')));
    expect(unknown, isNot(contains('Lv.2')));
    expect(unknown, isNot(contains('公開閱讀')));

    final otherNationality = credentialBoard();
    ((otherNationality['access_policy'] as Map)['requirements']
        as Map)['nationality'] = {
      'credential_type': 'NationalityCredential',
      'claims': {'nationality': 'JPN'},
    };
    expect(
      V3BoardRequirements(otherNationality).summary(ctx),
      isNot(contains('台灣國籍')),
    );

    await tester.tap(find.text('只看 Lv.2'));
    await tester.pump();
    expect(selected, isTrue);
    expect(find.text('回覆與發文需 Lv.2 證件驗證'), findsOneWidget);
  });

  testWidgets('content information shows each signature only inside its menu', (
    tester,
  ) async {
    DiscoveredPost post(String id, Object? verified, {String? reputation}) =>
        DiscoveredPost.fromJson({
          'entity_type': 'post',
          'entity_id': id,
          'author_did': 'did:elix:a',
          'sig_verified': verified,
          if (reputation != null) 'reputation_tier': reputation,
          'payload': {'content': id},
        });
    final items = [
      post('tier-test-root', true),
      post('tier-test-reply', false),
      post('tier-test-missing', null),
      post('tier-test-external', false, reputation: 'external_unverified'),
    ];
    expect(items[2].isExternal, isFalse);
    expect(items[3].isExternal, isTrue);

    var opened = 0;
    await tester.pumpWidget(
      host(
        GestureDetector(
          onTap: () => opened++,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in items)
                V3ContentInfoMenu(
                  contentId: item.entityId,
                  sigVerified: item.signatureVerified,
                  isExternal: item.isExternal,
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    const signed = '內容自發布後未被更改（由 Elix 伺服器驗證）';
    const unknown = '未提供完整性檢查結果';
    const external = '來自外部來源，Elix 未提供完整性檢查';
    const expected = [signed, '', '', external];
    for (final text in expected) {
      expect(find.text(text), findsNothing);
    }
    for (var i = 0; i < items.length; i++) {
      await tester.tap(find.byKey(Key('v3_content_menu_' + items[i].entityId)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('內容資訊'));
      await tester.pumpAndSettle();
      for (final text in const [signed, unknown, external]) {
        expect(
          find.text(text),
          text == expected[i] ? findsOneWidget : findsNothing,
        );
      }
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
    }
    expect(opened, 0);
    expect(
      ServerContentSignatures.lookup(
        id: 'tier-test-root',
        authorDid: 'did:elix:a',
        content: 'tier-test-root',
      )?.verified,
      isTrue,
    );
    expect(
      ServerContentSignatures.lookup(
        id: 'tier-test-root',
        authorDid: 'did:elix:a',
        content: 'edited locally',
      ),
      isNull,
    );
  });

  testWidgets('posting errors show the levels reported by the server', (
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
      ),
    );
    await tester.pumpAndSettle();
    expect(
      userFacingError(
        ctx,
        const ForumHostException(
          statusCode: 403,
          error: 'posting_requires_tier',
          body: {
            'error': 'posting_requires_tier',
            'current_tier': 'basic',
            'required_tier': 'humanity_limited',
          },
        ),
      ),
      '你目前是 Lv.0 基本帳號。這裡需要：Lv.1 帳號驗證。',
    );
    expect(
      userFacingError(
        ctx,
        const ForumHostException(
          statusCode: 403,
          error: 'posting_requires_tier',
          body: {'error': 'posting_requires_tier'},
        ),
      ),
      '此看板需要較高的驗證等級才能發文。請到「驗證等級」完成驗證後再試一次。',
    );
  });
}
