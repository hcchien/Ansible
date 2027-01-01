import 'package:ansible_node/l10n/app_localizations.dart';
import 'package:ansible_node/screens/consensus_dual_reports_view.dart';
import 'package:ansible_node/screens/consensus_screen.dart';
import 'package:ansible_node/services/consensus_dual_reports.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'v3_native_lifecycle_test.dart' as fixture;

Map<String, dynamic> below([int? n, int t = 50]) => {
  'status': 'below_threshold',
  if (n != null) 'participant_count': n,
  'threshold': t,
};

Map<String, dynamic> ready(
  String cohort, {
  String classification = 'cross_group_agree',
  Object? agree = 0.8,
  Object? disagree = 0.2,
  bool different = false,
  List<Map<String, dynamic>>? items,
  String asOf = '2026-12-31T08:00:00Z',
}) => {
  'status': 'ready',
  'cohort': cohort,
  'participant_count': 60,
  'threshold': 40,
  'mode': 'consensus_v1',
  'algorithm_version': '1.1',
  'as_of': asOf,
  'reason_codes': <String>[],
  'items':
      items ??
      [
        {
          'statement_id': 's',
          'classification': classification,
          'different': different,
          'reason_codes': <String>[],
          'agree_ratio': agree,
          'disagree_ratio': disagree,
          // B7 rendering must ignore old counts even if they are present.
          'agree': 1,
          'disagree': 1,
          'pass': 9,
        },
      ],
};

Map<String, dynamic> other(String status, String cohort, [String? reason]) => {
  'status': status,
  'cohort': cohort,
  'reason_codes': [if (reason != null) reason],
};

final legacyReport = <String, dynamic>{
  'status': 'ready',
  'cohort': 'verified_human',
  'participant_count': 77,
  'algorithm_version': '1.1',
  'as_of': '2026-12-31T08:00:00Z',
  'reason_codes': <String>[],
  'items': [
    {
      'statement_id': 's',
      'classification': 'cross_group_agree',
      'agree': 7,
      'disagree': 3,
      'pass': 2,
      'groups': [
        {'side': 'agree', 'agree': 4, 'decisive': 5},
        {'side': 'disagree', 'agree': 3, 'decisive': 5},
      ],
      'different': false,
      'reason_codes': <String>[],
    },
  ],
};

Map<String, dynamic> topic([
  Map<String, dynamic>? reports,
  bool present = true,
]) => {
  'id': 'topic',
  'title': '遠端協作',
  'prompt': '遠端？',
  'host': 'host',
  'status': 'published',
  'min_post_tier': 0,
  'context': '背景',
  'source_urls': <String>[],
  'canonical_url': 'https://elix.cool/deliberations/topic',
  'statements': [
    {'id': 'anchor', 'created': 1, 'text': '立場題', 'kind': 'anchor'},
    {'id': 's', 'created': 2, 'text': '公布時段', 'kind': 'ordinary'},
  ],
  'report': legacyReport,
  'last_safe': legacyReport,
  'replies': <dynamic>[],
  'audit': <dynamic>[],
  if (present) 'reports': reports,
};

Map<String, dynamic> pair(Object v, Object a) => {
  'verified_human': v,
  'all_accounts': a,
};

