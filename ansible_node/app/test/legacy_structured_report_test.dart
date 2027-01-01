import 'dart:convert';

import 'package:ansible_node/l10n/app_localizations.dart';
import 'package:ansible_node/l10n/v3_report_copy.dart';
import 'package:ansible_node/services/forum_host_client.dart';
import 'package:ansible_node/services/safety_actions.dart';
import 'package:ansible_node/services/v3_report_categories.dart';
import 'package:ansible_node/widgets/report_dialog.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const misinfo = V3ReportCategories.suspectedMisinformation;
  const automated = V3ReportCategories.suspectedAutomatedAccount;
  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final reason in [misinfo, automated]) {
    final signals = V3ReportCategories.signalsFor(reason);
    for (final block in [false, true]) {
      test(
        'legacy signed report carries structured details: $reason block=$block',
        () async {
          final bodies = <Map<String, dynamic>>[];
          final signed = <String>[];
          final client = MockClient((request) async {
            expect(request.url.path, '/api/v1/safety/reports');
            bodies.add(
              Map<String, dynamic>.from(jsonDecode(request.body) as Map),
            );
            return http.Response('{}', 201);
          });
          addTearDown(client.close);
          final actions = SafetyActions(
            transport: HttpSafetyReportTransport(
              baseUrl: 'https://relay.example',
              client: client,
            ),
            signer: (payload) async {
              signed.add(utf8.decode(payload));
              return 'signature';
            },
            relayBaseUrl: 'https://relay.example',
          );
          final send = block ? actions.blockAndReport : actions.reportContent;
          await send(
            reporterDid: 'did:elix:alice',
            subjectDid: 'did:elix:bob',
            targetKind: 'post',
            targetRef: 'post-1',
            reasonCode: reason,
            note: '  free text  ',
            sourceUrl: ' https://example.org/fact ',
            signals: signals,
          );
          final body = Map<String, dynamic>.from(bodies.single);
          expect(body.remove('signature'), 'signature');
          expect(signed.single, forumHostCanonicalJson(body));
          expect(body['report'], {
            'note': 'free text',
            'reason_code': reason,
            'signals': signals,
            if (reason == misinfo) 'source_url': 'https://example.org/fact',
            'subject_did': 'did:elix:bob',
            'target_kind': 'post',
            'target_ref': 'post-1',
          });
          expect(body.containsKey('source_url'), isFalse);
          expect(body.containsKey('signals'), isFalse);
        },
      );
    }

    test('signed forum report carries structured details: $reason', () async {
      late Map<String, dynamic> sent;
      final client = ForumHostClient(
        baseUrl: 'https://relay.example',
        client: MockClient((request) async {
          sent = Map<String, dynamic>.from(jsonDecode(request.body) as Map);
          return http.Response('{"report":{"id":"r1"}}', 201);
        }),
      );
      addTearDown(client.close);
      final intent = ReportContentIntent(
        intentId: 'intent-1',
        authorDid: 'did:elix:alice',
        targetForumHost: 'https://relay.example',
        signature: 'signature',
        targetKind: 'post',
        targetRef: 'post-1',
        boardId: 'board-1',
        reasonCode: reason,
        note: 'free text',
        sourceUrl: 'https://example.org/fact',
        signals: signals,
        createdAt: DateTime.utc(2027, 1, 1),
        expiresAt: DateTime.utc(2027, 1, 1, 0, 5),
      );
      await client.submitReport(intent);
      expect(sent['report'], {
        'board_id': 'board-1',
        'note': 'free text',
        'reason_code': reason,
        'signals': signals,
        if (reason == misinfo) 'source_url': 'https://example.org/fact',
        'target_kind': 'post',
        'target_ref': 'post-1',
      });
      final keys = (sent['report'] as Map).keys.cast<String>().toList();
      expect(keys, [...keys]..sort());
    });
  }

  test(
    'legacy signed reports validate details before signing or sending',
    () async {
      var requests = 0;
      var signatures = 0;
      final client = MockClient((_) async {
        requests++;
        return http.Response('{"error":"invalid_signals"}', 422);
      });
      addTearDown(client.close);
      final actions = SafetyActions(
        transport: HttpSafetyReportTransport(
          baseUrl: 'https://relay.example',
          client: client,
        ),
        signer: (_) async {
          signatures++;
          return 'signature';
        },
        relayBaseUrl: 'https://relay.example',
      );
      Future<void> send({String? source, List<String>? signals}) =>
          actions.reportContent(
            reporterDid: 'did:elix:alice',
            subjectDid: 'did:elix:bob',
            targetKind: 'post',
            targetRef: 'post-1',
            reasonCode: misinfo,
            sourceUrl: source,
            signals: signals,
          );

      for (final source in [
        'javascript:alert(1)',
        'https://example.org/${'a' * 2048}',
      ]) {
        await expectLater(
          send(source: source),
          throwsA(isA<V3ReportDetailsException>()),
        );
      }
      await expectLater(
        send(signals: ['high_frequency']),
        throwsA(isA<V3ReportDetailsException>()),
      );
      expect(signatures, 0);
      expect(requests, 0);
      await expectLater(
        send(signals: ['inaccurate']),
        throwsA(
          isA<SafetyReportException>()
              .having((e) => e.statusCode, 'status', 422)
              .having((e) => e.error, 'error', 'invalid_signals'),
        ),
      );
      expect(requests, 1);
    },
  );

  for (final code in ['invalid_source_url', 'invalid_signals']) {
    testWidgets('legacy retry dialog preserves input after 422 $code', (
      tester,
    ) async {
      const locale = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
      final l = lookupAppLocalizations(locale);
      const initial = ReportDraft(
        reasonCode: misinfo,
        note: '保留說明',
        sourceUrl: 'https://example.org/first',
        signals: ['inaccurate'],
      );
      final attempts = <ReportDraft>[];
      var done = false;
      await tester.pumpWidget(
        MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async {
                  await sendLegacyReport<void>(context, initial, (draft) async {
                    attempts.add(draft);
                    if (attempts.length == 1) {
                      throw SafetyReportException(422, error: code);
                    }
                  });
                  done = true;
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          code == 'invalid_source_url'
              ? v3ReportSourceError(l, server: true)
              : v3ReportSignalsError(l),
        ),
        findsOneWidget,
      );
      expect(find.text('保留說明'), findsOneWidget);
      expect(find.text('https://example.org/first'), findsOneWidget);
      final submit = find.byKey(const Key('report_submit_button'));
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(done, isTrue);
      expect(attempts.length, 2);
      expect(attempts.last.note, '保留說明');
      expect(attempts.last.signals, ['inaccurate']);
    });
  }
}
