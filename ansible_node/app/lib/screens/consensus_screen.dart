import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../l10n/app_l10n.dart';
import '../services/consensus_crypto.dart';
import '../services/consensus_dual_reports.dart';
import 'consensus_dual_reports_view.dart';
import 'v3_editorial_widgets.dart';
import 'deliberation_highlights.dart';

import '../services/consensus_source_references.dart';
import '../services/v3_thin_client_service.dart';
import '../services/v3_relay_client.dart';

import '../l10n/trust_copy.dart';

typedef Json = Map<String, dynamic>;
const _choices = ['同意', '不同意', '跳過'];
const _types = {
  'cross_group_agree': '共同認同',
  'cross_group_disagree': '共同反對',
  'polarized': '兩邊看法不同',
  'overall_split': '整體接近各半',
  'other': '其他觀點',
};
const _states = {
  'ready': '已發布分析',
  'insufficient': '回應不足或未達公開門檻',
  'under_review': '短時間參與增加，結果複核中',
  'recomputing': '重新統計中',
  'unavailable': '統計暫不可用',
};
const _stage = {
  'collecting': '開放回應',
  'frozen': '已凍結',
  'published': '已結案',
  'archived': '已歸檔',
};
const _errors = {
  'board_restricted': '權限不足或已禁言',
  'relation_limit': '此話題的關聯數已達上限',
  'not_found': '議題或來源討論已不存在或不可公開瀏覽',
  'tier_required': '回答需 Lv.1 帳號驗證。你仍可繼續閱讀。',
  'duplicate_statement': '已有相同陳述',
  'deliberation_closed': '已停止收件',
  'pilot_paused': '試辦暫停此操作，仍可撤回',
  'rate_limited': '操作太頻繁，請稍後重試',
  'stale_vote_intent': '其他裝置已更新，請重新整理',
  'stale_version': '話題已更新，請重新整理',
  'independent_review_required': '需由另一位板主處理',
  'invalid_statement': '請檢查看板來源、文字及期限',
  'analysis_key_unavailable': '加密服務暫不可用',
  'reauth_required': '請重新驗證同一帳號',
};
String _uid() => const Uuid().v4();
String _base(String board) => board == publicScope
    ? '/api/v3/public-deliberations'
    : '/api/v3/boards/${Uri.encodeComponent(board)}/deliberations';

typedef ConsensusNavigation = ({
  int selected,
  ValueChanged<int> select,
  VoidCallback compose,
});

class ConsensusEntry extends StatelessWidget {
  final bool showLabel;
  const ConsensusEntry({
    this.showLabel = false,
    super.key,
    required this.service,
    this.board,
    this.source,
    this.navigation,
  });
  final ConsensusNavigation? navigation;
  final V3ThinClientService service;
  final String? board, source;
  @override
  Widget build(BuildContext context) {
    void open() => Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ConsensusScreen(
          service: service,
          board: board,
          source: source,
          navigation: navigation,
        ),
      ),
    );
    const icon = Icon(Icons.forum_outlined);
    final label = source != null
        ? '關聯或發起話題'
        : board == null || board == publicScope
        ? '大家怎麼看'
        : '看板話題';
    if (showLabel) {
      return TextButton.icon(onPressed: open, icon: icon, label: Text(label));
    }
    return IconButton(tooltip: label, icon: icon, onPressed: open);
  }
}

class ConsensusScreen extends StatefulWidget {
  const ConsensusScreen({
    super.key,
    required this.service,
    this.board,
    this.topic,
    this.source,
    this.navigation,
    this.initialResults = false,
  });
  final bool initialResults;
  final ConsensusNavigation? navigation;
  final V3ThinClientService service;
  final String? board, topic, source;
  @override
  State<ConsensusScreen> createState() => _ConsensusState();
}

