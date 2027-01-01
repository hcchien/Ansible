import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/consensus_dual_reports.dart';
import 'deliberation_highlights.dart';

String consensusCohortName(BuildContext context, ConsensusCohort c) =>
    c == ConsensusCohort.verifiedHuman
    ? context.uiCopy(zh: '已驗證參與者', en: 'Verified participants')
    : context.uiCopy(zh: '全體意見', en: 'All opinions');

String consensusClassificationName(
  BuildContext context,
  ConsensusClassification c,
) => switch (c) {
  ConsensusClassification.crossGroupAgree => context.uiCopy(
    zh: '共同認同',
    en: 'Common agreement',
  ),
  ConsensusClassification.crossGroupDisagree => context.uiCopy(
    zh: '共同反對',
    en: 'Common disagreement',
  ),
  ConsensusClassification.polarized => context.uiCopy(
    zh: '兩邊看法不同',
    en: 'Two sides differ',
  ),
  ConsensusClassification.overallSplit => context.uiCopy(
    zh: '整體接近各半',
    en: 'Overall, close to an even split',
  ),
  ConsensusClassification.other => context.uiCopy(
    zh: '其他觀點',
    en: 'Other viewpoints',
  ),
};

String _unpublished(BuildContext context) => context.uiCopy(
  zh: '這項暫時不公開比例',
  en: 'Percentages for this viewpoint are not public',
);

String consensusStatusText(
  BuildContext context,
  ConsensusCohort c,
  ConsensusCohortReport r,
) => switch (r) {
  ConsensusBelowThreshold b when b.threshold == null => context.uiCopy(
    zh: '暫時無法顯示',
    en: 'Temporarily unavailable',
  ),
  ConsensusBelowThreshold b when b.participantCount == null => context.uiCopy(
    zh: '樣本不足',
    en: 'Not enough responses',
  ),
  ConsensusBelowThreshold b when b.participantCount! >= b.threshold! =>
    context.uiCopy(
      zh: '已有 ${b.participantCount} 人回應，目前尚未公開比例',
      en: '${b.participantCount} people have responded. Percentages are not public yet',
    ),
  ConsensusBelowThreshold b => '${b.participantCount}/${b.threshold}',
  ConsensusReadyCohort ready => context.uiCopy(
    zh: '${ready.participantCount} 個帳號',
    en: '${ready.participantCount} accounts',
  ),
  ConsensusMissingCohort _ =>
    c == ConsensusCohort.verifiedHuman
        ? context.uiCopy(
            zh: '無法載入已驗證參與者',
            en: "Couldn't load verified participants",
          )
        : context.uiCopy(zh: '無法載入全體意見', en: "Couldn't load all opinions"),
  ConsensusSyncingCohort _ => context.uiCopy(
    zh: '結果正在同步',
    en: 'Results are syncing',
  ),
  ConsensusUnavailableCohort u =>
    u.privacySuppressed
        ? _unpublished(context)
        : switch (u.status) {
            'under_review' => context.uiCopy(
              zh: '短時間參與增加，結果複核中',
              en: 'Participation rose quickly; results are under review',
            ),
            'recomputing' => context.uiCopy(
              zh: '資料變動，重新統計中',
              en: 'Data changed; recalculating',
            ),
            'unavailable' => context.uiCopy(
              zh: '統計暫不可用',
              en: 'Statistics temporarily unavailable',
            ),
            'insufficient' => context.uiCopy(
              zh: '尚未公開比例',
              en: 'Results not yet public',
            ),
            _ => context.uiCopy(zh: '暫時無法顯示', en: 'Temporarily unavailable'),
          },
};

class ConsensusCohortStatus extends StatelessWidget {
  const ConsensusCohortStatus({
    super.key,
    required this.cohort,
    required this.report,
    this.closed = false,
    this.onRetry,
    this.busy = false,
    this.compact = false,
  });