void main() {
  group('DualCohortReports parsing', () {
    test('below threshold keeps zero, missing count and server thresholds', () {
      final r = DualCohortReports.fromTopic(
        topic(pair(below(0, 50), below(null, 80))),
      )!;
      final v = r.verifiedHuman as ConsensusBelowThreshold;
      final a = r.allAccounts as ConsensusBelowThreshold;
      expect(v.participantCount, 0);
      expect(v.threshold, 50);
      expect(a.participantCount, isNull);
      expect(a.threshold, 80);
    });

    test('ready parses ratios and items by statement id', () {
      final r = DualCohortReports.fromTopic(
        topic(
          pair(
            ready('verified_human', different: true),
            ready('all_accounts', agree: null, disagree: 0),
          ),
        ),
      )!;
      final v = r.verifiedHuman as ConsensusReadyCohort;
      expect(v.cohort, 'verified_human');
      expect(v.participantCount, 60);
      expect(v.threshold, 40);
      expect(v.mode, 'consensus_v1');
      expect(v.algorithmVersion, '1.1');
      expect(v.asOf, '2026-12-31T08:00:00Z');
      expect(
        v.item('s')!.classification,
        ConsensusClassification.crossGroupAgree,
      );
      expect(v.item('s')!.agreeRatio, 0.8);
      expect(v.item('s')!.disagreeRatio, 0.2);
      expect(v.item('s')!.different, isTrue);
      final a = r.allAccounts as ConsensusReadyCohort;
      expect(a.item('s')!.agreeRatio, isNull);
      expect(a.item('s')!.disagreeRatio, 0);
      expect(v.item('unknown'), isNull);
    });

    test('other statuses and privacy suppression discard statistics', () {
      final r = DualCohortReports.fromTopic(
        topic(
          pair(
            other('under_review', 'verified_human', 'surge_review'),
            ready(
              'all_accounts',
              items: [
                {
                  'statement_id': 's',
                  'classification': null,
                  'different': null,
                  'reason_codes': ['privacy_suppressed'],
                  'agree_ratio': 0.9,
                  'disagree_ratio': 0.1,
                },
                {
                  'statement_id': 'old',
                  'classification': 'other',
                  'different': true,
                  'reason_codes': <String>[],
                  'agree': 8,
                  'disagree': 2,
                },
              ],
            ),
          ),
        ),
      )!;
      final v = r.verifiedHuman as ConsensusUnavailableCohort;
      expect(v.status, 'under_review');
      expect(v.cohort, 'verified_human');
      expect(v.reasonCodes, ['surge_review']);
      final a = r.allAccounts as ConsensusReadyCohort;
      expect(a.item('s')!.privacySuppressed, isTrue);
      expect(a.item('s')!.classification, isNull);
      expect(a.item('s')!.different, isNull);
      expect(a.item('s')!.agreeRatio, isNull);
      expect(a.item('old')!.agreeRatio, isNull);
      expect(a.item('old')!.disagreeRatio, isNull);
    });

    test(
      'missing reports selects legacy fallback; malformed data does not',
      () {
        expect(DualCohortReports.fromTopic(topic(null, false)), isNull);
        final malformed = DualCohortReports.fromTopic(topic(null, true))!;
        expect(malformed.verifiedHuman, isA<ConsensusMissingCohort>());
        final partial = DualCohortReports.fromTopic(
          topic({'all_accounts': below(3)}),
        )!;
        expect(partial.verifiedHuman, isA<ConsensusMissingCohort>());
        expect(partial.allAccounts, isA<ConsensusBelowThreshold>());
      },
    );
  });

  group('dual cohort screen', () {
    late fixture.Harness h;
    late Map<String, dynamic> data;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      h = fixture.Harness();
      h.override = (r) async => fixture.jsonResponse(data);
    });
    tearDown(() => h.dispose());

    Future<void> pump(
      WidgetTester tester, {
      bool english = false,
      bool directory = false,
      double width = 1000,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 3000);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(english ? 'en' : 'zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: directory
              ? ConsensusScreen(service: h.service)
              : ConsensusScreen(
                  service: h.service,
                  board: 'general',
                  topic: 'topic',
                ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder inNew(Finder f) => find.descendant(
      of: find.byKey(const Key('consensus-dual-results')),
      matching: f,
    );
    Finder text(String s) => inNew(find.text(s));
    Finder item(String c) => find.byKey(Key('cohort-item-$c-s'));
    Finder inItem(String c, String s) =>
        find.descendant(of: item(c), matching: find.text(s));

    List<Uri> detailRequests() => h.requests
        .where(
          (r) => r.url.path == '/api/v3/boards/general/deliberations/topic',
        )
        .map((r) => r.url)
        .toList();

    testWidgets('below / below shows N/T and opens read-only viewpoints', (
      tester,
    ) async {
      data = topic(pair(below(0, 50), below(24, 80)));
      await pump(tester);
      expect(text('已驗證參與者 0/50'), findsOneWidget);
      expect(text('全體意見 24/80'), findsOneWidget);
      expect(inNew(find.textContaining('%')), findsNothing);
      expect(find.textContaining('7/10'), findsNothing);
      final v = tester.widget<LinearProgressIndicator>(
        find.byKey(const Key('cohort-bar-verified_human')).first,
      );
      final a = tester.widget<LinearProgressIndicator>(
        find.byKey(const Key('cohort-bar-all_accounts')).first,
      );
      expect(v.value, 0);
      expect(a.value, closeTo(0.3, 0.0001));
      expect(
        tester.getTopLeft(text('已驗證參與者 0/50')).dy,
        lessThan(tester.getTopLeft(text('全體意見 24/80')).dy),
      );
      final requestCount = h.requests.length;
      await tester.tap(text('先讀觀點'));
      await tester.pumpAndSettle();
      final page = find.byType(ConsensusViewpointsScreen);
      expect(page, findsOneWidget);
      expect(
        find.descendant(of: page, matching: find.text('公布時段')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: page, matching: find.textContaining('%')),
        findsNothing,
      );
      expect(
        find.descendant(of: page, matching: find.text('同意')),
        findsNothing,
      );
      expect(h.requests.length, requestCount);
      await tester.tap(find.text('返回結果'));
      await tester.pumpAndSettle();
      expect(page, findsNothing);
      expect(text('全體意見 24/80'), findsOneWidget);
    });

    testWidgets('missing progress and invalid threshold never invent numbers', (
      tester,
    ) async {
      data = topic(
        pair(below(null, 50), {
          'status': 'below_threshold',
          'participant_count': 3,
        }),
      );
      await pump(tester);
      expect(text('已驗證參與者 · 樣本不足'), findsOneWidget);
      expect(text('全體意見 · 暫時無法顯示'), findsOneWidget);
      expect(find.byKey(const Key('cohort-bar-verified_human')), findsNothing);
      expect(find.byKey(const Key('cohort-bar-all_accounts')), findsNothing);
      expect(inNew(find.textContaining('/30')), findsNothing);
      expect(inNew(find.textContaining('%')), findsNothing);
    });

    for (final verifiedReady in [true, false]) {
      testWidgets(
        'mixed cohorts are independent (verified ready: $verifiedReady)',
        (tester) async {
          data = topic(
            verifiedReady
                ? pair(ready('verified_human', different: true), below(12, 50))
                : pair(below(12, 50), ready('all_accounts', different: true)),
          );
          await pump(tester);
          final shown = verifiedReady ? 'verified_human' : 'all_accounts';
          expect(inItem(shown, '同意 80%'), findsOneWidget);
          expect(inItem(shown, '不同意 20%'), findsOneWidget);
          expect(
            find.descendant(
              of: find.byKey(const Key('dual-statement-s')),
              matching: find.textContaining('%'),
            ),
            findsNWidgets(2),
          );
          expect(
            text(verifiedReady ? '全體意見 12/50' : '已驗證參與者 12/50'),
            findsWidgets,
          );
          expect(inNew(find.textContaining('兩組樣本結果不同')), findsNothing);
          expect(text('先讀觀點'), findsOneWidget);
        },
      );
    }

    testWidgets('ready / ready uses B7 ratios and switches locally', (
      tester,
    ) async {
      data = topic(
        pair(
          ready('verified_human', different: true),
          ready(
            'all_accounts',
            classification: 'polarized',
            agree: 0.45,
            disagree: 0.55,
            different: true,
          ),
        ),
      );
      await pump(tester);
      expect(detailRequests(), hasLength(1));
      expect(inItem('verified_human', '已驗證參與者 · 共同認同'), findsOneWidget);
      expect(inItem('all_accounts', '全體意見 · 兩邊看法不同'), findsOneWidget);
      expect(inItem('verified_human', '同意 80%'), findsOneWidget);
      expect(inItem('all_accounts', '同意 45%'), findsOneWidget);
      expect(inItem('all_accounts', '不同意 55%'), findsOneWidget);
      expect(inNew(find.textContaining('70%')), findsNothing);
      expect(inNew(find.textContaining('50%')), findsNothing);
      expect(inNew(find.textContaining('跳過')), findsNothing);
      expect(text('≠ 兩組樣本結果不同　同意率相差至少 15 個百分點'), findsOneWidget);

      await tester.tap(find.byKey(const Key('consensus-mode-allAccounts')));
      await tester.pumpAndSettle();
      expect(item('verified_human'), findsNothing);
      expect(item('all_accounts'), findsOneWidget);

      await tester.tap(find.byKey(const Key('consensus-mode-verifiedHuman')));
      await tester.pumpAndSettle();
      expect(item('verified_human'), findsOneWidget);
      expect(item('all_accounts'), findsNothing);

      await tester.tap(find.byKey(const Key('consensus-mode-compare')));
      await tester.pumpAndSettle();
      expect(item('all_accounts'), findsOneWidget);
      expect(detailRequests(), hasLength(1));

      await tester.tap(find.byTooltip('重新整理'));
      await tester.pumpAndSettle();
      expect(detailRequests(), hasLength(2));
      expect(detailRequests().last.hasQuery, isFalse);
    });

    testWidgets(
      'suppressed items and null ratios are neutral; real zero is shown',
      (tester) async {
        data = topic(
          pair(
            ready(
              'verified_human',
              items: [
                {
                  'statement_id': 's',
                  'classification': null,
                  'different': null,
                  'reason_codes': ['privacy_suppressed'],
                },
              ],
            ),
            ready('all_accounts', agree: null, disagree: null, different: true),
          ),
        );
        await pump(tester);
        expect(inItem('verified_human', '這項暫時不公開比例'), findsOneWidget);
        expect(inItem('all_accounts', '這項暫時不公開比例'), findsOneWidget);
        expect(inNew(find.textContaining('%')), findsNothing);
        expect(inNew(find.textContaining('兩組樣本結果不同')), findsNothing);

        data = topic(
          pair(
            ready('verified_human', agree: 0, disagree: 1),
            ready('all_accounts', agree: null, disagree: 0.25),
          ),
        );
        await tester.tap(find.byTooltip('重新整理'));
        await tester.pumpAndSettle();
        expect(inItem('verified_human', '同意 0%'), findsOneWidget);
        expect(inItem('verified_human', '不同意 100%'), findsOneWidget);
        expect(inItem('all_accounts', '不同意 25%'), findsOneWidget);
        expect(inItem('all_accounts', '這項暫時不公開比例'), findsOneWidget);
        expect(inItem('all_accounts', '同意 0%'), findsNothing);
      },
    );

    const statuses = {
      'under_review': '短時間參與增加，結果複核中',
      'recomputing': '資料變動，重新統計中',
      'privacy_suppressed': '這項暫時不公開比例',
      'unavailable': '統計暫不可用',
      'insufficient': '尚未公開比例',
      'future_status': '暫時無法顯示',
    };
    for (final entry in statuses.entries) {
      final status = entry.key;
      testWidgets('status $status hides legacy results', (tester) async {
        data = topic(
          pair(other(status, 'verified_human'), other(status, 'all_accounts')),
        );
        await pump(tester);
        expect(text('已驗證參與者 · ${entry.value}'), findsOneWidget);
        expect(text('全體意見 · ${entry.value}'), findsOneWidget);
        expect(inNew(find.textContaining('%')), findsNothing);
        expect(find.textContaining('上次安全結果'), findsNothing);
        expect(find.textContaining('77 個帳號'), findsNothing);
        if (status == 'under_review' || status == 'recomputing') {
          data = topic(pair(ready('verified_human'), ready('all_accounts')));
          await tester.tap(text('重新檢查').first);
          await tester.pumpAndSettle();
          expect(inItem('verified_human', '同意 80%'), findsOneWidget);
        }
      });
    }

    testWidgets('missing cohort shows its own error', (tester) async {
      data = topic({'all_accounts': ready('all_accounts')});
      await pump(tester);
      expect(text('無法載入已驗證參與者'), findsNWidgets(2));
      expect(inItem('all_accounts', '同意 80%'), findsOneWidget);
      expect(text('重試'), findsOneWidget);
    });

    testWidgets('mismatched snapshots are refetched only once', (tester) async {
      data = topic(
        pair(
          ready('verified_human', different: true),
          ready('all_accounts', asOf: '2026-12-31T08:15:00Z'),
        ),
      );
      await pump(tester);
      expect(detailRequests(), hasLength(2));
      expect(text('全體意見 · 結果正在同步'), findsNWidgets(2));
      expect(inItem('verified_human', '同意 80%'), findsOneWidget);
      expect(inNew(find.textContaining('兩組樣本結果不同')), findsNothing);
    });

    testWidgets('English labels render on a narrow screen', (tester) async {
      data = topic(pair(below(18, 50), ready('all_accounts')));
      await pump(tester, english: true, width: 375);
      expect(text('Compare both'), findsOneWidget);
      expect(text('Verified participants'), findsOneWidget);
      expect(text('All opinions'), findsOneWidget);
      expect(text('Verified participants 18/50'), findsWidgets);
      expect(inItem('all_accounts', 'Agree 80%'), findsOneWidget);
      expect(inItem('all_accounts', 'Disagree 20%'), findsOneWidget);
      expect(text('Read viewpoints'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('directory uses the list response for both cohorts', (
      tester,
    ) async {
      data = {
        'boards': [
          {
            'id': 'general',
            'title': 'General',
            'min_post_tier': 0,
            'topics': [topic(pair(below(4, 50), below(9, 60)))],
          },
        ],
      };
      await pump(tester, directory: true);
      expect(find.text('已驗證參與者 4/50'), findsOneWidget);
      expect(find.text('全體意見 9/60'), findsOneWidget);
      expect(detailRequests(), isEmpty);
      await tester.tap(find.text('先讀觀點'));
      await tester.pumpAndSettle();
      expect(find.byType(ConsensusViewpointsScreen), findsOneWidget);
      expect(detailRequests(), isEmpty);
    });

    for (final cohort in ['verified_human', 'all_accounts']) {
      testWidgets(
        'legacy insufficient report with empty items and reasons: $cohort',
        (tester) async {
          final insufficient = <String, dynamic>{
            'status': 'insufficient',
            'cohort': cohort,
            'participant_count': null,
            'algorithm_version': '1.1',
            'as_of': '2026-12-31T08:00:00Z',
            'items': <dynamic>[],
            'reason_codes': <dynamic>[],
          };
          data = topic(null, false);
          data.remove('last_safe');
          data['report'] = insufficient;
          await pump(tester);
          expect(find.byKey(const Key('consensus-dual-results')), findsNothing);
          expect(find.text('已驗證參與者樣本不足'), findsOneWidget);
          expect(find.text('公布時段'), findsOneWidget);
          expect(find.textContaining('%'), findsNothing);
          expect(find.text('未含最後一批變動'), findsNothing);
          await tester.tap(find.widgetWithText(ChoiceChip, '全體意見'));
          await tester.pumpAndSettle();
          expect(
            detailRequests().last.queryParameters['cohort'],
            'all_accounts',
          );
          expect(find.textContaining('%'), findsNothing);
          expect(tester.takeException(), isNull);
          expect(find.text('回應不足或未達公開門檻'), findsOneWidget);
        },
      );
    }

    testWidgets(
      'difference notice requires both cohorts and items to be publishable',
      (tester) async {
        Map<String, dynamic> baseItem() => {
          'statement_id': 's',
          'classification': 'cross_group_agree',
          'different': true,
          'reason_codes': <String>[],
          'agree_ratio': 0.8,
          'disagree_ratio': 0.2,
        };

        Future<void> check(
          Map<String, dynamic> reports,
          bool visible, {
          Map<String, dynamic>? legacy,
        }) async {
          await tester.pumpWidget(const SizedBox());
          data = topic(reports);
          if (legacy != null) data['report'] = legacy;
          await pump(tester);
          expect(
            inNew(find.text('≠ 兩組樣本結果不同　同意率相差至少 15 個百分點')),
            visible ? findsOneWidget : findsNothing,
          );
          expect(
            inNew(find.textContaining('項觀點：兩組樣本結果不同')),
            visible ? findsOneWidget : findsNothing,
          );
        }

        final variants = <Map<String, dynamic>>[
          {'privacy_suppressed': true},
          {
            'reason_codes': ['privacy_suppressed'],
          },
          {'status': 'privacy_suppressed'},
          {
            'reason_codes': ['insufficient_n'],
          },
          {'classification': null},
          {'classification': 'unknown'},
          {'agree_ratio': null},
          {'disagree_ratio': null},
        ];
        for (final changed in variants) {
          for (final c in ['verified_human', 'all_accounts']) {
            final otherCohort = c == 'verified_human'
                ? 'all_accounts'
                : 'verified_human';
            final guarded = ready(
              c,
              items: [
                {...baseItem(), ...changed},
              ],
            );
            final open = ready(otherCohort, different: true);
            await check(
              c == 'verified_human' ? pair(guarded, open) : pair(open, guarded),
              false,
            );
            expect(inItem(otherCohort, '同意 80%'), findsOneWidget);
          }
        }

        for (final c in ['verified_human', 'all_accounts']) {
          final private = {
            ...ready(c, different: true),
            'privacy_suppressed': true,
          };
          await check(
            pair(
              c == 'verified_human'
                  ? private
                  : ready('verified_human', different: true),
              c == 'all_accounts'
                  ? private
                  : ready('all_accounts', different: true),
            ),
            false,
          );
          expect(inItem(c, '同意 80%'), findsOneWidget);

          final insufficient = {
            ...ready(c, different: true),
            'participant_count': 10,
          };
          await check(
            pair(
              c == 'verified_human'
                  ? insufficient
                  : ready('verified_human', different: true),
              c == 'all_accounts'
                  ? insufficient
                  : ready('all_accounts', different: true),
            ),
            false,
          );
        }

        await check(
          pair(
            ready('verified_human', different: true),
            ready('all_accounts', different: true),
          ),
          false,
          legacy: {'status': 'under_review'},
        );
        await check(
          pair(ready('verified_human'), ready('all_accounts')),
          false,
        );
        await check(
          pair(
            ready('verified_human', different: true),
            ready('all_accounts', agree: 0.4, disagree: 0.6),
          ),
          true,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('legacy difference notice requires a current public result', (
      tester,
    ) async {
      final publishedItem = <String, dynamic>{
        ...Map<String, dynamic>.from(
          (legacyReport['items'] as List).single as Map,
        ),
        'different': true,
        'denominators': [40, 80],
      };

      Future<void> check(
        bool visible, {
        Map<String, dynamic> itemChanges = const {},
        Map<String, dynamic> reportChanges = const {},
        String? currentStatus,
      }) async {
        await tester.pumpWidget(const SizedBox());
        final report = <String, dynamic>{
          ...legacyReport,
          ...reportChanges,
          'items': [
            {...publishedItem, ...itemChanges},
          ],
        };
        data = topic(null, false);
        data['report'] = currentStatus == null
            ? report
            : {...report, 'status': currentStatus};
        data['last_safe'] = currentStatus == null ? null : report;
        await pump(tester);
        expect(
          find.textContaining('兩組樣本結果不同'),
          visible ? findsOneWidget : findsNothing,
        );
        expect(find.text('公布時段'), findsOneWidget);
      }

      await check(true);
      await check(false, itemChanges: {'different': false});
      await check(false, itemChanges: {'different': null});
      await check(false, itemChanges: {'privacy_suppressed': true});
      await check(
        false,
        itemChanges: {
          'reason_codes': ['privacy_suppressed'],
        },
      );
      await check(false, reportChanges: {'status': 'insufficient'});
      await check(false, reportChanges: {'privacy_suppressed': true});
      await check(
        false,
        itemChanges: {
          'denominators': [40, 0],
        },
      );
      await check(
        false,
        reportChanges: {'participant_count': 30, 'threshold': 40},
      );
      await check(false, currentStatus: 'under_review');
      await check(false, currentStatus: 'recomputing');
      expect(tester.takeException(), isNull);
    });

    testWidgets('absent reports keeps legacy single-cohort behavior', (
      tester,
    ) async {
      data = topic(null, false);
      await pump(tester);
      expect(find.byKey(const Key('consensus-dual-results')), findsNothing);
      expect(find.text('並列比較'), findsNothing);
      expect(find.text('同意 70%（7/10）'), findsOneWidget);
      expect(find.text('跳過 2（不計入比例）'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, '全體意見'));
      await tester.pumpAndSettle();
      expect(detailRequests().last.queryParameters['cohort'], 'all_accounts');
    });
  });
}
