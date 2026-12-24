import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../services/consensus_crypto.dart';
import '../services/consensus_source_references.dart';
import '../services/v3_thin_client_service.dart';
import '../services/v3_relay_client.dart';

typedef Json = Map<String, dynamic>;
const _choices = ['同意', '不同意', '跳過'];
const _types = {
  'cross_group_agree': '共同認同',
  'cross_group_disagree': '共同反對',
  'polarized': '跨立場歧異',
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
  'collecting': '收集中',
  'frozen': '已凍結',
  'published': '已結案',
  'archived': '已歸檔',
};
const _errors = {
  'board_restricted': '權限不足、非討論作者／板務或已禁言',
  'relation_limit': '此審議的關聯數已達上限',
  'not_found': '議題或來源討論已不存在或不可公開瀏覽',
  'tier_required': '未達看板驗證門檻',
  'duplicate_statement': '已有相同陳述',
  'deliberation_closed': '已停止收件',
  'pilot_paused': '試辦暫停此操作，仍可撤回',
  'rate_limited': '操作太頻繁，請稍後重試',
  'stale_vote_intent': '其他裝置已更新，請重新整理',
  'stale_version': '議題已更新，請重新整理',
  'independent_review_required': '需由另一位板主處理',
  'invalid_statement': '請檢查看板來源、文字及期限',
  'analysis_key_unavailable': '加密服務暫不可用',
  'reauth_required': '請重新驗證同一帳號',
};
String _displayTime(dynamic raw) {
  final parsed = DateTime.tryParse(raw?.toString() ?? '');
  if (parsed == null) return '尚未提供';
  final t = parsed.toUtc().add(const Duration(hours: 8));
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${t.year}/${pad(t.month)}/${pad(t.day)} ${pad(t.hour)}:${pad(t.minute)}（台北時間）';
}

String _uid() => const Uuid().v4();
String _base(String board) =>
    '/api/v3/boards/${Uri.encodeComponent(board)}/deliberations';

class ConsensusEntry extends StatelessWidget {
  final bool showLabel;
  const ConsensusEntry({
    this.showLabel = false,
    super.key,
    required this.service,
    this.board,
    this.source,
  });
  final V3ThinClientService service;
  final String? board, source;
  @override
  Widget build(BuildContext context) {
    void open() => Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ConsensusScreen(service: service, board: board, source: source),
      ),
    );
    const icon = Icon(Icons.forum_outlined);
    if (showLabel) {
      return TextButton.icon(
        onPressed: open,
        icon: icon,
        label: Text(source == null ? '看板審議' : '關聯或發起審議'),
      );
    }
    return IconButton(
      tooltip: board == null ? '審議探索' : '看板審議',
      icon: icon,
      onPressed: open,
    );
  }
}

