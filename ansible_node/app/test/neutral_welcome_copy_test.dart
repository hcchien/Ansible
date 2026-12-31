import 'package:ansible_node/l10n/app_l10n.dart';
import 'package:ansible_node/l10n/app_localizations.dart';
import 'package:ansible_node/l10n/generated_legacy_ui_copy_translations.dart';
import 'package:ansible_node/screens/onboarding_intro_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const expected = <String, String>{
    'zh': 'Elix 社群討論平台，歡迎閱讀與參與討論。',
    'en': "Elix is a community discussion platform. You're welcome to read and join the discussion.",
    'de': 'Elix ist eine Community-Plattform für Diskussionen. Lesen Sie gerne mit und beteiligen Sie sich an der Diskussion.',
    'es': 'Elix es una plataforma de debate comunitario. Te invitamos a leer y participar en la conversación.',
    'fr': 'Elix est une plateforme de discussion communautaire. Nous vous invitons à lire les échanges et à participer à la discussion.',
    'it': 'Elix è una piattaforma di discussione comunitaria. Ti invitiamo a leggere e a partecipare alla discussione.',
    'ja': 'Elixはコミュニティのためのディスカッションプラットフォームです。ぜひ投稿を読み、ディスカッションにご参加ください。',
    'ko': 'Elix는 커뮤니티 토론 플랫폼입니다. 글을 읽고 토론에 참여해 주세요.',
  };

  test('legacy translations no longer contain absolute bot-free claims', () {
    final claims = RegExp(
      r'\b(bots?|trolls?|robots?)\b|機器人|網軍|ボット|ボット|봇|트롤',
      caseSensitive: false,
    );
    for (final locale in const ['de', 'es', 'fr', 'it', 'ja', 'ko']) {
      for (final entry in generatedLegacyUiCopyTranslations[locale]!.entries) {
        expect(claims.hasMatch(entry.key), isFalse, reason: entry.key);
        expect(claims.hasMatch(entry.value), isFalse, reason: entry.value);
      }
      expect(localizeUiCopy(locale, expected['en']!), expected[locale]);
    }
  });

  for (final entry in expected.entries) {
    testWidgets('onboarding shows neutral welcome copy in ${entry.key}', (
      tester,
    ) async {
      final locale = entry.key == 'zh'
          ? const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant')
          : Locale(entry.key);
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: OnboardingIntroScreen(onContinue: () {}),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(entry.value), findsOneWidget);
    });
  }
}