  final ConsensusCohort cohort;
  final ConsensusCohortReport report;
  final bool closed, busy, compact;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final name = consensusCohortName(context, cohort);
    final r = report;
    final theme = Theme.of(context);
    if (r is ConsensusBelowThreshold &&
        r.participantCount != null &&
        r.threshold != null) {
      final n = r.participantCount!, t = r.threshold!;
      final text = n >= t
          ? '$name · ${consensusStatusText(context, cohort, r)}'
          : '$name $n/$t';
      final semantic = context.uiCopy(
        zh: '$name回應進度，已有 $n 人回應，至少需要 $t 人',
        en: '$name response progress: $n people have responded; at least $t needed',
      );
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              key: Key('cohort-progress-${cohort.apiName}'),
              label: semantic,
              excludeSemantics: true,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(text, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(
                    key: Key('cohort-bar-${cohort.apiName}'),
                    value: (n / t).clamp(0.0, 1.0).toDouble(),
                    color: theme.colorScheme.outline,
                    minHeight: 6,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ],
              ),
            ),
            if (closed && !compact)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  context.uiCopy(
                    zh: '結案時有 $n 人回應，未公開比例',
                    en: '$n people had responded when this closed. Percentages were not published',
                  ),
                  style: theme.textTheme.bodySmall,
                ),
              ),
          ],
        ),
      );
    }

    final recheck =
        r is ConsensusUnavailableCohort &&
        (r.status == 'under_review' || r.status == 'recomputing');
    final retry =
        recheck ||
        r is ConsensusMissingCohort ||
        r is ConsensusSyncingCohort ||
        (r is ConsensusUnavailableCohort &&
            (r.status == 'unavailable' || r.status == 'invalid'));
    final status = consensusStatusText(context, cohort, r);
    return Padding(
      key: Key('cohort-status-${cohort.apiName}'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(r is ConsensusMissingCohort ? status : '$name · $status'),
          if (!compact && retry && onRetry != null)
            TextButton(
              onPressed: busy ? null : onRetry,
              child: Text(
                busy
                    ? context.uiCopy(zh: '重試中…', en: 'Retrying…')
                    : recheck
                    ? context.uiCopy(zh: '重新檢查', en: 'Check again')
                    : context.uiCopy(zh: '重試', en: 'Retry'),
              ),
            ),
        ],
      ),
    );
  }
}

class ConsensusReadViewpointsButton extends StatefulWidget {
  const ConsensusReadViewpointsButton({
    super.key,
    required this.onOpen,
    this.primary = false,
  });

  final Future<void> Function() onOpen;
  final bool primary;

  @override
  State<ConsensusReadViewpointsButton> createState() =>
      _ConsensusReadViewpointsButtonState();
}

class _ConsensusReadViewpointsButtonState
    extends State<ConsensusReadViewpointsButton> {
  final focus = FocusNode();

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  Future<void> open() async {
    await widget.onOpen();
    if (mounted) focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final label = Text(context.uiCopy(zh: '先讀觀點', en: 'Read viewpoints'));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: widget.primary
            ? FilledButton(focusNode: focus, onPressed: open, child: label)
            : TextButton(focusNode: focus, onPressed: open, child: label),
      ),
    );
  }
}

List<Map> consensusStatements(Object? raw) =>
    raw is List ? raw.whereType<Map>().toList() : const [];

num _created(Map s) => s['created'] is num ? s['created'] as num : 0;

bool consensusHasViewpoints(Map topic) =>
    consensusStatements(topic['statements'])
        .any((s) => s['kind'] == 'ordinary');

class ConsensusViewpointsScreen extends StatelessWidget {
  const ConsensusViewpointsScreen({
    super.key,
    required this.statements,
    this.canRespond = false,
    this.requirement,
    this.onThread,
  });

  final List<Map> statements;
  final bool canRespond;
  final String? requirement;
  final Future<void> Function(String threadId)? onThread;

  @override
  Widget build(BuildContext context) {
    final anchors = statements.where((s) => s['kind'] == 'anchor');
    final ordinary = statements.where((s) => s['kind'] == 'ordinary').toList()
      ..sort((a, b) => _created(b).compareTo(_created(a)));
    Widget respond() => Wrap(
      spacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(context.uiCopy(zh: '回答觀點', en: 'Respond to viewpoints')),
        ),
        if (requirement != null) Text(requirement!),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(context.uiCopy(zh: '各方觀點', en: 'Viewpoints')),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              context.uiCopy(
                zh: '閱讀觀點不會送出回答。',
                en: 'Reading viewpoints does not submit a response.',
              ),
            ),
            Text(context.uiCopy(zh: '依時間排序，新的在前', en: 'Newest first')),
            if (canRespond) respond(),
            for (final s in anchors)
              Card(child: ListTile(title: Text('${s["text"] ?? ''}'))),
            if (ordinary.isEmpty)
              Text(
                context.uiCopy(
                  zh: '目前沒有可閱讀的觀點',
                  en: 'There are no viewpoints to read',
                ),
              ),
            for (final s in ordinary)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${s["text"] ?? ''}'),
                      if (s['source_thread_id'] != null && onThread != null)
                        TextButton(
                          onPressed: () =>
                              onThread!(s['source_thread_id'].toString()),
                          child: Text(
                            context.uiCopy(zh: '原討論串', en: 'Original thread'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            if (canRespond) respond(),
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(context.uiCopy(zh: '返回結果', en: 'Back to results')),
            ),
          ],
        ),
      ),
    );
  }
}