class ConsensusScreen extends StatefulWidget {
  const ConsensusScreen({
    super.key,
    required this.service,
    this.board,
    this.topic,
    this.source,
  });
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
  @override
  void initState() {
    super.initState();
    field('來源討論串 ID').text = widget.source ?? '';
    run(load);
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
      error = _errors[e.error] ?? '操作失敗，請確認登入與權限後重試。';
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

  Future<void> load() async {
    if (widget.topic == null) {
      final data = await service.relayClient.consensus('/api/v3/deliberations');
      boards = (data['boards'] as List)
          .where(
            (b) =>
                widget.source != null ||
                widget.board == null ||
                b['id'] == widget.board,
          )
          .toList();
      return;
    }
    try {
      final data = await service.relayClient.consensus(
        '$path?cohort=${all ? "all_accounts" : "verified_human"}',
      );
      topic = data;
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
      consent = false;
      witnessConsent = false;
    }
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
  Widget title(String text) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Semantics(
      header: true,
      child: Text(text, style: Theme.of(context).textTheme.titleLarge),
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
  void openTopic(String b, String id) => Navigator.push(
    context,
    MaterialPageRoute(
      builder: (_) => ConsensusScreen(
        service: service,
        board: b,
        topic: id,
        source: b == widget.board ? widget.source : null,
      ),
    ),
  );
  String ruleText(dynamic b) {
    final r = b['rules'];
    final role =
        const {
          'posters': '可發文者',
          'moderators': '板主',
          'owners': '看板擁有者',
        }[r?['creation']] ??
        '可發文者';
    return 'Lv.${b["min_post_tier"]} 可參與 · $role 可發起 · 最低 ${r?["min_participants"] ?? 30} 人，兩方各 ${r?["min_group"] ?? 10} 人。${(r?["attributes"] ?? []).join("、")}';
  }

  bool related(dynamic t) =>
      widget.source != null &&
      (t['related_threads'] as List? ?? []).any(
        (r) => r['board_id'] == widget.board && r['thread_id'] == widget.source,
      );

  Widget directoryTopic(dynamic b, dynamic t) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ListTile(
        title: Text(t['title']),
        subtitle: Text(
          '${b["title"]} · ${_stage[t["status"]]} · ${_states[t["report"]["status"]]}${related(t) ? " · 已關聯" : ""}',
        ),
        onTap: () => openTopic(b['id'], t['id']),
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
          child: Text(related(t) ? '取消關聯' : '關聯此審議'),
        ),
    ],
  );

  List<Widget> directory() => [
    if (boards.isEmpty && !busy) const Text('目前沒有開放的試辦看板。'),
    if (widget.source != null)
      group([
        title('已關聯的審議'),
        const Text('討論作者或板務可關聯既有議題，也可以在原看板發起新審議；關聯不會改變參與權限。'),
        if (!boards.any((b) => (b['topics'] as List).any(related)))
          const Text('尚無關聯'),
        for (final b in boards)
          for (final t in b['topics'])
            if (related(t)) directoryTopic(b, t),
      ]),
    for (final b in boards)
      group([
        title(
          '${b["scope"] == "public" ? "公共審議" : b["title"]} · Lv.${b["min_post_tier"]}',
        ),
        if (widget.source == null || widget.board == b['id'])
          action(widget.source == null ? '發起審議' : '由此討論發起審議', () async {
            creating = b['id'];
            top();
          }),
        for (final t in b['topics'])
          if (!related(t)) directoryTopic(b, t),
      ]),
  ];
  String sourceField(int index, String name) =>
      index == 1 ? name : '$name $index';

  Widget referenceLinks({bool collapsed = false}) {
    final refs = consensusSourceReferences(topic ?? {});
    if (refs.isEmpty) return const SizedBox.shrink();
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
              Text(
                ref['publisher'] == ref['host']
                    ? ref['host']!
                    : "${ref['publisher']} · ${ref['host']}",
              ),
              Text(
                ref['viewpoint'] == null
                    ? '尚未提供報導觀點'
                    : '報導觀點（發起者整理）：${ref['viewpoint']}',
              ),
            ],
          ),
        ),
    ];
    return collapsed
        ? ExpansionTile(title: const Text('參考報導與觀點'), children: children)
        : group([title('參考報導'), ...children]);
  }

  List<Widget> editor() => [
    title('發起議題'),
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
      input(sourceField(i, '報導觀點（發起者整理）'), length: 1000),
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
          'viewpoint': field(sourceField(i, '報導觀點（發起者整理）')).text.trim(),
        }..removeWhere((_, v) => v.isEmpty);
        if (url.isEmpty) {
          if (values.isNotEmpty) {
            error = '每篇報導觀點必須附來源連結。';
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
          if (ref['viewpoint'] != null) Text('報導觀點 · ${ref['viewpoint']}'),
        ],
        Text("截止時間 · ${_displayTime(preview!['closes_at'])}"),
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
  Future<void> start([String? id]) async {
    // Consent covers this answer round only, including retries within it.
    consent = false;
    witnessConsent = false;
    viewer = await send('/viewer', {});
    if (viewer!['queue_unavailable'] == true) {
      error = '加密服務暫不可用';
      return;
    }
    // Preserve the server's semi-random coverage-aware order.
    queue = id == null
        ? [
            for (final s in items)
              if (s['kind'] == 'anchor' &&
                  !viewer!['answered'].contains(s['id']))
                s['id'],
            ...viewer!['queue'],
          ]
        : [id];
    if (queue.isEmpty) error = '目前沒有未答項目';
    top();
  }

  Future<void> vote(int choice) async {
    final sid = queue.first;
    final v = viewer!['versions'][sid] ?? 0;
    if (pending?['sid'] != sid ||
        pending?['choice'] != choice ||
        pending?['v'] != v ||
        (pending?['body']['witness_consent'] == true) != witnessConsent) {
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
          if (witnessConsent) 'witness_consent': true,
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
    queue.removeAt(0);
    if (queue.isEmpty) await load();
  }

  List<Widget> blind() {
    final item = items.firstWhere((s) => s['id'] == queue.first);
    return [
      group([
        Text(item['kind'] == 'anchor' ? '立場題，可略過' : '本輪還有 ${queue.length} 題'),
        Semantics(header: true, liveRegion: true, child: title(item['text'])),
        referenceLinks(collapsed: true),
        if (!consent) ...[
          const Text(
            '主機知道參與帳號，選項在裝置上加密，僅供統計彙總。小樣本仍有推論風險。截止後 90 天內可撤回，期滿銷毀個別回應。',
          ),
          if (topic?['witness_available'] == true)
            CheckboxListTile(
              value: witnessConsent,
              title: const Text('若我有有效社群見證，同意將此輪回答納入高信任性意見的匿名彙總。'),
              onChanged: busy
                  ? null
                  : (value) => setState(() => witnessConsent = value == true),
            ),
          action('了解並同意，開始回答', () async {
            consent = true;
          }),
        ] else ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (int i = 0; i < 3; i++)
                OutlinedButton(
                  onPressed: busy ? null : () => run(() => vote(i)),
                  child: Text(_choices[i]),
                ),
            ],
          ),
          if (item['kind'] == 'anchor')
            action('略過立場題', () async {
              queue.removeAt(0);
              if (queue.isEmpty) await load();
            }),
        ],
        action('稍後繼續', () async {
          queue = [];
          await load();
        }),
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

  List<Widget> detail() {
    final t = topic!, r = t['report'], shown = t['last_safe'] ?? r;
    final open = t['status'] == 'collecting',
        mod = viewer?['moderator'] == true;
    final byId = {for (final i in shown['items']) i['statement_id']: i};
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
    final sections = <String, List>{
      '跨立場共識': [
        for (final s in ranked)
          if (byId[s['id']]['classification'].startsWith('cross_group')) s,
      ],
      '歧異': [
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
        ? '這份報告的高信任性意見僅納入作答與統計時均具有效 Lv.2 資格的帳號。'
        : '高信任性意見納入作答與統計時均具有效 Lv.2 資格，或已同意且兩個時間點均有有效社群見證的帳號。';
    final examples = <Widget>[];
    for (final kind in ['cross_group_', 'polarized']) {
      final found = ranked.where(
        (s) => byId[s['id']]?['classification']?.startsWith(kind) == true,
      );
      examples.add(
        Text(
          found.isEmpty
              ? (kind == 'polarized' ? '尚無可公開歧異' : '尚無可公開交集')
              : '${_types[byId[found.first["id"]]["classification"]]} · ${found.first["text"]}',
        ),
      );
    }
    return [
      title(t['title']),
      Text(ruleText(t)),
      Text(t['prompt']),
      referenceLinks(),
      Text(
        '權限歸屬：${t["scope"] == "public" ? "公共審議" : t["board_title"] ?? t["board"]}',
      ),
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
      Text(
        '${_stage[t["status"]]} · ${t["host"]} 發起 · Lv.${t["min_post_tier"]} 可參與\n截止 ${_displayTime(t["closes_at"])}',
      ),
      if (open)
        group([
          FilledButton(
            onPressed: busy ? null : () => run(() => start()),
            child: const Text('回答幾題'),
          ),
          const Text('一次回答一個觀點，題目由系統公平派發。可以同意、不同意或跳過，也可以只看討論。'),
        ]),
      Wrap(
        children: [
          for (final v in [false, true])
            ChoiceChip(
              selected: all == v,
              label: Text(v ? '全體意見' : '高信任性意見'),
              onSelected: busy
                  ? null
                  : (_) => run(() async {
                      all = v;
                      await load();
                    }),
            ),
        ],
      ),
      Text(
        '${!all && r["status"] == "insufficient" ? "高信任性意見樣本不足 · " : ""}${_states[r["status"]]} · ${shown["participant_count"] ?? "—"} 個帳號',
      ),
      Text(
        '${t["last_safe"] != null ? "上次安全結果" : "統計時間"} ${_displayTime(shown["as_of"])} · v${shown["algorithm_version"]}',
      ),
      if (shown['reason_codes'].contains('pending_changes'))
        const Text('未含最後一批變動'),
      group(examples),
      Wrap(
        children: [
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
      const Text('結果來自主動參與這場討論的帳號。驗證可減少重複參與，無法排除集體動員。結果不代表全體民意。'),
      ExpansionTile(
        title: const Text('背景與分母'),
        children: [
          Text(t['context']),
          Text(
            '立場題同意為甲、不同意為乙，跳過或未答不分組。每句每帳號一次，同意率不含跳過。$qualification不加權，不代表意見較正確或較具代表性。兩樣本重疊，不能相加。每 15 分鐘更新。',
          ),
        ],
      ),
      title('我的回應'),
      Wrap(
        children: [
          action('重新驗證並比較', () => readMine(false)),
          action('下載本人 JSON', () => readMine(true)),
        ],
      ),
      if (viewer?['queue_unavailable'] == true) const Text('加密服務暫不可用，仍可撤回。'),
      for (final id in viewer?['answered'] ?? [])
        if (!items.any((s) => s['id'] == id))
          action('撤回已隱藏項目的回答 · $id', () => withdraw(id, false)),
      for (final s in viewer?['hidden'] ?? [])
        group([
          Text('已隱藏 · ${s["text"]}'),
          if (viewer!['own'].contains(s['id']))
            action('撤回陳述', () => withdraw(s['id'], true)),
        ]),
      title('所有觀點'),
      SwitchListTile(
        value: chronological,
        onChanged: (v) => setState(() => chronological = v),
        title: const Text('按時間查看全部觀點'),
      ),
      if (!chronological)
        for (final section in sections.entries)
          if (section.value.isNotEmpty)
            group([
              title(section.key),
              for (final s in section.value.take(
                expanded.contains(section.key) ? section.value.length : 3,
              ))
                Text(
                  '${_types[byId[s["id"]]?["classification"]] ?? "尚無結果"} · ${s["text"]}',
                ),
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
      if (mod) ...[const Text('重複項指向'), choose(true)],
      for (final s in items)
        Builder(
          builder: (context) {
            final String id = s['id'];
            final i = byId[id];
            return group([
              Text(
                '${s["kind"] == "anchor" ? "立場題" : _types[i?["classification"]] ?? "仍需更多回應"}${seen > 0 && s["created"] > seen ? " · 新增" : ""}',
              ),
              title(s['text']),
              if (i?['classification'] != null) ...[
                Text(
                  '整體同意率 ${ratio(i["agree"], i["agree"] + i["disagree"])} · 跳過 ${i["pass"]}',
                ),
                if (i['classification'].startsWith('cross_group') ||
                    i['classification'] == 'polarized')
                  for (final g in i['groups'])
                    Text(
                      '${g["side"] == "agree" ? "甲" : "乙"} ${ratio(g["agree"], g["decisive"])}',
                    ),
                if (i['different'] == true)
                  Text(
                    '兩組樣本結果不同，相差至少 15 個百分點。高信任性及全體有效回答數 ${(i["denominators"] ?? []).join(" / ")}',
                  ),
                if (i['reason_codes'].isNotEmpty) const Text('跨立場比較未涵蓋所有人。'),
              ],
              if (answers.containsKey(id))
                Text('我的回應 · ${_choices[answers[id]!]}'),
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
                  if (open)
                    action(
                      viewer?['reconfirm'].contains(id) == true
                          ? '重新確認'
                          : viewer?['answered'].contains(id) == true
                          ? '改答'
                          : '表態',
                      () => start(id),
                    ),
                  if (viewer?['answered'].contains(id) == true)
                    action('撤回回答', () => withdraw(id, false)),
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
      if (open)
        group([
          input('補充觀點'),
          const Text('陳述以假名公開，主機可辨識作者。'),
          if (proposal.isNotEmpty)
            for (final s in items)
              if (s['text'].contains(proposal) || proposal.contains(s['text']))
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
            DropdownMenuItem(value: k, child: Text(k)),
        ],
      ),
      for (final c in comments)
        ListTile(
          title: Text('${c["handle"]} ${c["verified"] ? "Lv.2" : ""}'),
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
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.topic != null
            ? '審議'
            : widget.source != null
            ? '此討論的審議'
            : widget.board != null
            ? '看板審議'
            : '審議探索',
      ),
      actions: [
        IconButton(
          onPressed: busy
              ? null
              : () => run(() async {
                  queue = [];
                  await load();
                }),
          icon: const Icon(Icons.refresh),
          tooltip: '重新整理',
        ),
      ],
    ),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            children: [
              if (busy) const LinearProgressIndicator(),
              if (error != null)
                Semantics(liveRegion: true, child: Text(error!)),
              if (duplicate != null)
                action('前往原句', () async {
                  final id = duplicate;
                  duplicate = null;
                  await start(id);
                }),
              Expanded(
                child: ListView(
                  controller: scroll,
                  padding: const EdgeInsets.all(16),
                  children: creating != null
                      ? editor()
                      : queue.isNotEmpty
                      ? blind()
                      : topic != null
                      ? detail()
                      : widget.topic == null
                      ? directory()
                      : [],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
