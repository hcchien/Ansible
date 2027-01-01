import 'dart:async';
import 'dart:convert';

import 'package:ansible_domain/ansible_domain.dart';
import 'package:ansible_node/l10n/app_localizations.dart';
import 'package:ansible_node/l10n/v3_report_copy.dart';
import 'package:ansible_node/l10n/moderation_copy.dart';
import 'package:ansible_node/screens/v3_editorial_widgets.dart';
import 'package:ansible_node/screens/v3_safety_screen.dart';
import 'package:ansible_node/services/v3_report_categories.dart';
import 'package:ansible_node/services/v3_safety_state.dart';
import 'package:ansible_node/services/v3_session_store.dart';
import 'package:ansible_node/widgets/report_dialog.dart';
import 'package:ansible_node/widgets/v3_report_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'v3_native_lifecycle_test.dart' as fixture;

const misinfo = V3ReportCategories.suspectedMisinformation;
const automated = V3ReportCategories.suspectedAutomatedAccount;
const post = AppViewTimelineItem(
  entityType: 'thread',
  entityId: 'post-1',
  authorDid: fixture.bob,
  authorHandle: 'bob',
  payload: {'content': 'A post to review'},
);

class _FailingStore extends InMemoryV3Store {
  bool failWrites = false;
  @override
  Future<void> write(String key, String value) async {
    if (failWrites && key.contains('safety')) {
      throw StateError('storage unavailable');
    }
    await super.write(key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late fixture.Harness h;
  late int status;
  String? reviewer;
  String? responseReason;
  Object? failureBody;
  Completer<void>? gate;

  List<http.Request> requests() =>
      h.requests.where((r) => r.url.path == '/api/v3/safety/reports').toList();
  List<Map<String, dynamic>> payloads() => requests()
      .map((r) => Map<String, dynamic>.from(jsonDecode(r.body) as Map))
      .toList();

  Future<void> start({_FailingStore? store}) async {
    SharedPreferences.setMockInitialValues({});
    h = fixture.Harness(safetyStorage: store);
    await h.login();
    status = 201;
    reviewer = 'platform';
    responseReason = null;
    failureBody = null;
    gate = null;
    h.override = (r) async {
      if (r.url.path != '/api/v3/safety/reports') return null;
      if (gate != null) await gate!.future;
      if (status != 200 && status != 201) {
        return fixture.jsonResponse(failureBody ?? {'error': 'failed'}, status);
      }
      final body = jsonDecode(r.body) as Map;
      return fixture.jsonResponse({
        'event': {
          'id': requests().length,
          'event_type': body['event_type'],
          'target_ref': [body['entity_type'], body['entity_id']].join(':'),
          'reason_code': responseReason ?? body['reason_code'],
          'status': 'open',
          if (reviewer != null) 'reviewer': reviewer,
        },
      }, status);
    };
  }

  setUp(() async => start());

  const locale = Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
  AppLocalizations zh() => lookupAppLocalizations(locale);

  Future<void> host(
    WidgetTester tester,
    Future<void> Function(BuildContext) open, {
    Size size = const Size(430, 1000),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                key: const Key('open'),
                onPressed: () => open(context),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
  }

  Future<void> openReport(
    WidgetTester tester, {
    AppViewTimelineItem item = post,
    V3PendingReport? restored,
    Size size = const Size(430, 1000),
    double textScale = 1,
  }) => host(
    tester,
    (context) async {
      await showV3ReportSheet(
        context,
        service: h.service,
        item: item,
        blockUser: false,
        restored: restored,
      );
    },
    size: size,
    textScale: textScale,
  );

  Finder k(String key) => find.byKey(Key(key));

  Future<void> tap(WidgetTester tester, String key) async {
    final finder = k(key);
    expect(finder, findsOneWidget, reason: key);
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> enter(WidgetTester tester, String key, String value) async {
    await tester.ensureVisible(k(key));
    await tester.enterText(k(key), value);
    await tester.pump();
  }

  String field(WidgetTester tester, String key) =>
      tester.widget<TextField>(k(key)).controller!.text;

  Future<void> end(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    h.dispose();
    await tester.pump();
  }

  void endUnit() {
    h.dispose();
  }

  group('categories and details', () {
    tearDown(endUnit);
    test('uses B1 wire codes and U3 ordering', () {
      expect(V3ReportCategories.forTarget('thread'), [
        'suspected_misinformation',
        'suspected_automated_or_ai_account',
        'harassment',
        'impersonation',
        'spam',
        'illegal_content',
        'off_topic',
        'other',
      ]);
      expect(V3ReportCategories.forTarget('profile'), [
        'suspected_automated_or_ai_account',
        'impersonation',
        'harassment',
        'spam',
        'illegal_content',
        'other',
      ]);
      expect(
        V3ReportCategories.validate(misinfo, null, entityType: 'profile'),
        'invalid_reason_code',
      );
      expect(V3ReportCategories.validate(misinfo, null), isNull);
      expect(V3ReportCategories.validate(automated, null), isNull);
      expect(V3ReportCategories.validate('other', '  '), 'note_required');
      expect(
        V3ReportCategories.validate('unknown', null),
        'invalid_reason_code',
      );
      expect(V3ReportCategories.validate('spam', '字' * 2000), isNull);
      expect(V3ReportCategories.validate('spam', '字' * 2001), 'note_too_long');
    });

    test('builds structured fields with canonical signal order', () {
      expect(V3ReportCategories.signalsFor(misinfo), [
        'inaccurate',
        'outdated',
        'misleading',
        'unsourced',
      ]);
      expect(V3ReportCategories.signalsFor(automated), [
        'high_frequency',
        'repeated_content',
        'irrelevant_replies',
        'similar_across_accounts',
        'external_link_flood',
        'appears_automated',
      ]);
      const details = V3ReportDetails(
        text: '  請查證  ',
        signals: ['unsourced', 'inaccurate', 'unsourced'],
        source: ' https://example.org/fact ',
      );
      expect(details.fields(misinfo), {
        'source_url': 'https://example.org/fact',
        'signals': ['inaccurate', 'unsourced'],
      });
      const auto = V3ReportDetails(
        text: 'repeated',
        signals: ['appears_automated', 'high_frequency'],
        source: 'https://example.org/fact',
      );
      expect(auto.fields(automated), {
        'signals': ['high_frequency', 'appears_automated'],
      });
      const empty = V3ReportDetails(text: '', source: 'invalid');
      expect(empty.fields(automated), isEmpty);
      expect(empty.fields('spam'), isEmpty);
      final restored = V3ReportDetails.restore(
        details.toJson(),
        misinfo,
        details.text,
      );
      expect(restored.fields(misinfo), details.fields(misinfo));
      expect(restored.text, details.text);
      expect(V3ReportDetails.restore(null, misinfo, 'legacy').text, 'legacy');
    });

    test('checks the inclusive 2048-character source limit', () {
      const prefix = 'https://example.org/';
      final exact =
          prefix + 'a' * (V3ReportCategories.maxSourceLength - prefix.length);
      expect(exact.length, 2048);
      expect(V3ReportCategories.validSource(exact), isTrue);
      expect(V3ReportCategories.validSource('${exact}a'), isFalse);
      expect(V3ReportCategories.validSource('HTTPS://example.org'), isTrue);
      expect(
        V3ReportCategories.validSource(
          'https://example.org/${String.fromCharCode(92)}path',
        ),
        isFalse,
      );
    });

    test('accepts only absolute HTTP and HTTPS source links', () {
      for (final value in [
        '',
        ' https://example.org/a?b=1 ',
        'http://example.com',
      ]) {
        expect(V3ReportCategories.validSource(value), isTrue, reason: value);
      }
      for (final value in [
        'ftp://example.com',
        'javascript:alert(1)',
        'example.com',
        'https://',
        'https:///path',
        'https://example.com/a b',
        'https://example.com/${'a' * 2048}',
      ]) {
        expect(V3ReportCategories.validSource(value), isFalse, reason: value);
      }
    });

    test('reviewer parsing tolerates missing and unknown values', () {
      expect(
        V3ReportReviewer.parse({
          'event': {'reviewer': 'board'},
        }),
        V3ReportReviewer.board,
      );
      expect(
        V3ReportReviewer.parse({
          'event': {'reviewer': 'platform'},
        }),
        V3ReportReviewer.platform,
      );
      for (final value in [null, 'unknown', 3, <String>[]]) {
        expect(
          V3ReportReviewer.parse({
            'event': {'reviewer': value},
          }),
          isNull,
        );
      }
      expect(V3ReportReviewer.parse({}), isNull);
    });
  });

  group('persistent outbox', () {
    tearDown(endUnit);
    test(
      'keeps different reasons separate and preserves conflicting input',
      () async {
        status = 503;
        Future<bool> send(String reason, String note) =>
            h.service.safety.report(
              authorDid: fixture.bob,
              entityType: 'thread',
              entityId: 'post-1',
              reasonCode: reason,
              note: note,
              preserveExisting: true,
            );
        expect(await send(misinfo, 'first'), isFalse);
        expect(await send(automated, 'second'), isFalse);
        expect(await send('spam', 'third'), isFalse);
        expect(h.service.safety.pendingCount, 3);
        await expectLater(
          send(misinfo, 'different'),
          throwsA(isA<V3PendingReportConflict>()),
        );
        final saved = await h.sessionStore.loadSafety(fixture.alice);
        final pending = saved!['pending'] as Map;
        expect(
          pending.keys,
          unorderedEquals(
            [misinfo, automated, 'spam'].map(
              (reason) =>
                  V3SafetyState.reportId('thread', 'post-1', false, reason),
            ),
          ),
        );
        expect(
          h.service.safety.pendingReports.map((p) => p.note),
          containsAll(['first', 'second', 'third']),
        );
        // Other network-failed entries may also be retried by the same flush.
        // Keep them unavailable to verify that the selected report is sent
        // without removing the others.
        final previous = h.override!;
        h.override = (r) async {
          if (r.url.path == '/api/v3/safety/reports') {
            final body = jsonDecode(r.body) as Map;
            if (body['reason_code'] != automated) {
              return fixture.jsonResponse({'error': 'unavailable'}, 503);
            }
          }
          return previous(r);
        };
        status = 201;
        final id = V3SafetyState.reportId('thread', 'post-1', false, automated);
        expect(
          await h.service.safety.retryReport(
            id,
            expectedGeneration: h.service.safety.generation,
          ),
          isTrue,
        );
        expect(
          h.service.safety.pendingReports.map((p) => p.reasonCode),
          unorderedEquals([misinfo, 'spam']),
        );
      },
    );

    test('migrates legacy queue keys with failure metadata', () async {
      const oldKey = 'report_content:profile:did:elix:zbob';
      Map<String, dynamic>? data = {
        'blocked': <String>[],
        'pending': {
          oldKey: {
            'event_type': 'report_content',
            'entity_type': 'profile',
            'entity_id': fixture.bob,
            'reason_code': misinfo,
            'note': 'legacy note',
          },
          'report_content:thread:old': {
            'event_type': 'report_content',
            'entity_type': 'thread',
            'entity_id': 'old',
            'reason_code': 'spam',
          },
        },
        'pending_failures': {
          oldKey: {'failure': 'unsupportedCategory'},
        },
        'pending_contexts': {
          oldKey: {'author_did': fixture.bob, 'account_report': true},
        },
      };
      final sent = <Map<String, dynamic>>[];
      V3SafetyState make() => V3SafetyState(
        load: (_) async => data,
        save: (_, value) async {
          data = jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
        },
      );
      final state = make();
      await state.activate('alice', (report) async => sent.add(report));
      expect(state.pendingCount, 2);
      final id = V3SafetyState.reportId('profile', fixture.bob, false, misinfo);
      expect(
        state.pendingReport(id)!.failure,
        V3ReportFailure.unsupportedCategory,
      );
      expect(state.pendingReport(id)!.note, 'legacy note');
      expect(state.pendingReport(id)!.authorDid, fixture.bob);
      await state.flush();
      expect(sent.single['reason_code'], 'spam');
      state.dispose();

      final restored = make();
      await restored.activate('alice', (report) async => sent.add(report));
      expect(restored.pendingReports.single.id, id);
      expect(
        restored.pendingReports.single.failure,
        V3ReportFailure.unsupportedCategory,
      );
      restored.dispose();
    });

    test('404, 422 and 429 stop automatic retries', () async {
      Future<void> send(String id, String reason) async {
        await h.service.safety.report(
          authorDid: fixture.bob,
          entityType: 'thread',
          entityId: id,
          reasonCode: reason,
          preserveExisting: true,
        );
      }

      status = 404;
      await send('gone', misinfo);
      status = 422;
      failureBody = {'error': 'invalid_reason_code'};
      await send('invalid', automated);
      status = 429;
      failureBody = {'error': 'report_rate_limited', 'retry_after_ms': 120000};
      await send('limited', 'spam');
      final pending = h.service.safety.pendingReports;
      expect(pending.map((p) => p.failure), [
        V3ReportFailure.contentUnavailable,
        V3ReportFailure.unsupportedCategory,
        V3ReportFailure.rateLimited,
      ]);
      final limited = pending.last;
      expect(limited.canRetry(DateTime.now()), isFalse);
      expect(
        limited.canRetry(DateTime.now().add(const Duration(minutes: 3))),
        isTrue,
      );
      final before = requests().length;
      await h.service.safety.flush();
      expect(requests().length, before);

      await expectLater(
        h.service.safety.report(
          authorDid: fixture.bob,
          entityType: 'profile',
          entityId: fixture.bob,
          reasonCode: misinfo,
        ),
        throwsArgumentError,
      );
      expect(requests().length, before);
    });
  });

  void widgetTest(
    String name,
    Future<void> Function(WidgetTester tester) body,
  ) {
    testWidgets(name, (tester) async {
      h.dispose();
      await start();
      try {
        await body(tester);
      } catch (_) {
        // A failed assertion must not leave periodic timers running.
        await end(tester);
        rethrow;
      }
    });
  }

  widgetTest('content picker has no default and requires details for Other', (
    tester,
  ) async {
    await openReport(tester);
    expect(find.text('A post to review'), findsOneWidget);
    final tiles = tester
        .widgetList<RadioListTile<String>>(find.byType(RadioListTile<String>))
        .toList();
    expect(tiles.map((t) => t.value), V3ReportCategories.ordered);
    expect(tiles.every((t) => !t.selected), isTrue);
    expect(k('report_submit_button'), findsNothing);

    await tap(tester, 'report_reason_other');
    await tap(tester, 'report_submit_button');
    expect(find.text(zh().v3rOtherError), findsOneWidget);
    expect(requests(), isEmpty);
    await enter(tester, 'report_note_field', '需要人工查看');
    await tap(tester, 'report_submit_button');
    expect(payloads().single['note'], '需要人工查看');
    expect(k('v3_report_success'), findsOneWidget);
    await tap(tester, 'v3_report_done');
    expect(find.byType(V3ReportSheet), findsNothing);
    await end(tester);
  });

  for (final value in ['platform', 'board', null]) {
    widgetTest('completion uses reviewer ${value ?? "fallback"}', (
      tester,
    ) async {
      reviewer = value;
      await openReport(tester);
      await tap(tester, 'report_reason_$automated');
      expect(find.text('檢舉這個帳號：bob'), findsOneWidget);
      await tap(tester, 'report_submit_button');
      expect(payloads().single, {
        'event_type': 'report_content',
        'entity_type': 'thread',
        'entity_id': 'post-1',
        'reason_code': automated,
      });
      final request = requests().single;
      expect(request.headers['authorization'], 'Bearer token-1');
      expect(request.headers.containsKey('origin'), isFalse);
      expect(find.text('已收到檢舉'), findsOneWidget);
      expect(
        find.text(
          value == 'board' ? zh().v3rSuccessBoard : zh().v3rSuccessPlatform,
        ),
        findsOneWidget,
      );
      expect(
        find.text('檢舉通常會在一週內審查。'),
        value == 'board' ? findsNothing : findsOneWidget,
      );
      expect(find.textContaining('我們不會個別回覆審查結果'), findsOneWidget);
      expect(find.textContaining('你會收到通知'), findsNothing);
      await end(tester);
    });
  }

  widgetTest('detail drafts survive switching categories and validate input', (
    tester,
  ) async {
    await openReport(tester);
    await tap(tester, 'report_reason_$misinfo');
    await tap(tester, 'v3_report_signal_inaccurate');
    await enter(tester, 'v3_report_source', 'javascript:alert(1)');
    await enter(tester, 'report_note_field', '這段內容有誤');
    await tap(tester, 'report_submit_button');
    expect(find.text(v3ReportSourceError(zh())), findsOneWidget);
    expect(field(tester, 'report_note_field'), '這段內容有誤');
    expect(requests(), isEmpty);

    await tap(tester, 'v3_report_back');
    await tap(tester, 'report_reason_$automated');
    expect(field(tester, 'report_note_field'), '');
    expect(k('v3_report_source'), findsNothing);
    await tap(tester, 'v3_report_signal_high_frequency');
    await tap(tester, 'v3_report_back');
    await tap(tester, 'report_reason_$misinfo');
    expect(field(tester, 'v3_report_source'), 'javascript:alert(1)');
    expect(
      tester.widget<FilterChip>(k('v3_report_signal_inaccurate')).selected,
      isTrue,
    );

    final longSource = 'https://example.org/${'a' * 2049}';
    await enter(tester, 'v3_report_source', longSource);
    await tap(tester, 'report_submit_button');
    expect(find.text(v3ReportSourceError(zh())), findsOneWidget);
    expect(field(tester, 'v3_report_source'), longSource);
    expect(requests(), isEmpty);

    await enter(tester, 'v3_report_source', ' https://example.org/source ');
    await enter(tester, 'report_note_field', '字' * 301);
    expect(field(tester, 'report_note_field').length, 301);
    await tap(tester, 'report_submit_button');
    expect(find.text(zh().v3rNoteError), findsOneWidget);
    expect(requests(), isEmpty);

    await enter(tester, 'report_note_field', '這段內容有誤');
    await tap(tester, 'v3_report_close');
    expect(find.text(zh().v3rDiscardTitle), findsOneWidget);
    await tester.tap(find.text(zh().v3rDiscardKeep));
    await tester.pumpAndSettle();
    expect(field(tester, 'report_note_field'), '這段內容有誤');

    await tap(tester, 'report_submit_button');
    expect(payloads().single, {
      'event_type': 'report_content',
      'entity_type': 'thread',
      'entity_id': 'post-1',
      'reason_code': misinfo,
      'note': '這段內容有誤',
      'source_url': 'https://example.org/source',
      'signals': ['inaccurate'],
    });
    await end(tester);
  });

  widgetTest('failed submission keeps details and retries the same report', (
    tester,
  ) async {
    status = 503;
    gate = Completer<void>();
    await openReport(tester);
    await tap(tester, 'report_reason_$automated');
    await tap(tester, 'v3_report_signal_repeated_content');
    await enter(tester, 'report_note_field', '一直重複');
    await tester.tap(k('report_submit_button'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(
      tester.widget<FilledButton>(k('report_submit_button')).onPressed,
      isNull,
    );
    await tester.tap(k('report_submit_button'), warnIfMissed: false);
    await tester.pump();
    expect(requests().length, 1);
    gate!.complete();
    gate = null;
    await tester.pumpAndSettle();
    expect(find.text(zh().v3rPendingBody), findsOneWidget);
    expect(field(tester, 'report_note_field'), '一直重複');
    expect(
      tester
          .widget<FilterChip>(k('v3_report_signal_repeated_content'))
          .selected,
      isTrue,
    );

    await tap(tester, 'v3_report_close');
    final restored = h.service.safety.pendingReports.single;
    expect(restored.details!['signals'], ['repeated_content']);

    await openReport(tester, restored: restored);
    await tap(tester, 'v3_report_edit_pending');
    expect(h.service.safety.pendingCount, 0);
    expect(field(tester, 'report_note_field'), '一直重複');
    expect(
      tester
          .widget<FilterChip>(k('v3_report_signal_repeated_content'))
          .selected,
      isTrue,
    );
    await enter(tester, 'report_note_field', '修改後的說明');
    await tap(tester, 'report_submit_button');
    status = 201;
    await tap(tester, 'report_submit_button');
    expect(k('v3_report_success'), findsOneWidget);
    expect(payloads()[1], payloads()[2]);
    expect(h.service.safety.pendingCount, 0);
    await end(tester);
  });

  widgetTest('duplicate receipt allows choosing another reason', (
    tester,
  ) async {
    status = 200;
    reviewer = 'board';
    await openReport(tester);
    await tap(tester, 'report_reason_spam');
    await enter(tester, 'report_note_field', '新的補充');
    await tap(tester, 'report_submit_button');
    expect(find.text(zh().v3rDuplicateTitle), findsOneWidget);
    expect(find.text(zh().v3rDuplicateBoard(zh().v3rCatSpam)), findsOneWidget);
    expect(find.text(zh().v3rDuplicateExtra), findsOneWidget);
    expect(find.text('新的補充'), findsOneWidget);
    expect(find.textContaining('我們不會個別回覆審查結果'), findsOneWidget);

    await tap(tester, 'v3_report_choose_another');
    status = 201;
    await tap(tester, 'report_reason_$automated');
    await tap(tester, 'report_submit_button');
    expect(k('v3_report_success'), findsOneWidget);
    expect(payloads().map((p) => p['reason_code']), ['spam', automated]);
    await end(tester);
  });

  widgetTest('profile hides misinformation and reports the account DID', (
    tester,
  ) async {
    await host(tester, (context) async {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => V3PublicProfile(
            did: fixture.bob,
            handle: 'bob',
            posts: const [],
            service: h.service,
            onOpen: (_) {},
          ),
        ),
      );
    });
    await tap(tester, 'v3_safety_menu_profile_${fixture.bob}');
    expect(k('v3_report_content'), findsNothing);
    await tap(tester, 'v3_report_account');
    final tiles = tester.widgetList<RadioListTile<String>>(
      find.byType(RadioListTile<String>),
    );
    expect(tiles.map((t) => t.value), V3ReportCategories.accountOrdered);
    expect(k('report_reason_$misinfo'), findsNothing);
    status = 422;
    failureBody = {'error': 'invalid_reason_code'};
    await tap(tester, 'report_reason_$automated');
    await enter(tester, 'report_note_field', '帳號說明');
    await tap(tester, 'report_submit_button');
    expect(find.text(zh().v3rErrorCategory), findsOneWidget);
    expect(field(tester, 'report_note_field'), '帳號說明');
    expect(payloads().single['entity_type'], 'profile');
    expect(payloads().single['entity_id'], fixture.bob);
    await end(tester);
  });

  widgetTest('rejected legacy profile misinformation is explained', (
    tester,
  ) async {
    const oldKey = 'report_content:profile:did:elix:zbob';
    await h.sessionStore.saveSafety(fixture.alice, {
      'blocked': <String>[],
      'pending': {
        oldKey: {
          'event_type': 'report_content',
          'entity_type': 'profile',
          'entity_id': fixture.bob,
          'reason_code': misinfo,
          'note': '保留這段說明',
        },
      },
      'pending_contexts': {
        oldKey: {'author_did': fixture.bob, 'account_report': true},
      },
    });
    status = 422;
    failureBody = {'error': 'invalid_reason_code'};
    await h.service.reloadSafety();
    await tester.pumpAndSettle();
    final pending = h.service.safety.pendingReports.single;
    expect(pending.failure, V3ReportFailure.unsupportedCategory);
    await openReport(
      tester,
      item: const AppViewTimelineItem(
        entityType: 'profile',
        entityId: fixture.bob,
        authorDid: fixture.bob,
        payload: {},
      ),
      restored: pending,
    );
    expect(find.text(zh().v3rProfileMisinfoError), findsOneWidget);
    expect(field(tester, 'report_note_field'), '保留這段說明');
    await end(tester);
  });

  widgetTest('storage failure preserves unsaved input and allows retry', (
    tester,
  ) async {
    h.dispose();
    final store = _FailingStore();
    await start(store: store);
    await openReport(tester);
    await tap(tester, 'report_reason_$misinfo');
    await enter(tester, 'report_note_field', '尚未儲存');
    await enter(tester, 'v3_report_source', 'https://example.org');
    store.failWrites = true;
    await tap(tester, 'report_submit_button');
    expect(find.text(zh().v3rErrorSave), findsOneWidget);
    expect(field(tester, 'report_note_field'), '尚未儲存');
    expect(field(tester, 'v3_report_source'), 'https://example.org');
    expect(requests(), isEmpty);
    store.failWrites = false;
    await tap(tester, 'report_submit_button');
    expect(k('v3_report_success'), findsOneWidget);
    await end(tester);
  });

  widgetTest('authentication and rate limit errors retain input', (
    tester,
  ) async {
    status = 401;
    await openReport(tester);
    await tap(tester, 'report_reason_$misinfo');
    await enter(tester, 'report_note_field', '登入後再送');
    await tap(tester, 'report_submit_button');
    expect(find.text(zh().v3rErrorAuth), findsOneWidget);
    expect(field(tester, 'report_note_field'), '登入後再送');
    status = 429;
    failureBody = {'error': 'report_rate_limited', 'retry_after_ms': 60000};
    await tap(tester, 'report_submit_button');
    expect(find.text(zh().v3rLimitBody(1)), findsOneWidget);
    expect(
      tester.widget<FilledButton>(k('report_submit_button')).onPressed,
      isNull,
    );
    await end(tester);
  });

  widgetTest('mismatched receipt category does not show success', (
    tester,
  ) async {
    responseReason = 'spam';
    await openReport(tester);
    await tap(tester, 'report_reason_$misinfo');
    await tap(tester, 'report_submit_button');
    expect(k('v3_report_success'), findsNothing);
    expect(find.text(zh().v3rMismatch(zh().v3rCatSpam)), findsOneWidget);
    expect(h.service.safety.pendingCount, 1);
    await end(tester);
  });

  widgetTest('account change closes the sheet and does not send', (
    tester,
  ) async {
    await openReport(tester);
    await tap(tester, 'report_reason_$misinfo');
    await enter(tester, 'report_note_field', '私人內容');
    h.did = fixture.bob;
    final switching = h.login();
    await tester.pumpAndSettle();
    await switching;
    await tester.pumpAndSettle();
    expect(find.text('私人內容'), findsNothing);
    expect(find.byType(V3ReportSheet), findsNothing);
    expect(requests(), isEmpty);
    await end(tester);
  });

  widgetTest('safety screen lists and cancels a queued report', (tester) async {
    status = 503;
    await h.service.safety.report(
      authorDid: fixture.bob,
      entityType: 'thread',
      entityId: 'post-1',
      reasonCode: automated,
      note: '待送內容',
    );
    await host(tester, (context) async {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => V3SafetyScreen(service: h.service),
        ),
      );
    });
    expect(find.text('待送內容'), findsOneWidget);
    final id = V3SafetyState.reportId('thread', 'post-1', false, automated);
    await tap(tester, 'v3_pending_cancel_$id');
    await tap(tester, 'v3_pending_delete_confirm');
    expect(h.service.safety.pendingCount, 0);
    await end(tester);
  });

  widgetTest('narrow screen with large text can complete a report', (
    tester,
  ) async {
    await openReport(tester, size: const Size(320, 640), textScale: 1.6);
    await tap(tester, 'report_reason_$misinfo');
    await tap(tester, 'v3_report_signal_misleading');
    await enter(tester, 'report_note_field', '小螢幕');
    await tap(tester, 'report_submit_button');
    expect(tester.takeException(), isNull);
    expect(k('v3_report_success'), findsOneWidget);
    await end(tester);
  });

  for (final profile in [false, true]) {
    widgetTest(
      'shared legacy dialog labels new categories: ${profile.toString()}',
      (tester) async {
        ReportDraft? draft;
        await host(tester, (context) async {
          draft = await showReportDialog(context, profile: profile);
        });
        expect(
          k('report_reason_$misinfo'),
          profile ? findsNothing : findsOneWidget,
        );
        expect(find.text('疑似自動化或 AI 帳號'), findsOneWidget);
        if (!profile) {
          expect(find.text('疑似假資訊'), findsOneWidget);
          await tap(tester, 'report_reason_$misinfo');
        } else {
          await tap(tester, 'report_reason_$automated');
        }
        await tap(tester, 'report_submit_button');
        expect(draft!.reasonCode, profile ? automated : misinfo);
        await end(tester);
      },
    );
  }

  widgetTest('moderation labels show new and unknown reasons', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Column(
            children: [
              Text(moderationReasonLabel(context, misinfo)),
              Text(moderationReasonLabel(context, automated)),
              Text(moderationReasonLabel(context, 'future_code')),
            ],
          ),
        ),
      ),
    );
    expect(find.text('疑似假資訊'), findsOneWidget);
    expect(find.text('疑似自動化或 AI 帳號'), findsOneWidget);
    expect(find.text('其他原因'), findsOneWidget);
    expect(find.text('future_code'), findsNothing);
    await end(tester);
  });

  group('structured report outbox', () {
    tearDown(endUnit);

    Future<bool> submit(
      String reason, {
      String? note,
      String? sourceUrl,
      List<String>? signals,
    }) => h.service.safety.report(
      authorDid: fixture.bob,
      entityType: 'thread',
      entityId: 'post-1',
      reasonCode: reason,
      note: note,
      sourceUrl: sourceUrl,
      signals: signals,
      preserveExisting: true,
    );

    test(
      'persists new structured fields and sends them after restart',
      () async {
        status = 503;
        expect(
          await submit(
            misinfo,
            note: 'my note',
            sourceUrl: ' https://example.org/source ',
            signals: ['misleading'],
          ),
          isFalse,
        );
        expect(
          await submit(
            automated,
            sourceUrl: 'invalid link ignored for this reason',
            signals: ['repeated_content'],
          ),
          isFalse,
        );
        final saved = (await h.sessionStore.loadSafety(fixture.alice))!;
        final pending = saved['pending'] as Map;
        final first = Map<String, dynamic>.from(
          pending[V3SafetyState.reportId('thread', 'post-1', false, misinfo)]
              as Map,
        );
        final second = Map<String, dynamic>.from(
          pending[V3SafetyState.reportId('thread', 'post-1', false, automated)]
              as Map,
        );
        expect(first['note'], 'my note');
        expect(first['source_url'], 'https://example.org/source');
        expect(first['signals'], ['misleading']);
        expect(second['signals'], ['repeated_content']);
        expect(second.containsKey('source_url'), isFalse);
        expect(second.containsKey('note'), isFalse);

        var data = jsonDecode(jsonEncode(saved)) as Map<String, dynamic>;
        final sent = <Map<String, dynamic>>[];
        final restored = V3SafetyState(
          load: (_) async => data,
          save: (_, value) async {
            data = jsonDecode(jsonEncode(value)) as Map<String, dynamic>;
          },
        );
        addTearDown(restored.dispose);
        await restored.activate(
          fixture.alice,
          (report) async => sent.add(Map<String, dynamic>.from(report)),
        );
        await restored.flush();
        expect(sent, unorderedEquals([first, second]));
        expect(restored.pendingCount, 0);
      },
    );

    test(
      'old queued reports with details in the note still send unchanged',
      () async {
        final oldNote = [
          '[Elix report details v1]',
          'Signals: outdated (Outdated information)',
          'Source: https://example.org/old',
          'Details:',
          'old free text',
        ].join('\n');
        final id = V3SafetyState.reportId('thread', 'post-1', false, misinfo);
        final old = <String, dynamic>{
          'event_type': 'report_content',
          'entity_type': 'thread',
          'entity_id': 'post-1',
          'reason_code': misinfo,
          'note': oldNote,
        };
        await h.sessionStore.saveSafety(fixture.alice, {
          'blocked': <String>[],
          'pending': {id: old},
          'pending_contexts': {
            id: {
              'author_did': fixture.bob,
              'account_report': false,
              'details': {
                'text': 'old free text',
                'signals': ['outdated'],
                'source': 'https://example.org/old',
              },
            },
          },
        });
        status = 503;
        h.did = fixture.bob;
        await h.login();
        h.did = fixture.alice;
        await h.login();
        await h.service.safety.flush();
        expect(h.service.safety.pendingReports.single.note, oldNote);

        // A new entry must not rewrite or discard the older queued entry.
        expect(await submit(automated, signals: ['high_frequency']), isFalse);
        status = 201;
        await h.service.safety.retryAll();
        final delivered = payloads().where((p) => p['reason_code'] == misinfo);
        expect(delivered, isNotEmpty);
        for (final payload in delivered) {
          expect(payload, old);
        }
        expect(h.service.safety.pendingCount, 0);
      },
    );

    test('invalid details are rejected before saving or sending', () async {
      await expectLater(
        submit(misinfo, sourceUrl: 'ftp://example.org'),
        throwsA(
          isA<V3ReportDetailsException>().having(
            (e) => e.code,
            'code',
            'invalid_source_url',
          ),
        ),
      );
      await expectLater(
        submit(misinfo, sourceUrl: 'https://example.org/${'a' * 2048}'),
        throwsA(isA<V3ReportDetailsException>()),
      );
      for (final reason in [misinfo, automated, 'spam']) {
        await expectLater(
          submit(
            reason,
            signals: [reason == misinfo ? 'high_frequency' : 'inaccurate'],
          ),
          throwsA(
            isA<V3ReportDetailsException>().having(
              (e) => e.code,
              'code',
              'invalid_signals',
            ),
          ),
        );
      }
      expect(h.service.safety.pendingCount, 0);
      expect(requests(), isEmpty);
    });

    test('different details for an existing report are a conflict', () async {
      status = 503;
      await submit(misinfo, sourceUrl: 'https://example.org/one');
      await expectLater(
        submit(misinfo, sourceUrl: 'https://example.org/two'),
        throwsA(isA<V3PendingReportConflict>()),
      );
      expect(
        h.service.safety.pendingReports.single.sourceUrl,
        'https://example.org/one',
      );
    });
  });

  widgetTest('automated report omits a source left under misinformation', (
    tester,
  ) async {
    await openReport(tester);
    await tap(tester, 'report_reason_$misinfo');
    await tap(tester, 'v3_report_signal_inaccurate');
    await enter(tester, 'v3_report_source', 'https://example.org/source');
    await tap(tester, 'v3_report_back');
    await tap(tester, 'report_reason_$automated');
    await tap(tester, 'v3_report_signal_appears_automated');
    await tap(tester, 'v3_report_signal_high_frequency');
    await enter(tester, 'report_note_field', '  自動回覆  ');
    await tap(tester, 'report_submit_button');
    expect(payloads().single, {
      'event_type': 'report_content',
      'entity_type': 'thread',
      'entity_id': 'post-1',
      'reason_code': automated,
      'note': '自動回覆',
      'signals': ['high_frequency', 'appears_automated'],
    });
    await end(tester);
  });

  widgetTest(
    'a valid long source is sent separately from a 300-character note',
    (tester) async {
      await openReport(tester);
      await tap(tester, 'report_reason_$misinfo');
      const prefix = 'https://example.org/';
      final source = prefix + 'a' * (2048 - prefix.length);
      await enter(tester, 'v3_report_source', source);
      await enter(tester, 'report_note_field', '字' * 300);
      await tap(tester, 'report_submit_button');
      expect(payloads().single['source_url'], source);
      expect(payloads().single['note'], '字' * 300);
      expect(payloads().single.containsKey('signals'), isFalse);
      expect(k('v3_report_success'), findsOneWidget);
      await end(tester);
    },
  );

  for (final code in ['invalid_source_url', 'invalid_signals']) {
    widgetTest('422 $code shows an inline error and keeps input for retry', (
      tester,
    ) async {
      status = 422;
      failureBody = {'error': code};
      final source = code == 'invalid_source_url';
      final reason = source ? misinfo : automated;
      final signal = source ? 'inaccurate' : 'high_frequency';
      await openReport(tester);
      await tap(tester, 'report_reason_$reason');
      await tap(tester, 'v3_report_signal_$signal');
      if (source) {
        await enter(tester, 'v3_report_source', 'https://example.org/first');
      }
      await enter(tester, 'report_note_field', '保留這段說明');
      await tap(tester, 'report_submit_button');

      final message = source
          ? v3ReportSourceError(zh(), server: true)
          : v3ReportSignalsError(zh());
      expect(find.text(message), findsOneWidget);
      if (source) {
        expect(
          tester.widget<TextField>(k('v3_report_source')).decoration!.errorText,
          message,
        );
        expect(field(tester, 'v3_report_source'), 'https://example.org/first');
      } else {
        expect(k('v3_report_signals_error'), findsOneWidget);
      }
      expect(field(tester, 'report_note_field'), '保留這段說明');
      expect(
        tester.widget<FilterChip>(k('v3_report_signal_$signal')).selected,
        isTrue,
      );
      final pending = h.service.safety.pendingReports.single;
      expect(
        pending.failure,
        source
            ? V3ReportFailure.invalidSourceUrl
            : V3ReportFailure.invalidSignals,
      );
      await h.service.safety.flush();
      expect(requests().length, 1);

      if (source) {
        await enter(tester, 'v3_report_source', 'javascript:alert(1)');
        await tap(tester, 'report_submit_button');
        expect(find.text(v3ReportSourceError(zh())), findsOneWidget);
        expect(requests().length, 1);
        await enter(tester, 'v3_report_source', 'https://example.org/fixed');
      } else {
        await tap(tester, 'v3_report_signal_high_frequency');
        await tap(tester, 'v3_report_signal_repeated_content');
      }
      status = 201;
      await tap(tester, 'report_submit_button');
      expect(k('v3_report_success'), findsOneWidget);
      expect(requests().length, 2);
      expect(payloads().last['note'], '保留這段說明');
      if (source) {
        expect(payloads().last['source_url'], 'https://example.org/fixed');
      } else {
        expect(payloads().last['signals'], ['repeated_content']);
      }
      expect(h.service.safety.pendingCount, 0);
      await end(tester);
    });
  }

  widgetTest(
    'legacy dialog returns structured details and validates the source',
    (tester) async {
      ReportDraft? draft;
      await host(tester, (context) async {
        draft = await showReportDialog(context);
      });
      await tap(tester, 'report_reason_$misinfo');
      await tap(tester, 'v3_report_signal_unsourced');
      await enter(tester, 'v3_report_source', 'file:///tmp/a');
      await enter(tester, 'report_note_field', '補充');
      await tap(tester, 'report_submit_button');
      expect(draft, isNull);
      expect(find.text(v3ReportSourceError(zh())), findsOneWidget);
      await enter(tester, 'v3_report_source', 'https://example.org');
      await tap(tester, 'report_submit_button');
      expect(draft!.sourceUrl, 'https://example.org');
      expect(draft!.signals, ['unsourced']);
      expect(draft!.note, '補充');
      await end(tester);
    },
  );
}