Future<bool> openConsensusViewpoints(
  BuildContext context,
  Map topic, {
  String? requirement,
  Future<void> Function(Map topic, String threadId)? onThread,
}) async {
  // Copy only public statement text; no statistics are passed to this page.
  final copy = <Map>[
    for (final s in consensusStatements(topic['statements']))
      {
        'id': s['id'],
        'text': s['text'],
        'kind': s['kind'],
        'created': s['created'],
        'source_thread_id': s['source_thread_id'],
      },
  ];
  final result = await Navigator.of(context).push<bool>(
    MaterialPageRoute(
      builder: (_) => ConsensusViewpointsScreen(
        statements: copy,
        canRespond: topic['status'] == 'collecting',
        requirement: requirement,
        onThread: onThread == null ? null : (id) => onThread(topic, id),
      ),
    ),
  );
  return result == true;
}

class ConsensusDualResults extends StatefulWidget {
  const ConsensusDualResults({
    super.key,
    required this.topic,
    required this.reports,
    required this.mode,
    required this.onModeChanged,
    required this.chronological,
    required this.onChronologicalChanged,
    this.onRetry,
    this.onReadViewpoints,
    this.onDiscussion,
    this.onBack,
    this.busy = false,
    this.answers = const {},
    this.seen = 0,
    this.threadAction,
  });

  final Map<String, dynamic> topic;
  final DualCohortReports reports;
  final ConsensusComparisonMode mode;
  final ValueChanged<ConsensusComparisonMode> onModeChanged;
  final bool chronological;
  final ValueChanged<bool> onChronologicalChanged;
  final VoidCallback? onRetry, onDiscussion, onBack;
  final Future<void> Function()? onReadViewpoints;
  final bool busy;
  final Map<String, int> answers;
  final int seen;
  final Widget Function(Map statement)? threadAction;

  @override
  State<ConsensusDualResults> createState() => _ConsensusDualResultsState();
}

class _ConsensusDualResultsState extends State<ConsensusDualResults> {
  final expanded = <int>{};

  String tr(String zh, String en) => context.uiCopy(zh: zh, en: en);
  DualCohortReports get reports => widget.reports;

  List<ConsensusCohort> get visible => switch (widget.mode) {
    ConsensusComparisonMode.compare => ConsensusCohort.values,
    ConsensusComparisonMode.verifiedHuman => const [
      ConsensusCohort.verifiedHuman,
    ],
    ConsensusComparisonMode.allAccounts => const [ConsensusCohort.allAccounts],
  };

  (ConsensusCohort, ConsensusClassification)? grouping(Map s) {
    final id = s['id'].toString();
    for (final c in visible) {
      final classification = reports.item(c, id)?.classification;
      if (classification != null) return (c, classification);
    }
    return null;
  }

  Widget card(List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );

  String percent(double value) => '${(value * 100).round()}%';