class _ConsensusState extends State<ConsensusScreen> {
  V3ThinClientService get service => widget.service;
  String get path => '${_base(widget.board!)}/${widget.topic}';
  final form = <String, TextEditingController>{};
  TextEditingController field(String id) =>
      form.putIfAbsent(id, () => TextEditingController());
  final answers = <String, int>{};
  Json? topic, viewer, preview, pending;
  List boards = [], queue = [];
  int pane = 0;
  bool continuous = false;
  final completed = <String>{};
  Future<Json?>? ahead;
  String? ballotOwner;
  String? completion;
  String? creating, error, target, original, duplicate;
  String sort = '最新優先';
  bool all = false,
      busy = false,
      consent = false,
      witnessConsent = false,
      allowExport = true;
  int seen = 0;
  int referenceCount = 1;
  bool chronological = false;
  String? answerOwner;
  final expanded = <String>{};
  Timer? timer;
  final scroll = ScrollController();
  ConsensusComparisonMode comparisonMode = ConsensusComparisonMode.compare;
  @override
  void initState() {
    super.initState();
    field('來源討論串 ID').text = widget.source ?? '';
    if (widget.initialResults) pane = 1;
    run(loadEntry);
    timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!busy && topic != null && queue.isEmpty) {
        run(load);
      }
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    scroll.dispose();
    for (final c in form.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<Json> send(
    String suffix,
    Json body, {
    String method = 'POST',
    String? endpoint,
  }) async {
    if (!service.isAuthenticated) {
      await service.loginWithPasskey();
    }
    final token = service.session!.sessionToken;
    final result = await service.relayClient.consensus(
      endpoint ?? '$path$suffix',
      token: token,
      method: method,
      body: body,
    );
    if (token != service.session?.sessionToken) {
      throw StateError('session_changed');
    }
    return result;
  }

  Future<void> run(Future<void> Function() fn) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await fn();
    } on V3RelayException catch (e) {
      if (!mounted) return;
      error = e.error == 'tier_required'
          ? (topic != null
                    ? answerRequirement(topic!)
                    : trustCopy(context, 'u1.DA1.label')) +
                context.uiCopy(zh: '。你仍可繼續閱讀。', en: '. You can keep reading.')
          : _errors[e.error] ?? '操作失敗，請確認登入與權限後重試。';
      if (e.error == 'duplicate_statement' && e.detail != null) {
        if (items.any((s) => s['id'] == e.detail)) {
          duplicate = e.detail;
        }
      }
    } catch (_) {
      error = '未完成，請確認連線或登入後重試。';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> loadEntry() async {
    await load();
    if (pane == 0) {
      if (viewer?['queue_unavailable'] != true &&
          viewer != null &&
          needsRefresh(viewer!)) {
        await load();
      }
      prepareCards();
    }
  }

  // Scope consent to this topic screen and account. Never save it as a device preference.
  void bindTopicConsent() {
    final owner = service.isAuthenticated ? service.account?.did : null;
    if (owner != ballotOwner) {
      comparisonMode = ConsensusComparisonMode.compare;
      consent = witnessConsent = false;
      pending = null;
      completion = null;
      ballotOwner = owner;
    }
    if (topic?['witness_available'] != true) witnessConsent = false;
  }

  void prepareCards() {
    if (topic?['status'] != 'collecting') return;
    continuous = true;
    ahead = null;
    completed.clear();
    completion = null;
    bindTopicConsent();
    if (!service.isAuthenticated) {
      final preview =
          items.where((s) => s['kind'] == 'ordinary').firstOrNull ??
          items.where((s) => s['kind'] == 'anchor').firstOrNull;
      queue = [if (preview != null) preview['id']];
    } else if (viewer != null && viewer!['queue_unavailable'] != true) {
      queue = cards(viewer!, first: true);
      if (queue.isEmpty) {
        completion = '目前沒有未答的觀點。';
        pane = 1;
      }
    }
  }

  void selectPane(int index) {
    if (pane == index) return;
    ahead = null;
    pane = index;
    if (index == 0 && queue.isEmpty && completion == null) prepareCards();
    top();
  }

  Future<void> load() async {
    if (widget.topic == null) {
      final data = await service.relayClient.consensus('/api/v3/deliberations');
      boards = (data['boards'] as List)
          .where(
            (b) => widget.source != null
                ? b['id'] != publicScope
                : widget.board == null || b['id'] == widget.board,
          )
          .toList();
      return;
    }
    try {
      // A B7 response already contains both cohorts, so request the topic once.
      final wasDual = topic != null && topic!.containsKey('reports');
      final request = wasDual
          ? path
          : '$path?cohort=${all ? "all_accounts" : "verified_human"}';
      var data = await service.relayClient.consensus(request);
      if (DualCohortReports.fromTopic(data)?.snapshotsMismatch == true) {
        data = await service.relayClient.consensus(path);
      }
      if (completion != null &&
          (data['statements'] as List).any(
            (s) => !items.any((old) => old['id'] == s['id']),
          )) {
        completion = null;
      }
      topic = data;
      if (data.containsKey('reports')) all = false;
      final ordinary = items.where((s) => s['kind'] == 'ordinary');
      if (ordinary.isNotEmpty) {
        if (!ordinary.any((s) => s['id'] == target)) {
          target = ordinary.first['id'];
        }
        if (!ordinary.any((s) => s['id'] == original)) {
          original = ordinary.first['id'];
        }
      } else {
        target = null;
        original = null;
      }
      if (seen == 0) {
        final prefs = await SharedPreferences.getInstance();
        final k = 'consensus_seen_${widget.topic}';
        seen = prefs.getInt(k) ?? -1;
        await prefs.setInt(k, DateTime.now().millisecondsSinceEpoch ~/ 1000);
      }
    } catch (_) {
      topic = null;
      rethrow;
    }
    if (service.account?.did != answerOwner) {
      answers.clear();
    }
    bindTopicConsent();
    if (pane != 0 || topic?['status'] != 'collecting') queue = [];
    viewer = null;
    if (service.isAuthenticated) {
      viewer = await send('/viewer', {});
    }
  }

  List get items => topic?['statements'] ?? [];
  void top() {
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  Widget action(String text, Future<void> Function() fn) =>
      TextButton(onPressed: busy ? null : () => run(fn), child: Text(text));
  Widget primary(String text, Future<void> Function() fn) => FilledButton(
    style: FilledButton.styleFrom(minimumSize: const Size(0, 50)),
    onPressed: busy ? null : () => run(fn),
    child: Text(text),
  );
  Widget title(String text, {Color? color}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: Theme.of(context).textTheme.titleLarge?.copyWith(color: color),
      ),
    ),
  );
  Widget group(List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
  Widget input(String name, {int length = 500}) => TextField(
    controller: field(name),
    maxLength: length,
    keyboardType: name == '收件天數（1–90）'
        ? TextInputType.number
        : name == '公開 HTTPS 來源'
        ? TextInputType.url
        : TextInputType.multiline,
    maxLines: name == '收件天數（1–90）' ? 1 : null,
    decoration: InputDecoration(labelText: name),
    onChanged: (_) => setState(() => preview = null),
  );
  Future<bool> confirm(String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          scrollable: true,
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('確認'),
            ),
          ],
        ),
      ) ??
      false;
  void openTopic(String b, String id, {bool results = false}) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => ConsensusScreen(
        service: service,
        board: b,
        topic: id,
        source: b == widget.board ? widget.source : null,
        navigation: widget.navigation,
        initialResults: results,
      ),
    ),
  );
  Future<void> openThread(Map t, String threadId) async {
    final base = Uri.tryParse(t['canonical_url']?.toString() ?? '');
    final board = t['board'] ?? widget.board;
    if (base == null || board == null) return;
    await launchUrl(
      base.resolve(
        '/#/boards/${Uri.encodeComponent(board.toString())}/threads/${Uri.encodeComponent(threadId)}',
      ),
    );
  }

  Future<void> readViewpoints(
    Map t, {
    String? board,
    bool fromDirectory = false,
  }) async {
    final offset = scroll.hasClients ? scroll.offset : null;
    final b = <String, dynamic>{
      ...Map<String, dynamic>.from(t),
      if (board != null && t['board'] == null) 'board': board,
    };
    final respond = await openConsensusViewpoints(
      context,
      b,
      requirement: t['min_post_tier'] == null ? null : answerRequirement(t),
      onThread: openThread,
    );
    if (!mounted) return;
    if (respond) {
      if (fromDirectory || widget.topic == null) {
        openTopic((board ?? t['board']).toString(), t['id'].toString());
      } else {
        setState(() => selectPane(0));
      }
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && offset != null && scroll.hasClients) {
        scroll.jumpTo(offset.clamp(0.0, scroll.position.maxScrollExtent));
      }
    });
  }

  String _cohortStatus(dynamic r, dynamic shown) {
    final insufficient = !all && r["status"] == "insufficient";
    final status = insufficient
        ? context.uiCopy(
            zh: '已驗證參與者樣本不足',
            en: 'Not enough verified participants',
          )
        : '${_states[r["status"]]}';
    final count = shown["participant_count"];
    if (count == null) return status;
    // Only use a threshold supplied by the server; never invent one.
    final threshold = shown["threshold"];
    if (r["status"] == "insufficient" && threshold is num && count is num) {
      return status + ' · ' + cohortName(all) + ' ${count}/${threshold}';
    }
    return status +
        ' · ' +
        context.uiCopy(zh: '${count} 個帳號', en: '${count} accounts');
  }

  String answerRequirement(dynamic b) {
    final isPublic =
        b['scope'] == 'public' ||
        b['id'] == publicScope ||
        b['board'] == publicScope ||
        (topic != null && identical(b, topic) && widget.board == publicScope);
    final level = isPublic ? 1 : knownTrustTier(b['min_post_tier'])?.level;
    if (level == null) {
      return context.uiCopy(
        zh: '暫時無法確認發言條件',
        en: "Can't confirm participation requirements right now",
      );
    }
    return trustCopy(context, 'u1.DA' + level.toString() + '.label');
  }

  String cohortName(bool everyone) => everyone
      ? context.uiCopy(zh: '全體意見', en: 'All opinions')
      : context.uiCopy(zh: '已驗證參與者', en: 'Verified participants');

  String ruleText(dynamic b) {
    final r = b['rules'];
    final role =
        {
          'posters': '可發文者',
          'moderators': b['id'] == publicScope || b['board'] == publicScope
              ? '指定主持人'
              : '板主',
          'owners': '看板擁有者',
        }[r?['creation']] ??
        '可發文者';
    return answerRequirement(b) +
        ' · ' +
        role +
        ' 可發起 · 最低 ' +
        (r?["min_participants"] ?? 30).toString() +
        ' 人，兩方各 ' +
        (r?["min_group"] ?? 10).toString() +
        ' 人。' +
        (r?["attributes"] ?? []).join("、");
  }

  bool related(dynamic t) =>
      widget.source != null &&
      (t['related_threads'] as List? ?? []).any(
        (r) => r['board_id'] == widget.board && r['thread_id'] == widget.source,
      );

  Widget directoryTopic(dynamic b, dynamic t) {
    final dual = t is Map ? DualCohortReports.fromTopic(t) : null;
    return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ListTile(
        title: Text(t['title']),
        subtitle: Text(
          dual != null
              ? '${b["title"]} · ${_stage[t["status"]]}${related(t) ? " · 已關聯" : ""}'
              : '${b["title"]} · ${_stage[t["status"]]} · ${_states[t["report"]["status"]]}${related(t) ? " · 已關聯" : ""}',
        ),
        onTap: () => openTopic(b['id'], t['id']),
      ),
      if (dual != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ConsensusDualListSummary(
            reports: dual,
            onResults: () =>
                openTopic(b['id'], t['id'], results: true),
            onReadViewpoints: consensusHasViewpoints(t)
                ? () => readViewpoints(
                    t as Map,
                    board: b['id'] as String,
                    fromDirectory: true,
                  )
                : null,
          ),
        ),
      if (widget.source != null && widget.board != null)
        TextButton(
          onPressed: busy
              ? null
              : () => run(() async {
                  await send(
                    '',
                    {'board_id': widget.board, 'thread_id': widget.source},
                    method: related(t) ? 'DELETE' : 'POST',
                    endpoint:
                        '${_base(b["id"])}/${Uri.encodeComponent(t["id"])}/related-threads',
                  );
                  await load();
                }),
                child: Text(related(t) ? '取消關聯' : '關聯此話題'),
        ),
    ],
  );
  }

  List<Widget> threadDirectory() => [
    if (boards.isEmpty && !busy) const Text('目前沒有開放的試辦看板。'),
    if (widget.source != null)
      group([
        title('已關聯的話題'),
        const Text('討論作者或板務可關聯既有話題，也可以在原看板發起新話題；關聯不會改變參與權限。'),
        if (!boards.any((b) => (b['topics'] as List).any(related)))
          const Text('尚無關聯'),
        for (final b in boards)
          for (final t in b['topics'])
            if (related(t)) directoryTopic(b, t),
      ]),
    for (final b in boards)
      group([
        title(
          '${b["scope"] == "public" ? "大家怎麼看" : b["title"]} · ${answerRequirement(b)}',
        ),
        if (widget.source == null || widget.board == b['id'])
          action(widget.source == null ? '發起話題' : '由此討論發起話題', () async {
            creating = b['id'];
            top();
          }),
        for (final t in b['topics'])
          if (!related(t)) directoryTopic(b, t),
      ]),
  ];

  Widget participationGuide() => Card(
    color: Theme.of(context).colorScheme.primaryContainer,
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.forum_outlined, size: 32),
          title('怎麼參與？'),
          const Text('選個你在意的話題，看看別人的想法。逐句選擇同意、不同意或跳過，再看看彼此有哪些共識。'),
        ],
      ),
    ),
  );

  List<Widget> directory({required bool split}) => widget.source != null
      ? threadDirectory()
      : [
          if (!split) participationGuide(),
          if (boards.isEmpty && !busy) const Text('目前沒有開放的話題。'),
          for (final b in boards) ...[
            if (b['id'] != publicScope) ...[
              title('${b["title"]} · ${answerRequirement(b)}'),
              action('發起話題', () async {
                creating = b['id'];
                top();
              }),
            ],
            for (final open in [true, false]) ...[
              if (open ||
                  (b['topics'] as List).any((t) => t['status'] != 'collecting'))
                title(open ? '進行中的話題' : '已截止'),
              if (open &&
                  !(b['topics'] as List).any(
                    (t) => t['status'] == 'collecting',
                  ))
                const Text('目前沒有進行中的話題。'),
              for (final t in b['topics'])
                if ((t['status'] == 'collecting') == open)
                  Card.outlined(
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => openTopic(b['id'], t['id']),
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              '${_stage[t["status"]]} · 截止 ${deliberationTime(t["closes_at"])}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            title(t['title']),
                            Text(
                              t['prompt'] ?? '',
                              style: Theme.of(context).textTheme.bodyLarge,
                            ),
                            const SizedBox(height: 14),
                            if (t is Map)
                              if (DualCohortReports.fromTopic(t)
                                  case final DualCohortReports dual)
                                ConsensusDualListSummary(
                                  reports: dual,
                                  onResults: () => openTopic(
                                    b['id'],
                                    t['id'],
                                    results: true,
                                  ),
                                  onReadViewpoints: consensusHasViewpoints(t)
                                      ? () => readViewpoints(
                                          t,
                                          board: b['id'] as String,
                                          fromDirectory: true,
                                        )
                                      : null,
                                ),
                            Text(
                              open ? '看看話題 →' : '查看結果 →',
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary,
                                  ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
            ],
            ExpansionTile(
              title: const Text('誰能參與？結果怎麼算？'),
              children: [Text(ruleText(b))],
            ),
          ],
        ];
  String sourceField(int index, String name) =>
      index == 1 ? name : '$name $index';

  Widget referenceLinks({bool collapsed = false}) {
    final refs = consensusSourceReferences(topic ?? {});
    if (refs.isEmpty && !collapsed) return const SizedBox.shrink();
    final children = [
      for (final ref in refs)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextButton(
                onPressed: () async {
                  await launchUrl(
                    Uri.parse(ref['url']!),
                    mode: LaunchMode.externalApplication,
                  );
                },
                child: Text(ref['title']!),
              ),
              if (ref['title'] != ref['host'] ||
                  ref['publisher'] != ref['host'])
                Text(
                  ref['publisher'] == ref['host']
                      ? ref['host']!
                      : "${ref['publisher']} · ${ref['host']}",
                ),
              Text(
                ref['viewpoint'] == null
                    ? '尚未提供報導焦點'
                    : '報導焦點：${ref['viewpoint']}',
              ),
            ],
          ),
        ),
    ];
    return collapsed
        ? ExpansionTile(
            initiallyExpanded: true,
            title: const Text('話題背景與參考報導'),
            children: [Text(topic!['prompt']), ...children],
          )
        : ExpansionTile(
            key: PageStorageKey('references-${widget.topic}'),
            initiallyExpanded: true,
            title: Text('參考報導（${refs.length} 篇）'),
            children: children,
          );
  }

  List<Widget> editor() => [
    title('發起話題'),
    Text(ruleText(boards.firstWhere((b) => b['id'] == creating))),
    const Text('公開假名陳述，主機可辨識作者。以立場題同意與不同意分甲乙，兩方回應達門檻才可形成共識。發布後不可改題。'),
    if (widget.source != null) const Text('將關聯目前的公開討論串，並沿用原看板權限。'),
    input('標題', length: 160),
    input('問題', length: 2000),
    input('背景與正反理由', length: 8000),
    for (int i = 1; i <= referenceCount; i++) ...[
      input(sourceField(i, '公開 HTTPS 來源'), length: 2048),
      input(sourceField(i, '報導標題'), length: 300),
      input(sourceField(i, '媒體名稱'), length: 120),
      input(sourceField(i, '報導焦點'), length: 1000),
    ],
    if (referenceCount < 10)
      action('新增報導來源', () async {
        referenceCount++;
        preview = null;
      }),
    input('立場題'),
    for (int i = 1; i <= 3; i++) input('種子陳述 $i'),
    input('收件天數（1–90）', length: 2),
    SwitchListTile(
      title: const Text('允許匯出安全彙總'),
      value: allowExport,
      onChanged: (v) => setState(() {
        allowExport = v;
        preview = null;
      }),
    ),
    action('預覽', () async {
      final days = int.tryParse(field('收件天數（1–90）').text) ?? 0;
      if (days < 1 || days > 90) {
        error = '請輸入 1 至 90 天';
        return;
      }
      final refs = <Map<String, String>>[];
      final urls = <String>{};
      for (int i = 1; i <= referenceCount; i++) {
        final url = field(sourceField(i, '公開 HTTPS 來源')).text.trim();
        final values = {
          'title': field(sourceField(i, '報導標題')).text.trim(),
          'publisher': field(sourceField(i, '媒體名稱')).text.trim(),
          'viewpoint': field(sourceField(i, '報導焦點')).text.trim(),
        }..removeWhere((_, v) => v.isEmpty);
        if (url.isEmpty) {
          if (values.isNotEmpty) {
            error = '每篇報導焦點必須附來源連結。';
            return;
          }
          continue;
        }
        final parsed = Uri.tryParse(url);
        if (parsed == null ||
            parsed.scheme != 'https' ||
            parsed.host.isEmpty ||
            parsed.userInfo.isNotEmpty ||
            !urls.add(url)) {
          error = '請使用不重複的公開 HTTPS 來源。';
          return;
        }
        refs.add({'url': url, ...values});
      }
      preview = {
        'intent_id': _uid(),
        'mode': 'consensus_v1',
        'title': field('標題').text,
        'prompt': field('問題').text,
        'context': field('背景與正反理由').text,
        'source_urls': urls.toList(),
        if (widget.source != null) 'source_thread_id': widget.source,
        if (refs.any((r) => r.length > 1)) 'source_references': refs,
        'anchor_text': field('立場題').text,
        'seed_statements': [for (int i = 1; i <= 3; i++) field('種子陳述 $i').text],
        'closes_at': DateTime.now()
            .toUtc()
            .add(Duration(days: days))
            .toIso8601String(),
        'export_mode': allowExport ? 'aggregates_only' : 'no_external_analysis',
      };
    }),
    if (preview != null)
      group([
        title(preview!['title']),
        if (widget.source != null) Text('關聯討論 · ${widget.source}'),
        for (final field in {
          'prompt': '問題',
          'context': '背景與正反理由',
          'anchor_text': '立場題',
        }.entries)
          Text('${field.value} · ${preview![field.key]}'),
        for (final (i, line) in (preview!['seed_statements'] as List).indexed)
          Text('種子陳述 ${i + 1} · $line'),
        for (final ref in consensusSourceReferences(preview!)) ...[
          Text('來源 · ${ref['title']} · ${ref['publisher']} · ${ref['url']}'),
          if (ref['viewpoint'] != null) Text('報導焦點 · ${ref['viewpoint']}'),
        ],
        Text("截止時間 · ${deliberationTime(preview!['closes_at'])}"),
        Text(allowExport ? '匯出 · 僅安全彙總' : '匯出 · 禁止外部匯出'),
        action('確認公開', () async {
          final b = creating!;
          final t = await send('', preview!, endpoint: _base(b));
          if (!mounted) return;
          creating = null;
          preview = null;
          openTopic(b, t['id']);
          await load();
        }),
      ]),
    action('返回', () async {
      creating = null;
      preview = null;
    }),
  ];
  List<String> cards(Json state, {bool first = false}) {
    final used = {...state['answered'] as List, ...completed};
    final ordinary = {
      for (final s in items)
        if (s['kind'] == 'ordinary') s['id'],
    };
    final ids = (state['queue'] as List)
        .cast<String>()
        .where((id) => ordinary.contains(id) && !used.contains(id))
        .toSet()
        .toList();
    final anchor = items.where((s) => s['kind'] == 'anchor').firstOrNull;
    if (first && anchor != null && !used.contains(anchor['id'])) {
      final slots = min(3, ids.length + 1);
      final slot = state['anchor_slot'] as int? ?? Random().nextInt(slots);
      ids.insert(slot.clamp(0, slots - 1), anchor['id']);
    }
    return ids;
  }

  bool needsRefresh(Json state) =>
      (state['queue'] as List).any((id) => !items.any((s) => s['id'] == id));

  Future<void> start(String id) async {
    queue = [];
    continuous = false;
    completed.clear();
    completion = null;
    ahead = null;
    viewer = await send('/viewer', {});
    if (needsRefresh(viewer!)) await load();
    if (viewer == null || viewer!['queue_unavailable'] == true) {
      error = '加密服務暫不可用';
      return;
    }
    bindTopicConsent();
    if (topic?['status'] != 'collecting' || !items.any((s) => s['id'] == id)) {
      error = '這個觀點已停止收件。';
      return;
    }
    queue = [id];
    top();
  }

  Future<Json?> readAhead() async {
    try {
      return await send('/viewer', {});
    } catch (_) {
      return null;
    }
  }

  void prefetch() {
    if (continuous &&
        queue.length == 1 &&
        service.isAuthenticated &&
        items.any(
          (s) =>
              s['kind'] == 'ordinary' &&
              s['id'] != queue.first &&
              !completed.contains(s['id']) &&
              !viewer!['answered'].contains(s['id']),
        )) {
      ahead ??= readAhead();
    }
  }

  Future<void> advance() async {
    completed.add(queue.removeAt(0));
    if (!continuous) top();
    if (queue.isNotEmpty) {
      if (consent) prefetch();
      return;
    }
    if (!continuous) {
      await load();
      return;
    }
    final page = await ahead;
    ahead = null;
    if (!mounted || ballotOwner != service.account?.did) return;
    if (page != null &&
        page['queue_unavailable'] != true &&
        !needsRefresh(page)) {
      queue = cards(page);
      if (queue.isNotEmpty) {
        page['answered'] = {
          ...page['answered'] as List,
          ...viewer!['answered'] as List,
        }.toList();
        viewer = page;
        prefetch();
        return;
      }
    }
    // Refresh after the receipt before declaring the feed exhausted.
    try {
      await load();
    } catch (_) {
      error = '無法載入下一個觀點。已送出的回答會保留，請稍後繼續。';
      return;
    }
    if (viewer == null || viewer!['queue_unavailable'] == true) {
      error = '無法載入下一個觀點。已送出的回答會保留，請稍後繼續。';
      return;
    }
    if (ballotOwner != service.account?.did ||
        topic?['status'] != 'collecting') {
      return;
    }
    queue = cards(viewer!);
    if (queue.isEmpty) {
      completion = '目前的觀點都看完了。';
      selectPane(1);
    } else {
      prefetch();
    }
  }

  Future<void> vote(int choice) async {
    if (viewer == null ||
        !service.isAuthenticated ||
        service.account?.did != ballotOwner) {
      if (!service.isAuthenticated) await service.loginWithPasskey();
      queue.clear();
      pending = null;
      consent = witnessConsent = false;
      await loadEntry();
      return;
    }
    if (!consent) return;
    final includeWitness =
        witnessConsent && topic?['witness_available'] == true;
    final sid = queue.first;
    final v = viewer!['versions'][sid] ?? 0;
    if (pending?['sid'] != sid ||
        pending?['choice'] != choice ||
        pending?['v'] != v ||
        (pending?['body']['witness_consent'] == true) != includeWitness) {
      final k = await send('/response-key', {});
      final box = await ConsensusCrypto.seal(
        k['peer'],
        [widget.topic, sid, k['participant_key'], v + 1, k['key_id']].join('/'),
        choice,
      );
      pending = {
        'choice': choice,
        'sid': sid,
        'v': v,
        'body': {
          'mode': 'consensus_v1',
          'consent': true,
          if (includeWitness) 'witness_consent': true,
          'box': box,
          'key_id': k['key_id'],
          'supersedes': v,
          'intent_id': _uid(),
        },
      };
    }
    await send('/statements/$sid/vote', pending!['body'], method: 'PUT');
    answers.remove(sid);
    pending = null;
    viewer!['answered'] = {...viewer!['answered'] as List, sid}.toList();
    await advance();
  }

  bool get dark => Theme.of(context).brightness == Brightness.dark;
  Color get agree => Color(dark ? 0xff64debf : 0xff087662);
  Color get disagree => Color(dark ? 0xffffab94 : 0xffb6442c);
  Color get pass => Color(dark ? 0xffd6dfed : 0xff48576b);
  Color get agreement => Color(dark ? 0xffaabaff : 0xff394fae);
  Color get division => Color(dark ? 0xffe2b4ff : 0xff783c99);

  Widget voteChoice(int index) => FilledButton.icon(
    style: FilledButton.styleFrom(
      backgroundColor: [
        agree,
        disagree,
        Color(dark ? 0xff343e4e : 0xffe9edf3),
      ][index],
      foregroundColor: index == 2
          ? pass
          : (dark ? const Color(0xff15201f) : Colors.white),
      minimumSize: const Size(0, 56),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    onPressed: busy || (viewer != null && !consent)
        ? null
        : () => run(() => vote(index)),
    icon: Icon(
      const [
        Icons.check_rounded,
        Icons.close_rounded,
        Icons.arrow_forward_rounded,
      ][index],
    ),
    label: Text(
      _choices[index],
      style: const TextStyle(fontWeight: FontWeight.w600),
    ),
  );

  Widget opinionBar(int yes, int no, int skipped) {
    final total = yes + no;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (total > 0) ...[
          ExcludeSemantics(
            child: LinearProgressIndicator(
              value: yes / total,
              color: agree,
              backgroundColor: disagree,
              minHeight: 10,
              borderRadius: BorderRadius.circular(8),
              trackGap: 0,
              stopIndicatorRadius: 0,
            ),
          ),
          const SizedBox(height: 8),
        ],
        Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            Text('同意 ${ratio(yes, total)}', style: TextStyle(color: agree)),
            Text('不同意 ${ratio(no, total)}', style: TextStyle(color: disagree)),
            Text('跳過 $skipped（不計入比例）', style: TextStyle(color: pass)),
          ],
        ),
      ],
    );
  }

  Widget topicConsent() => ExpansionTile(
    key: PageStorageKey('consent-${widget.topic}-$ballotOwner'),
    initiallyExpanded: true,
    title: const Text('這個話題的作答設定'),
    childrenPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    children: [
      const Text('主機知道參與帳號，選項在裝置上加密，僅供統計彙總。小樣本仍有推論風險。截止後 90 天內可撤回，期滿銷毀個別回應。'),
      CheckboxListTile(
        value: consent,
        controlAffinity: ListTileControlAffinity.leading,
        contentPadding: EdgeInsets.zero,
        title: const Text('我了解並同意上述作答方式'),
        onChanged: busy
            ? null
            : (value) => setState(() => consent = value == true),
      ),
      if (topic?['witness_available'] == true)
        CheckboxListTile(
          value: witnessConsent,
          controlAffinity: ListTileControlAffinity.leading,
          contentPadding: EdgeInsets.zero,
          title: Text(
            context.uiCopy(
              zh: '（選填）若我有有效社群見證，同意將本話題的回答納入「已驗證參與者」的匿名彙總。',
              en: '(Optional) If I have valid community vouching, I agree to include my answers in this deliberation in the anonymous “Verified participants” summary.',
            ),
          ),
          onChanged: busy
              ? null
              : (value) => setState(() => witnessConsent = value == true),
        ),
      const Text('設定適用於這次在本話題送出的回答與改答，不影響先前的回答。'),
    ],
  );

  List<Widget> blind() {
    final item = items.firstWhere((s) => s['id'] == queue.first);
    return [
      if (viewer != null) topicConsent(),
      group([
        Text(
          viewer == null
              ? '你怎麼看這個觀點？'
              : '已回答 ${viewer!['answered'].length} 個觀點',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        SizedBox(
          height: (MediaQuery.sizeOf(context).height * .26).clamp(144.0, 224.0),
          child: ClipRect(
            child: Semantics(
              liveRegion: true,
              child: TweenAnimationBuilder<double>(
                key: ValueKey(item['id']),
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOut,
                tween: Tween(begin: completed.isEmpty ? 1.0 : 0.0, end: 1.0),
                builder: (_, t, child) => FractionalTranslation(
                  translation: Offset(.28 * (1 - t), 0),
                  child: Opacity(opacity: t, child: child),
                ),
                child: SingleChildScrollView(
                  primary: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (item['kind'] == 'anchor')
                        const Text('立場題 · 用於比較不同立場'),
                      title(item['text']),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (viewer == null) const Text('點選選項後登入，再確認要回答的觀點。預覽不會送出回答。'),
        if (viewer != null) const Text('點選後立即送出，跳過也會記錄，稍後可改答。'),
        if (topic != null) ...[
          Text(
            answerRequirement(topic!),
            key: const Key('consensus_answer_requirement'),
          ),
          if ((widget.board == publicScope || topic!['scope'] == 'public') &&
              service.account?.displayTrustTier?.level == 0)
            Text(
              context.uiCopy(
                zh: '你目前是 Lv.0 基本帳號，可以繼續閱讀。完成 Lv.1 帳號驗證後才能回答。',
                en: 'You currently have a Lv.0 basic account and can keep reading. Complete Lv.1 account verification to answer.',
              ),
            ),
        ],
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth <
                MediaQuery.textScalerOf(context).scale(16) * 16) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  voteChoice(0),
                  const SizedBox(height: 12),
                  voteChoice(1),
                ],
              );
            }
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: voteChoice(0)),
                  const SizedBox(width: 12),
                  Expanded(child: voteChoice(1)),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 12),
        voteChoice(2),
        if (viewer != null && continuous && item['kind'] == 'anchor')
          action('略過立場題（不記錄）', advance),
        if (continuous)
          action('先看看目前結果', () async => selectPane(1))
        else ...[
          referenceLinks(collapsed: true),
          action('取消改答', () async {
            queue = [];
            ahead = null;
            await load();
          }),
        ],
      ]),
    ];
  }

  Future<void> readMine(bool export) async {
    if (export && !await confirm('將本人回應解密為 JSON，請選擇安全的儲存位置。')) return;
    viewer = await send('/viewer', {});
    final pair = await ConsensusCrypto.x.newKeyPair();
    final receiver = await ConsensusCrypto.publicKey(pair);
    final nonce = (await send('/reauth', {'receiver': receiver}))['nonce'];
    final did = service.account?.did;
    await service.loginWithPasskey(handle: service.account?.handle);
    if (did != service.account?.did) {
      answers.clear();
      viewer = null;
      throw StateError('session_changed');
    }
    final result = await send('/responses/mine', {
      'receiver': receiver,
      'nonce': nonce,
      'reauth_proof': 'new_session',
    });
    final out = <String, int>{};
    final rows = <Json>[];
    for (final r in result['responses']) {
      final String sid = r['statement_id'];
      final index = await ConsensusCrypto.open(
        pair,
        ['mine', widget.topic, sid, nonce, r['version']].join('/'),
        r['box'],
      );
      out[sid] = index;
      rows.add({
        'statement_id': sid,
        'answer': _choices[index],
        'version': r['version'],
        'withdraw_until': r['withdraw_until'],
      });
    }
    if (!mounted) return;
    answerOwner = did;
    answers
      ..clear()
      ..addAll(out);
    if (export) {
      final folder = await (await getTemporaryDirectory()).createTemp('elix-');
      try {
        final file = File('${folder.path}/responses.json');
        await file.writeAsString(
          jsonEncode({
            'topic': widget.topic,
            'responses': rows,
            'statements': items
                .where((s) => viewer!['own'].contains(s['id']))
                .toList(),
          }),
        );
        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(file.path)],
            sharePositionOrigin: const Rect.fromLTWH(12, 12, 1, 1),
          ),
        );
      } finally {
        await folder.delete(recursive: true);
      }
    }
  }

  Future<void> moderation(
    String actionName,
    String id, [
    String? caseId,
  ]) async {
    final reason = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('看板討論規則 · 選擇處置理由'),
        children: [
          for (final e in {
            'duplicate': '重複觀點',
            'spam': '洗版',
            'harassment': '騷擾',
            'off_topic': '離題',
            'appeal': '提出申訴',
            'review': '複核完成',
            'completed': '收件完成',
            'mistake': '修正誤判',
          }.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, e.key),
              child: Text(e.value),
            ),
        ],
      ),
    );
    if (reason == null) return;
    await send('/moderation', {
      'intent_id': _uid(),
      'action': actionName,
      'target_id': id,
      'expected_version': topic!['version'],
      'reason_code': reason,
      'original_id': original,
      if (caseId != null) 'case_id': caseId,
    });
    await load();
  }

  Future<void> withdraw(String id, bool statement) async {
    if (!await confirm(statement ? '永久撤回陳述？' : '撤回這一題的回答？')) return;
    await send('/statements/$id${statement ? '' : '/vote'}', {
      'intent_id': _uid(),
      if (statement)
        'expected_version': topic!['version']
      else
        'supersedes': viewer!['versions'][id],
    }, method: 'DELETE');
    answers.remove(id);
    await load();
  }

  String ratio(int a, int n) =>
      n == 0 ? '—' : '${(a * 100 / n).round()}%（$a/$n）';
  Widget choose(bool duplicate) => DropdownButton<String>(
    isExpanded: true,
    value: duplicate ? original : target,
    items: [
      for (final s in items)
        if (s['kind'] == 'ordinary')
          DropdownMenuItem<String>(
            value: s['id'],
            child: Text(s['text'], overflow: TextOverflow.ellipsis),
          ),
    ],
    onChanged: (v) => setState(() {
      if (duplicate) {
        original = v;
      } else {
        target = v;
      }
    }),
  );
  double score(dynamic i) {
    final a = i['groups'][0], b = i['groups'][1];
    final double x = a['agree'] / a['decisive'], y = b['agree'] / b['decisive'];
    return switch (i['classification']) {
      'cross_group_agree' => x < y ? x : y,
      'cross_group_disagree' => 1 - (x > y ? x : y),
      'polarized' => (x - y).abs(),
      'overall_split' =>
        -(i['agree'] / (i['agree'] + i['disagree']) - 0.5).abs().toDouble(),
      _ => 0.0,
    };
  }

  Widget sourceLink(String url, {bool compact = false}) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      return Text(url);
    }
    return action(compact ? uri.host : url, () async {
      await launchUrl(uri);
    });
  }

  Widget topicInfo(Json t) {
    final dual = DualCohortReports.fromTopic(t);
    final report = dual == null ? (t['last_safe'] ?? t['report']) : const {};
    return V3Surface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          title('話題資訊'),
          Text('${_stage[t["status"]]}'),
          Text('截止 ${deliberationTime(t["closes_at"])}'),
          if (pane == 1 || (pane == 0 && t['status'] != 'collecting')) ...[
            const Divider(height: 32),
            if (dual != null)
              for (final c in ConsensusCohort.values)
                ConsensusCohortStatus(
                  cohort: c,
                  report: dual[c],
                  compact: true,
                )
            else
            Text('${cohortName(all)} · ${_states[t["report"]["status"]]}'),
            if (dual == null && report['participant_count'] != null)
              Text(
                '${t["last_safe"] == null ? "" : "上次安全結果 · "}${report["participant_count"]} 個帳號',
              ),
          ],
          if ((t['source_urls'] as List).isNotEmpty &&
              (t['source_references'] as List? ?? []).isEmpty) ...[
            title('新聞來源'),
            for (final url in t['source_urls']) sourceLink(url, compact: true),
          ],
        ],
      ),
    );
  }

  List<Widget> detail({required bool split}) {
    final t = topic!;
    final dual = DualCohortReports.fromTopic(t);
    // Legacy counts are read only when the server did not send B7 reports.
    final dynamic r = dual == null ? t['report'] : const <String, dynamic>{};
    final dynamic shown = dual == null
        ? (t['last_safe'] ?? r)
        : <String, dynamic>{
            'algorithm_version': dual.ready.isEmpty
                ? null
                : dual.ready.first.algorithmVersion,
          };
    final open = t['status'] == 'collecting',
        mod = viewer?['moderator'] == true;
    final byId = <dynamic, dynamic>{
      if (dual == null)
        for (final i in shown['items']) i['statement_id']: i,
    };
    final comments = (t['replies'] as List)
        .where((x) => sort != '只看強驗證作者' || x['verified'] == true)
        .toList();
    if (sort == '強驗證作者優先') {
      comments.sort(
        (a, b) => a['verified'] == b['verified']
            ? b['created'].compareTo(a['created'])
            : a['verified']
            ? -1
            : 1,
      );
    }
    final proposal = field('補充觀點').text.trim();
    final ranked =
        items.where((s) => byId[s['id']]?['classification'] != null).toList()
          ..sort((a, b) {
            final x = byId[a['id']], y = byId[b['id']];
            final diff = score(y).compareTo(score(x));
            if (diff != 0) return diff;
            final bySize = (y['agree'] + y['disagree']).compareTo(
              x['agree'] + x['disagree'],
            );
            return bySize != 0 ? bySize : a['id'].compareTo(b['id']);
          });
    Widget resultCard(dynamic s) => Builder(
      builder: (context) {
        final String id = s['id'];
        final i = byId[id];
        return group([
          Text(
            '${s["kind"] == "anchor" ? "立場題" : _types[i?["classification"]] ?? "仍需更多回應"}${seen > 0 && s["created"] > seen ? " · 新增" : ""}',
          ),
          title(s['text']),
          if (i?['classification'] != null) ...[
            opinionBar(i['agree'], i['disagree'], i['pass']),
            if (i['classification'].startsWith('cross_group') ||
                i['classification'] == 'polarized')
              for (final g in i['groups'])
                Text(
                  '${g["side"] == "agree" ? "甲" : "乙"} ${ratio(g["agree"], g["decisive"])}',
                ),
            if (legacyConsensusDiffers(t, shown, i))
              Text(
                context.uiCopy(
                  zh: '≠ 兩組樣本結果不同　同意率相差至少 15 個百分點',
                  en:
                      '≠ The two samples differ　Agreement differs by at least 15 percentage points',
                ),
              ),
            if (i['reason_codes'].isNotEmpty) const Text('跨立場比較未涵蓋所有人。'),
          ],
          if (answers.containsKey(id)) Text('我的回應 · ${_choices[answers[id]!]}'),
          Wrap(
            children: [
              if (s['source_thread_id'] != null)
                action('原討論串', () async {
                  await launchUrl(
                    Uri.parse(t['canonical_url']).resolve(
                      '/#/boards/${Uri.encodeComponent(t["board"])}/threads/${Uri.encodeComponent(s["source_thread_id"])}',
                    ),
                  );
                }),
            ],
          ),
        ]);
      },
    );
    final sections = <String, List>{
      '不同立場的共識': [
        for (final s in ranked)
          if (byId[s['id']]['classification'].startsWith('cross_group')) s,
      ],
      '看法分歧': [
        for (final type in ['polarized', 'overall_split'])
          for (final s in ranked)
            if (byId[s['id']]['classification'] == type) s,
      ],
      '其他觀點': [
        for (final s in ranked)
          if (byId[s['id']]['classification'] == 'other') s,
      ],
      '仍需更多回應': [
        for (final s in items)
          if (s['kind'] != 'anchor' && byId[s['id']]?['classification'] == null)
            s,
      ],
    };
    final qualification = shown['algorithm_version'] == '1.0'
        ? trustCopy(context, 'deliberation.legacy')
        : trustCopy(context, 'deliberation.current');
    final examples = <Widget>[];
    for (final kind in ['cross_group_', 'polarized']) {
      final found = ranked.where(
        (s) => byId[s['id']]?['classification']?.startsWith(kind) == true,
      );
      final isSplit = kind == 'polarized';
      examples.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            isSplit ? '看法最不同' : '不同立場的共識',
            style: Theme.of(context).textTheme.titleMedium
                ?.copyWith(color: isSplit ? division : agreement),
          ),
        ),
      );
      examples.add(
        Text(
          found.isEmpty
              ? (kind == 'polarized' ? '還沒有可公開的分歧' : '還沒有可公開的共識')
              : '${_types[byId[found.first["id"]]["classification"]]} · ${found.first["text"]}',
        ),
      );
    }
    return [
      Text(
        '${_stage[t["status"]]}',
        style: Theme.of(context).textTheme.titleSmall
            ?.copyWith(color: Theme.of(context).colorScheme.primary),
      ),
      title(t['title']),
      Text(t['prompt'], style: Theme.of(context).textTheme.bodyLarge),
      if (widget.board != publicScope)
        Text('所屬看板 · ${t['board_title'] ?? t['board'] ?? widget.board}'),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Wrap(
          spacing: 10,
          children: [
            for (final (index, label) in ['參與', '結果', '討論'].indexed)
              if (index != 0 || open)
                ChoiceChip(
                  label: Text(label),
                  selected: (open || pane != 0 ? pane : 1) == index,
                  onSelected: busy
                      ? null
                      : (_) => setState(() => selectPane(index)),
                ),
          ],
        ),
      ),
      if (open && pane == 0 && queue.isNotEmpty) ...blind(),
      if (open && pane == 0 && viewer?['queue_unavailable'] == true)
        const Text('加密服務暫不可用，仍可查看結果。'),
      if (open && pane != 2 && completion != null)
        Semantics(liveRegion: true, child: Text(completion!)),
      if (!split || (t['source_references'] as List? ?? []).isNotEmpty)
        referenceLinks(),
      if ((t['related_threads'] as List? ?? []).isNotEmpty)
        group([
          title('關聯討論'),
          for (final ref in t['related_threads'])
            action('查看討論串', () async {
              await launchUrl(
                Uri.parse(t['canonical_url']).resolve(
                  '/#/boards/${Uri.encodeComponent(ref["board_id"])}/threads/${Uri.encodeComponent(ref["thread_id"])}',
                ),
              );
            }),
        ]),

      const SizedBox(height: 10),
      Text(
        '${t['ai_assisted'] == true ? 'AI 協作 · 由 ${t["host"]} 審定發布' : '${t["host"]} 發起'}\n截止 ${deliberationTime(t["closes_at"])}',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      Wrap(
        children: [
          if (open && pane == 0) ...[
            if (queue.isEmpty)
              primary(completion == null ? '重新載入觀點' : '查看新觀點', loadEntry),
            action('＋ 提出觀點', () async => selectPane(2)),
          ],
          action('分享公開連結', () async {
            await SharePlus.instance.share(
              ShareParams(
                text: t['canonical_url'],
                sharePositionOrigin: const Rect.fromLTWH(12, 12, 1, 1),
              ),
            );
          }),
        ],
      ),
      ExpansionTile(
        title: const Text('查看背景與計算方式'),
        children: [
          Text(ruleText(t)),
          Text(t['context']),

          Text(
            '立場題同意為甲、不同意為乙，跳過或未答不分組。每句每帳號一次，同意率不含跳過。$qualification兩樣本重疊，不能相加。每 15 分鐘更新。',
          ),
        ],
      ),
      if (pane == 1 || (!open && pane == 0)) ...[
        title('目前的回應'),
        if (dual != null)
          ConsensusDualResults(
            topic: t,
            reports: dual,
            mode: comparisonMode,
            onModeChanged: (v) => setState(() => comparisonMode = v),
            chronological: chronological,
            onChronologicalChanged: (v) => setState(() => chronological = v),
            busy: busy,
            onRetry: () => run(load),
            onReadViewpoints: () => readViewpoints(t),
            onDiscussion: () => setState(() => selectPane(2)),
            onBack: () {
              if (Navigator.of(context).canPop()) {
                Navigator.of(context).pop();
              }
            },
            answers: answers,
            seen: seen,
            threadAction: (s) => TextButton(
              onPressed: () =>
                  openThread(t, s['source_thread_id'].toString()),
              child: Text(
                context.uiCopy(zh: '原討論串', en: 'Original thread'),
              ),
            ),
          )
        else ...[
          Wrap(
            children: [
              for (final v in [false, true])
                ChoiceChip(
                  selected: all == v,
                  label: Text(cohortName(v)),
                  onSelected: busy
                      ? null
                      : (_) => run(() async {
                          all = v;
                          await load();
                        }),
                ),
            ],
          ),
          Text(_cohortStatus(r, shown)),
          Text(
            '${t["last_safe"] != null ? "上次安全結果" : "統計時間"} ${deliberationTime(shown["as_of"])} · v${shown["algorithm_version"]}',
          ),
          if (shown['reason_codes'].contains('pending_changes'))
            const Text('未含最後一批變動'),
          if (ranked.isNotEmpty)
            group(examples)
          else if (r['status'] == 'insufficient')
            const Text('為了保護參與者，達到公開門檻後才會顯示比例。現在可以先閱讀下方觀點。'),
          const Text('結果來自主動參與這場討論的帳號。驗證可減少重複參與，無法排除集體動員。結果不代表全體民意。'),
          title('觀點分析'),
          SwitchListTile(
            value: chronological,
            onChanged: (v) => setState(() => chronological = v),
            title: const Text('按時間查看全部觀點'),
          ),
          if (!chronological)
            for (final section in sections.entries)
              if (section.value.isNotEmpty)
                group([
                  title(
                    section.key,
                    color: switch (section.key) {
                      '不同立場的共識' => agreement,
                      '看法分歧' => division,
                      _ => null,
                    },
                  ),
                  for (final s in section.value.take(
                    expanded.contains(section.key) ? section.value.length : 3,
                  ))
                    resultCard(s),
                  if (section.value.length > 3)
                    action(
                      expanded.contains(section.key) ? '收合' : '查看全部',
                      () async {
                        if (!expanded.add(section.key)) {
                          expanded.remove(section.key);
                        }
                      },
                    ),
                ]),
          if (chronological)
            for (final s in items)
              if (s['kind'] != 'anchor') resultCard(s),
        ],
        ExpansionTile(
          key: PageStorageKey('responses-${widget.topic}'),
          title: const Text('我的回應'),
          children: [
            for (final s in items)
              if (viewer?['answered'].contains(s['id']) == true)
                group([
                  Text(s['text']),
                  Wrap(
                    children: [
                      if (open)
                        action(
                          viewer!['reconfirm'].contains(s['id'])
                              ? '重新確認'
                              : '改答',
                          () => start(s['id']),
                        ),
                      action('撤回回答', () => withdraw(s['id'], false)),
                    ],
                  ),
                ]),
            Wrap(
              children: [
                action('重新驗證並比較', () => readMine(false)),
                action('下載本人 JSON', () => readMine(true)),
              ],
            ),
            if (viewer?['queue_unavailable'] == true)
              const Text('加密服務暫不可用，仍可撤回。'),
            for (final id in viewer?['answered'] ?? [])
              if (!items.any((s) => s['id'] == id))
                action('撤回已隱藏項目的回答 · $id', () => withdraw(id, false)),
            for (final s in viewer?['hidden'] ?? [])
              group([
                Text('已隱藏 · ${s["text"]}'),
                if (viewer!['own'].contains(s['id']))
                  action('撤回陳述', () => withdraw(s['id'], true)),
              ]),
          ],
        ),
      ],
      if (pane == 2) ...[
        if (open)
          group([
            input('補充觀點'),
            const Text('陳述以假名公開，主機可辨識作者。'),
            if (proposal.isNotEmpty)
              for (final s in items)
                if (s['text'].contains(proposal) ||
                    proposal.contains(s['text']))
                  action('相似項 · ${s["text"]}', () => start(s['id'])),
            input('來源討論串 ID'),
            action('公開陳述', () async {
              final source = field('來源討論串 ID').text;
              await send('/statements', {
                'text': proposal,
                'intent_id': _uid(),
                if (source.isNotEmpty) 'source_thread_id': source,
              });
              field('補充觀點').clear();
              await load();
            }),
          ]),
        title('討論'),
        DropdownButton<String>(
          isExpanded: true,
          itemHeight: null,
          value: sort,
          onChanged: (v) => setState(() => sort = v!),
          items: [
            for (final k in ['最新優先', '強驗證作者優先', '只看強驗證作者'])
              DropdownMenuItem(
                value: k,
                child: Text(switch (k) {
                  '強驗證作者優先' => context.uiCopy(
                    zh: 'Lv.2 作者優先',
                    en: 'Lv.2 authors first',
                  ),
                  '只看強驗證作者' => context.uiCopy(zh: '只看 Lv.2', en: 'Lv.2 only'),
                  _ => context.uiCopy(zh: '最新優先', en: 'Newest first'),
                }),
              ),
          ],
        ),
        for (final c in comments)
          ListTile(
            title: Text(
              c["handle"].toString() +
                  (c["verified"] == true && !isAnonymousPayload(c as Map)
                      ? ' ' + trustCopy(context, 'trust.badge.lv2')
                      : ''),
            ),
            subtitle: Text(c['text']),
          ),
        if (t['locked'] == true) const Text('討論已鎖定'),
        if (open && target != null && t['locked'] != true)
          group([
            choose(false),
            input('具名公開回覆', length: 2000),
            action('送出回覆', () async {
              await send('/replies', {
                'intent_id': _uid(),
                'text': field('具名公開回覆').text,
                'statement_id': target,
              });
              field('具名公開回覆').clear();
              await load();
            }),
          ]),
        ExpansionTile(
          title: Text(mod ? '管理與檢舉觀點' : '檢舉或撤回觀點'),
          children: [
            if (mod) ...[const Text('重複項指向'), choose(true)],
            for (final s in items)
              Builder(
                builder: (context) {
                  final String id = s['id'];
                  return group([
                    Text(s['text']),
                    Wrap(
                      children: [
                        if (viewer?['own'].contains(id) == true)
                          action('撤回陳述', () => withdraw(id, true)),
                        action('檢舉', () => moderation('report', id)),
                        if (mod)
                          for (final e in {
                            'reject_duplicate': '標記重複',
                            'remove': '移除',
                            'mute': '禁言',
                          }.entries)
                            action(e.value, () => moderation(e.key, id)),
                      ],
                    ),
                  ]);
                },
              ),
          ],
        ),
        title('板務與公開紀錄'),
        if (mod)
          Wrap(
            children: [
              for (final e in {
                if (t['locked'] == true) 'unlock': '解除鎖定' else 'lock': '鎖定討論',
                'freeze': '凍結',
                'publish': '結案',
                'archive': '歸檔',
                'review_release': '解除複核',
              }.entries)
                action(e.value, () => moderation(e.key, t['id'])),
            ],
          ),
        for (final x in viewer?['cases'] ?? [])
          if (x['status'] == 'open')
            group([
              Text('${x["action"]} · ${x["reason_code"]} · ${x["target_id"]}'),
              if (mod)
                Wrap(
                  children: [
                    for (final e in {
                      'dismiss': '駁回',
                      'restore': '復原',
                      'remove': '移除',
                      'unmute': '解除禁言',
                      'uphold': '維持',
                    }.entries)
                      action(
                        e.value,
                        () => moderation(e.key, x['target_id'], x['id']),
                      ),
                  ],
                ),
            ]),
        for (final e in t['audit'])
          group([
            Text(
              '${DateTime.fromMillisecondsSinceEpoch(e["at"] * 1000)} · ${e["action"]} · ${e["reason_code"]} · ${e["target_id"]}',
            ),
            if (['remove', 'mute', 'reject_duplicate'].contains(e['action']))
              Wrap(
                children: [
                  action('申訴', () => moderation('appeal', e['target_id'])),
                  if (mod)
                    action(
                      '復原',
                      () => moderation(
                        e['action'] == 'mute' ? 'unmute' : 'restore',
                        e['target_id'],
                      ),
                    ),
                ],
              ),
          ]),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final navigation = widget.navigation;
    final wide = MediaQuery.sizeOf(context).width >= 840;
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      bottomNavigationBar: navigation == null || wide
          ? null
          : V3BottomBar(
              selected: navigation.selected,
              onSelect: navigation.select,
            ),
      appBar: AppBar(
        title: Text(
          widget.board == publicScope || widget.board == null
              ? '大家怎麼看'
              : '看板話題',
        ),
        actions: [
          IconButton(
            onPressed: busy
                ? null
                : () => run(() async {
                    queue = [];
                    await loadEntry();
                  }),
            icon: const Icon(Icons.refresh),
            tooltip: '重新整理',
          ),
        ],
      ),
      body: SafeArea(
        child: Row(
          children: [
            if (navigation != null && wide)
              V3SideBar(
                selected: navigation.selected,
                onSelect: navigation.select,
                onCompose: navigation.compose,
              ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final split =
                      constraints.maxWidth >= 920 &&
                      MediaQuery.textScalerOf(context).scale(16) <= 22 &&
                      creating == null &&
                      (queue.isEmpty || continuous) &&
                      (topic != null || widget.topic == null);
                  return Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: split ? 1080 : 760),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              children: [
                                SizedBox(
                                  height: 4,
                                  child: busy
                                      ? const LinearProgressIndicator()
                                      : null,
                                ),
                                if (error != null)
                                  Semantics(
                                    liveRegion: true,
                                    child: Text(error!),
                                  ),
                                if (error != null &&
                                    topic == null &&
                                    widget.topic != null)
                                  action('重新載入話題', loadEntry),
                                if (duplicate != null)
                                  action('前往原句', () async {
                                    final id = duplicate;
                                    duplicate = null;
                                    if (id != null) await start(id);
                                  }),
                                Expanded(
                                  child: ListView(
                                    controller: scroll,
                                    padding: const EdgeInsets.all(16),
                                    children: creating != null
                                        ? editor()
                                        : queue.isNotEmpty && !continuous
                                        ? blind()
                                        : topic != null
                                        ? detail(split: split)
                                        : widget.topic == null
                                        ? directory(split: split)
                                        : [],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (split)
                            SizedBox(
                              width: 300,
                              child: ListView(
                                primary: false,
                                padding: const EdgeInsets.fromLTRB(
                                  4,
                                  16,
                                  16,
                                  24,
                                ),
                                children: [
                                  topic == null
                                      ? participationGuide()
                                      : topicInfo(topic!),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