  Widget ratioText(double ratio, {required bool agree}) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final p = percent(ratio);
    return Text(
      agree ? tr('同意 $p', 'Agree $p') : tr('不同意 $p', 'Disagree $p'),
      style: TextStyle(
        color: agree
            ? Color(dark ? 0xff64debf : 0xff087662)
            : Color(dark ? 0xffffab94 : 0xffb6442c),
      ),
    );
  }

  Widget row(Map s, ConsensusCohort c) {
    final id = s['id'].toString();
    final r = reports[c];
    final name = consensusCohortName(context, c);
    if (r is! ConsensusReadyCohort) {
      return ConsensusCohortStatus(
        cohort: c,
        report: r,
        closed: widget.topic['status'] != 'collecting',
        compact: true,
      );
    }
    final item = r.item(id);
    final key = Key('cohort-item-${c.apiName}-$id');
    if (item == null || item.classification == null) {
      return Padding(
        key: key,
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, style: Theme.of(context).textTheme.titleSmall),
            Text(_unpublished(context)),
          ],
        ),
      );
    }
    final a = item.privacySuppressed ? null : item.agreeRatio;
    final d = item.privacySuppressed ? null : item.disagreeRatio;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '$name · ${consensusClassificationName(context, item.classification!)}',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          if (a != null && d != null) ...[
            const SizedBox(height: 4),
            ExcludeSemantics(
              child: LinearProgressIndicator(
                value: a,
                color: Color(dark ? 0xff64debf : 0xff087662),
                backgroundColor: Color(dark ? 0xffffab94 : 0xffb6442c),
                minHeight: 10,
                borderRadius: BorderRadius.circular(8),
                trackGap: 0,
                stopIndicatorRadius: 0,
              ),
            ),
            const SizedBox(height: 8),
          ],
          if (a == null && d == null)
            Text(_unpublished(context))
          else
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                a != null
                    ? ratioText(a, agree: true)
                    : Text(_unpublished(context)),
                d != null
                    ? ratioText(d, agree: false)
                    : Text(_unpublished(context)),
              ],
            ),
          if (!item.privacySuppressed &&
              item.reasonCodes.any(
                (code) => code != 'pending_changes' && code != 'insufficient_n',
              ))
            Text(
              tr(
                '跨立場比較未涵蓋所有人。',
                'The comparison across stances does not include everyone.',
              ),
            ),
        ],
      ),
    );
  }

  Widget heading(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleLarge),
    ),
  );

  Widget resultCard(Map s) {
    final id = s['id'].toString();
    final g = grouping(s);
    final answer = widget.answers[id];
    return KeyedSubtree(
      key: Key('dual-statement-$id'),
      child: card([
        if (widget.mode == ConsensusComparisonMode.compare &&
            g != null &&
            g.$1 == ConsensusCohort.allAccounts)
          Text(tr('依全體意見分類', 'Grouped by all opinions')),
        if (widget.seen > 0 && _created(s) > widget.seen) Text(tr('新增', 'New')),
        heading(s['text']?.toString() ?? ''),
        for (final c in visible) row(s, c),
        if (reports.differs(id)) ...[
          Text(
            tr(
              '≠ 兩組樣本結果不同　同意率相差至少 15 個百分點',
              '≠ The two samples differ　Agreement differs by at least 15 percentage points',
            ),
          ),
          if (widget.mode != ConsensusComparisonMode.compare)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                onPressed: () =>
                    widget.onModeChanged(ConsensusComparisonMode.compare),
                child: Text(tr('並列比較', 'Compare both')),
              ),
            ),
        ],
        if (answer != null && answer >= 0 && answer < 3)
          Text(
            '${tr("我的回應", "My response")} · '
            '${[tr("同意", "Agree"), tr("不同意", "Disagree"), tr("跳過", "Skipped")][answer]}',
          ),
        if (widget.threadAction != null && s['source_thread_id'] != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: widget.threadAction!(s),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final closed = widget.topic['status'] != 'collecting';
    final shown = visible;
    final ready = <ConsensusReadyCohort>[
      for (final c in shown)
        if (reports[c] case final ConsensusReadyCohort r) r,
    ];
    final anyReady = ready.isNotEmpty;
    final allReady = ready.length == shown.length;
    final allBelow = shown.every((c) => reports[c] is ConsensusBelowThreshold);
    final times = <String>{
      for (final r in ready)
        if (r.asOf != null) r.asOf!,
    };
    final statements = consensusStatements(widget.topic['statements'])
        .where((s) => s['kind'] == 'ordinary')
        .toList();

    List<Map> ofTypes(List<ConsensusClassification> types) => [
      for (final type in types)
        for (final s in statements)
          if (grouping(s)?.$2 == type) s,
    ];
    final sections = <(String, List<Map>)>[
      (
        tr('共同認同', 'Common ground'),
        ofTypes([
          ConsensusClassification.crossGroupAgree,
          ConsensusClassification.crossGroupDisagree,
        ]),
      ),
      (
        tr('看法最不同', 'Most divided'),
        ofTypes([
          ConsensusClassification.polarized,
          ConsensusClassification.overallSplit,
        ]),
      ),
      (
        tr('其他觀點', 'Other viewpoints'),
        ofTypes([ConsensusClassification.other]),
      ),
      (
        tr('仍需更多回應', 'More responses needed'),
        [
          for (final s in statements)
            if (grouping(s) == null) s,
        ],
      ),
    ];
    final differences = statements
        .where((s) => reports.differs(s['id'].toString()))
        .length;
    final chronological = [...statements]
      ..sort((a, b) => _created(b).compareTo(_created(a)));
    final verified = reports.verifiedHuman;
    final legacyVerified =
        verified is ConsensusReadyCohort && verified.algorithmVersion == '1.0';

    return Column(
      key: const Key('consensus-dual-results'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          label: tr('選擇要查看的結果', 'Choose which results to view'),
          container: true,
          child: Wrap(
            spacing: 8,
            children: [
              for (final mode in ConsensusComparisonMode.values)
                Semantics(
                  selected: widget.mode == mode,
                  inMutuallyExclusiveGroup: true,
                  child: ChoiceChip(
                    key: Key('consensus-mode-${mode.name}'),
                    selected: widget.mode == mode,
                    label: Text(switch (mode) {
                      ConsensusComparisonMode.compare => tr(
                        '並列比較',
                        'Compare both',
                      ),
                      ConsensusComparisonMode.verifiedHuman =>
                        consensusCohortName(
                          context,
                          ConsensusCohort.verifiedHuman,
                        ),
                      ConsensusComparisonMode.allAccounts =>
                        consensusCohortName(
                          context,
                          ConsensusCohort.allAccounts,
                        ),
                    }),
                    onSelected: (_) => widget.onModeChanged(mode),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (allBelow)
          Text(
            closed
                ? tr(
                    '這場審議未公開統計結果',
                    'No statistics were published for this deliberation',
                  )
                : tr('還沒有可公開的結果', 'No public results yet'),
            style: theme.textTheme.titleMedium,
          ),
        for (final c in shown)
          ConsensusCohortStatus(
            cohort: c,
            report: reports[c],
            closed: closed,
            busy: widget.busy,
            onRetry: widget.onRetry,
          ),
        if (shown.contains(ConsensusCohort.verifiedHuman))
          Text(
            legacyVerified
                ? tr(
                    '這份報告的已驗證參與者只包含作答和統計時都具有效 Lv.2 的帳號。這不代表這些意見較正確。',
                    'In this report, verified participants include only accounts with Lv.2 valid both when answering and when counting. This does not mean these opinions are more correct.',
                  )
                : tr(
                    '包含 Lv.2 帳號，以及同意納入統計、具有效社群見證的 Lv.0 和 Lv.1 帳號。',
                    'Includes Lv.2 accounts, and Lv.0 and Lv.1 accounts with valid community vouching that agreed to be included.',
                  ),
            style: theme.textTheme.bodySmall,
          ),
        for (final time in times)
          Text(
            tr(
              '統計時間 ${deliberationTime(time)}',
              'Statistics as of ${deliberationTime(time).replaceAll("（台北時間）", " (Taipei time)")}',
            ),
            style: theme.textTheme.bodySmall,
          ),
        if (ready.any((r) => r.reasonCodes.contains('pending_changes')))
          Text(tr('未含最後一批變動', 'Latest changes not included')),
        Text(
          tr('每 15 分鐘更新', 'Updated every 15 minutes'),
          style: theme.textTheme.bodySmall,
        ),
        if (!allReady) ...[
          if (widget.onReadViewpoints != null &&
              consensusHasViewpoints(widget.topic))
            ConsensusReadViewpointsButton(
              onOpen: widget.onReadViewpoints!,
              primary: !anyReady,
            )
          else if (statements.isEmpty) ...[
            Text(tr('目前沒有可閱讀的觀點', 'There are no viewpoints to read')),
            if (widget.onBack != null)
              TextButton(
                onPressed: widget.onBack,
                child: Text(tr('返回話題列表', 'Back to deliberations')),
              ),
          ],
        ],
        if (widget.mode != ConsensusComparisonMode.compare && !anyReady)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () =>
                  widget.onModeChanged(ConsensusComparisonMode.compare),
              child: Text(
                widget.mode == ConsensusComparisonMode.verifiedHuman
                    ? tr('看全體意見', 'View all opinions')
                    : tr('看已驗證參與者', 'View verified participants'),
              ),
            ),
          ),
        if (closed && !anyReady && widget.onDiscussion != null)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: widget.onDiscussion,
              child: Text(tr('查看討論', 'View discussion')),
            ),
          ),
        if (differences > 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              tr(
                '≠ $differences 項觀點：兩組樣本結果不同',
                '≠ $differences viewpoints: the two samples differ',
              ),
            ),
          ),
        Text(
          tr(
            '結果來自主動參與這場討論的帳號。驗證可減少重複參與，無法排除集體動員。結果不代表全體民意。',
            'Results come from accounts that chose to join this discussion. Verification can reduce duplicate participation but cannot rule out coordinated mobilization. Results do not represent public opinion.',
          ),
        ),
        if (anyReady) ...[
          heading(tr('觀點分析', 'Viewpoint analysis')),
          SwitchListTile(
            value: widget.chronological,
            onChanged: widget.onChronologicalChanged,
            title: Text(tr('按時間查看全部觀點', 'View all viewpoints by time')),
          ),
          if (widget.chronological)
            for (final s in chronological) resultCard(s)
          else
            for (var index = 0; index < sections.length; index++)
              card([
                heading(sections[index].$1),
                if (sections[index].$2.isEmpty)
                  Text(tr('目前沒有符合條件的項目', 'No viewpoints currently match')),
                for (
                  var j = 0;
                  j <
                      (expanded.contains(index) ||
                              sections[index].$2.length <= 3
                          ? sections[index].$2.length
                          : 3);
                  j++
                ) ...[
                  if ((index == 0 || index == 1) &&
                      grouping(sections[index].$2[j])?.$2 ==
                          (index == 0
                              ? ConsensusClassification.crossGroupDisagree
                              : ConsensusClassification.overallSplit) &&
                      (j == 0 ||
                          grouping(sections[index].$2[j - 1])?.$2 !=
                              grouping(sections[index].$2[j])?.$2))
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        consensusClassificationName(
                          context,
                          grouping(sections[index].$2[j])!.$2,
                        ),
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  resultCard(sections[index].$2[j]),
                ],
                if (sections[index].$2.length > 3)
                  TextButton(
                    onPressed: () => setState(() {
                      if (!expanded.add(index)) expanded.remove(index);
                    }),
                    child: Text(
                      expanded.contains(index)
                          ? tr('收合', 'Show less')
                          : tr(
                              '查看全部 ${sections[index].$2.length} 項',
                              'View all (${sections[index].$2.length})',
                            ),
                    ),
                  ),
              ]),
        ],
      ],
    );
  }
}

/// Directory and home summary using only data already returned by the server.
class ConsensusDualListSummary extends StatelessWidget {
  const ConsensusDualListSummary({
    super.key,
    required this.reports,
    this.onReadViewpoints,
    this.onResults,
  });

  final DualCohortReports reports;
  final Future<void> Function()? onReadViewpoints;
  final VoidCallback? onResults;

  @override
  Widget build(BuildContext context) {
    final ready = reports.ready.isNotEmpty;
    final allReady = reports.ready.length == 2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!ready &&
            (reports.verifiedHuman is ConsensusBelowThreshold ||
                reports.allAccounts is ConsensusBelowThreshold))
          Text(context.uiCopy(zh: '尚未公開比例', en: 'Results not yet public')),
        for (final c in ConsensusCohort.values)
          if (reports[c] is! ConsensusReadyCohort)
            ConsensusCohortStatus(cohort: c, report: reports[c], compact: true),
        Wrap(
          spacing: 8,
          children: [
            if (ready && onResults != null)
              TextButton(
                onPressed: onResults,
                child: Text(context.uiCopy(zh: '查看結果', en: 'View results')),
              ),
            if (!allReady && onReadViewpoints != null)
              ConsensusReadViewpointsButton(onOpen: onReadViewpoints!),
          ],
        ),
      ],
    );
  }
}

/// Self-contained version for screens that do not own the comparison state.
class ConsensusDualResultsPanel extends StatefulWidget {
  const ConsensusDualResultsPanel({
    super.key,
    required this.topic,
    required this.reports,
    required this.onRetry,
  });

  final Map<String, dynamic> topic;
  final DualCohortReports reports;
  final VoidCallback onRetry;

  @override
  State<ConsensusDualResultsPanel> createState() =>
      _ConsensusDualResultsPanelState();
}

class _ConsensusDualResultsPanelState extends State<ConsensusDualResultsPanel> {
  ConsensusComparisonMode mode = ConsensusComparisonMode.compare;
  bool chronological = false;

  @override
  Widget build(BuildContext context) => ConsensusDualResults(
    topic: widget.topic,
    reports: widget.reports,
    mode: mode,
    onModeChanged: (v) => setState(() => mode = v),
    chronological: chronological,
    onChronologicalChanged: (v) => setState(() => chronological = v),
    onRetry: widget.onRetry,
    onReadViewpoints: () async {
      await openConsensusViewpoints(context, widget.topic);
    },
    onBack: Navigator.of(context).canPop()
        ? () => Navigator.of(context).pop()
        : null,
  );
}
