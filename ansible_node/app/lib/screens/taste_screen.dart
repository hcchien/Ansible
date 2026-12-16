import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../services/taste.dart';
import '../services/taste_assist.dart';
import '../services/v3_relay_client.dart';
import '../services/v3_thin_client_service.dart';

const labels = {
  'food': '美食',
  'film': '電影',
  'self': '自費',
  'independent': '自主體驗無合作',
  'gift': '贈品或招待',
  'paid': '有償合作',
  'related': '關係人',
  'unknown': '未揭露',
  'like': '喜歡',
  'dislike': '不喜歡',
  'skip': '略過',
  'none': '沒試過',
  'ambience': '環境',
  'flavor': '口味',
  'service': '服務',
  'story': '劇情',
  'acting': '演技',
  'latest': '最新',
  'popular': '熱門',
  'near': '品味相近',
  'explore': '探索不同品味',
  'report': '檢舉',
  'hold': '暫停推薦 24 小時',
  'release': '解除',
  'appeal': '申訴',
  'disclosure': '利益揭露',
  'duplicate': '重複',
  'experience': '體驗疑義',
  'correction': '更正',
  '': '未選',
};

class TasteScreen extends StatefulWidget {
  const TasteScreen({
    super.key,
    required this.service,
    required this.board,
    required this.post,
    this.domains = const ['food', 'film'],
  });
  final V3ThinClientService service;
  final String board, post;
  final List<String> domains;
  @override
  State<TasteScreen> createState() => _TasteState();
}

class _TasteState extends State<TasteScreen> with WidgetsBindingObserver {
  final data = <String, TasteRow>{};
  String domain = 'food',
      mode = 'latest',
      target = '',
      query = '',
      reason = 'disclosure',
      error = '';
  bool enabled = false, only = false, busy = false;
  TasteRow draft = {}, meta = {};
  List items = [], rows = [];
  int serial = 0;
  String? owner;
  StreamSubscription<List<ConnectivityResult>>? network;
  V3ThinClientService get service => widget.service;
  TasteRow get local => data.putIfAbsent(
    domain,
    () => {
      'reader': <String, TasteRow>{},
      'follow': <String>[],
      'hidden': <String>[],
    },
  );
  Map<String, TasteRow> get reader => local['reader'];
  List<String> get hidden => local['hidden'];
  List<String> get follow => local['follow'];
  String get resource => 'reviews/${Uri.encodeComponent(widget.post)}';
  List<String> get aspects => domain == 'food'
      ? ['flavor', 'ambience', 'service']
      : ['story', 'acting'];
  @override
  void initState() {
    super.initState();
    domain = widget.domains.first;
    owner = service.account?.did;
    service.addListener(changed);
    WidgetsBinding.instance.addObserver(this);
    network = Connectivity().onConnectivityChanged.listen(
      (v) {
        if (mounted && v.contains(ConnectivityResult.none)) {
          clearView();
        }
      },
      onError: (_) {
        if (mounted) {
          clearView();
        }
      },
    );
    load();
  }

  void clearView() {
    serial++;
    setState(() {
      rows = [];
      meta = {};
      busy = false;
      error = '請重新連線確認公開授權';
    });
  }

  void changed() {
    if (service.account?.did != owner) {
      data.clear();
      domain = widget.domains.first;
      query = '';
      target = '';
      reason = 'disclosure';
      draft = {};
      owner = service.account?.did;
      enabled = false;
      mode = 'latest';
      only = false;
    }
    load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      changed();
    } else {
      clearView();
    }
  }

  @override
  void dispose() {
    service.removeListener(changed);
    network?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    data.clear();
    super.dispose();
  }

  Future<void> load() async {
    final seq = ++serial;
    setState(() {
      busy = true;
      error = '';
      rows = [];
      meta = {};
    });
    try {
      final api = service.relayClient;
      final info = await api.taste(widget.board, resource);
      if (!mounted || seq != serial) return;
      final res = await api.taste(widget.board, 'candidates?domain=$domain');
      if (!mounted || seq != serial) {
        return;
      }
      if (owner != service.account?.did) {
        changed();
        return;
      }
      if (res['complete'] != true || res['catalog_version'] != 1) {
        throw StateError('incomplete');
      }
      setState(() {
        meta = {...info, 'model': res['assist'], 'paused': res['paused']};
        if (res['paused'] == true) {
          enabled = false;
          mode = 'latest';
          only = false;
          res['reviews'] = [];
        }
        items = res['items'];
        rows = (res['reviews'] as List)
            .where(
              (r) =>
                  !hidden.contains(r['author']) &&
                  !service.isAuthorBlocked(r['author']),
            )
            .toList();
        busy = false;
      });
    } catch (_) {
      if (mounted && seq == serial) {
        clearView();
        setState(() {
          error = '此板未啟用，或目前無法確認公開授權。';
        });
      }
    }
  }

  Future<void> send(
    String method,
    TasteRow body, {
    bool moderation = false,
  }) async {
    if (owner == null || owner != service.account?.did) {
      changed();
      return;
    }
    final seq = ++serial;
    setState(() {
      busy = true;
    });
    try {
      await service.relayClient.taste(
        widget.board,
        moderation
            ? 'moderation/${Uri.encodeComponent(widget.post)}'
            : resource,
        token: service.session!.sessionToken,
        method: method,
        body: {
          ...body,
          'revision': meta['revision'],
          'version': meta['version'],
          'intent_id': const Uuid().v4(),
        },
      );
      if (mounted && seq == serial) {
        await load();
      }
    } catch (e) {
      if (mounted && seq == serial) {
        setState(() {
          busy = false;
          rows = [];
          error = e is V3RelayException && e.statusCode == 409
              ? '版本已變更，請重新讀取'
              : '請檢查板規、權限或連線';
        });
      }
    }
  }

  Future<bool> confirm(String message, {required String action}) async {
    final seq = serial;
    final accepted =
        await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            content: Text(message),
            actions: [
              btn('取消', () => Navigator.pop(ctx, false)),
              btn(action, () => Navigator.pop(ctx, true)),
            ],
          ),
        ) ??
        false;
    return mounted &&
        seq == serial &&
        owner == service.account?.did &&
        accepted;
  }

  Widget btn(String title, VoidCallback action) =>
      TextButton(onPressed: action, child: Text(title));
  Widget pick(
    String name,
    List<String> values,
    String? value,
    ValueChanged<String> action, {
    Map<String, String> names = const {},
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(name, style: Theme.of(context).textTheme.labelLarge),
        Semantics(
          label: name,
          child: DropdownButton<String>(
            itemHeight: null,
            menuMaxHeight: MediaQuery.sizeOf(context).height * .6,
            isExpanded: true,
            value: value ?? values.first,
            items: [
              for (final v in values)
                DropdownMenuItem(
                  value: v,
                  child: Text(names[v] ?? labels[v] ?? v),
                ),
            ],
            onChanged: (v) => action(v!),
          ),
        ),
      ],
    ),
  );
  Widget original(Map r) => btn(
    r['title'] ?? '閱讀原文',
    () => launchUrl(
      Uri.parse(
        'https://elix.cool/#/boards/${Uri.encodeComponent(widget.board)}/threads/${Uri.encodeComponent(r['post_id'])}',
      ),
    ),
  );
  void edit(String id, String key, String value) {
    if (key == 'sentiment' && !['like', 'dislike'].contains(value)) {
      setState(() {
        reader.remove(id);
        rows = [];
      });
      return;
    }
    final row = reader.putIfAbsent(
      id,
      () => {'sentiment': 'skip', 'confirmed_aspects': <String, String>{}},
    );
    if (key == 'sentiment') {
      row[key] = value;
    } else if (value == '') {
      row['confirmed_aspects'].remove(key);
    } else {
      row['confirmed_aspects'][key] = value;
    }
    row['at'] = DateTime.now().millisecondsSinceEpoch;
    setState(() {
      rows = [];
    });
  }

  void clearChoices(bool all) {
    if (all) {
      data.clear();
    } else {
      data.remove(domain);
    }
    query = '';
    target = '';
    only = false;
    load();
  }

  Future<void> publish() async {
    final body = {
      'domain': domain,
      'item_id': draft['item_id'] ?? items.first['item_id'],
      'sentiment': draft['sentiment'],
      'disclosure': draft['disclosure'] ?? 'unknown',
      'experienced': draft['experienced'] == true,
      'matching_opt_in': true,
      'confirmed_aspects': {
        for (final k in aspects)
          if ((draft[k] ?? '') != '') k: draft[k],
      },
    };
    final name = items.firstWhere(
      (i) => i['item_id'] == body['item_id'],
    )['name'];
    final lines = [
      '確認公開這篇心得的配對資料？',
      '${labels[domain]} · $name',
      "${body['experienced'] == true ? '親身體驗' : '非親身體驗'} · ${labels[body['sentiment']]}",
      "利益關係 · ${labels[body['disclosure']]}",
      for (final k in aspects)
        if ((draft[k] ?? '') != '') '${labels[k]} · ${labels[draft[k]]}',
      '這些資料會隨文章公開。你可以隨時撤銷配對授權並保留文章。',
    ];
    if (await confirm(lines.join('\n'), action: '確認公開') && mounted) {
      await send('PUT', body);
    }
  }

  @override
  Widget build(BuildContext context) {
    final term = query.trim().toLowerCase();
    final matches = items
        .where(
          (i) => [
            i['name'],
            ...i['aliases'],
          ].any((name) => name.toString().toLowerCase().contains(term)),
        )
        .toList();
    final names = <String, String>{
      for (final i in items) i['item_id']: i['name'],
    };
    final comparisons = enabled
        ? compareTaste(
                domain: domain,
                items: items,
                reader: reader,
                reviews: rows,
                target: target == '' ? null : target,
                owner: owner,
              )
              .where(
                (x) =>
                    (!only || follow.contains(x.author)) &&
                    (!['near', 'explore'].contains(mode) || x.kind == mode),
              )
              .toList()
        : <Comparison>[];
    final sorted = [...rows];
    if (mode == 'popular') {
      sorted.sort((a, b) => b['likes'].compareTo(a['likes']));
    }
    final rev = meta['review'];
    return Scaffold(
      appBar: AppBar(title: const Text('我的品味')),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: busy
                ? const Center(child: CircularProgressIndicator())
                : ListView(
                    padding: const EdgeInsets.all(18),
                    children: [
                      if (error != '') ...[
                        Semantics(liveRegion: true, child: Text(error)),
                        btn('重新讀取', load),
                      ],
                      if (meta.isNotEmpty) ...[
                        const Text(
                          '私人評價與關注只留這個畫面的記憶體。離開、登出後清除。利益關係是本人聲明，可能不完整。',
                        ),
                        pick('領域', widget.domains, domain, (v) {
                          domain = v;
                          only = false;
                          query = '';
                          target = '';
                          draft = {};
                          load();
                        }),
                        if (rev != null)
                          Text(
                            '本文 · ${labels[rev['domain']]} · ${labels[rev['sentiment']]} · ${labels[rev['disclosure']]} · ${rev['experienced'] ? '親身體驗' : '非親身體驗'}',
                          ),
                        if (owner == meta['author'])
                          ExpansionTile(
                            title: const Text('讓這篇心得參與品味配對'),
                            children: [
                              pick(
                                '對象',
                                names.keys.toList(),
                                draft['item_id'],
                                (v) => setState(() => draft['item_id'] = v),
                                names: names,
                              ),
                              CheckboxListTile(
                                title: const Text('親身體驗'),
                                value: draft['experienced'] == true,
                                onChanged: (v) =>
                                    setState(() => draft['experienced'] = v),
                              ),
                              pick(
                                '感受',
                                ['', 'like', 'dislike'],
                                draft['sentiment'],
                                (v) => setState(() => draft['sentiment'] = v),
                              ),
                              pick(
                                '利益關係',
                                [
                                  'unknown',
                                  'self',
                                  'independent',
                                  'gift',
                                  'paid',
                                  'related',
                                ],
                                draft['disclosure'],
                                (v) => setState(() => draft['disclosure'] = v),
                              ),
                              if (meta['model'] is Map)
                                _Assist(
                                  model: meta['model'],
                                  accept: (v) =>
                                      setState(() => draft[v.first] = v[1]),
                                ),
                              for (final k in aspects)
                                pick(
                                  labels[k]!,
                                  ['', 'like', 'dislike'],
                                  draft[k],
                                  (v) => setState(() => draft[k] = v),
                                ),
                              FilledButton(
                                onPressed:
                                    meta['paused'] == true ||
                                        items.isEmpty ||
                                        (draft['sentiment'] ?? '') == ''
                                    ? null
                                    : publish,
                                child: const Text('預覽公開欄位'),
                              ),
                              if ((draft['sentiment'] ?? '') == '')
                                const Text('請先選擇感受，再預覽公開內容。'),
                              if (rev != null)
                                btn('撤銷授權並保留文章', () async {
                                  if (await confirm(
                                    '心得將不再參與配對，原文章會保留。',
                                    action: '撤銷配對授權',
                                  )) {
                                    await send('DELETE', {});
                                  }
                                }),
                            ],
                          ),
                        if (rev != null || meta['audit'].isNotEmpty)
                          ExpansionTile(
                            title: const Text('檢舉、申訴與處置紀錄'),
                            children: [
                              for (final a in meta['audit'])
                                Text(
                                  '${DateTime.fromMillisecondsSinceEpoch(a['at'])} · ${labels[a['action']]} · ${labels[a['reason']]}',
                                ),
                              if (owner != null && rev != null) ...[
                                pick(
                                  '理由',
                                  [
                                    'disclosure',
                                    'duplicate',
                                    'experience',
                                    'correction',
                                  ],
                                  reason,
                                  (v) => setState(() => reason = v),
                                ),
                                Wrap(
                                  children: [
                                    for (final k in [
                                      'report',
                                      'hold',
                                      'appeal',
                                      'release',
                                    ])
                                      btn(
                                        labels[k]!,
                                        () => send('POST', {
                                          'action': k,
                                          'reason': reason,
                                        }, moderation: true),
                                      ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        if (meta['paused'] == true) ...[
                          const Text('配對暫停，仍可撤銷授權。'),
                          btn('全部清除', () async {
                            if (await confirm(
                                  '將清除所有領域的偏好與關注，清除後無法復原。',
                                  action: '全部清除',
                                ) &&
                                mounted) {
                              clearChoices(true);
                            }
                          }),
                        ] else
                          SwitchListTile(
                            title: const Text('啟用本機配對'),
                            subtitle: const Text('和同一位作者至少評過 5 項，才能比較品味。'),
                            value: enabled,
                            onChanged: (v) {
                              enabled = v;
                              mode = 'latest';
                              only = false;
                              load();
                            },
                          ),
                        pick(
                          '排序',
                          [
                            'latest',
                            'popular',
                            if (enabled) ...['near', 'explore'],
                          ],
                          mode,
                          (v) {
                            mode = v;
                            load();
                          },
                        ),
                        if (enabled) ...[
                          ExpansionTile(
                            title: const Text('補選或修正我的品味'),
                            children: [
                              TextField(
                                decoration: const InputDecoration(
                                  labelText: '搜尋名稱或分店',
                                ),
                                onChanged: (v) => setState(() => query = v),
                              ),
                              if (matches.isEmpty && term.isNotEmpty)
                                Semantics(
                                  liveRegion: true,
                                  child: const Text('找不到相符的項目，請換個名稱或清除搜尋。'),
                                ),
                              for (final i in matches) ...[
                                pick(
                                  i['name'],
                                  ['skip', 'like', 'dislike', 'none'],
                                  reader[i['item_id']]?['sentiment'],
                                  (v) => edit(i['item_id'], 'sentiment', v),
                                ),
                                if ([
                                  'like',
                                  'dislike',
                                ].contains(reader[i['item_id']]?['sentiment']))
                                  for (final k in aspects)
                                    pick(
                                      labels[k]!,
                                      ['', 'like', 'dislike'],
                                      reader[i['item_id']]?['confirmed_aspects'][k],
                                      (v) => edit(i['item_id'], k, v),
                                    ),
                              ],
                            ],
                          ),
                          FilledButton(
                            onPressed: load,
                            child: const Text('更新比較'),
                          ),
                          pick('排除推薦目標及同系列', ['', ...names.keys], target, (v) {
                            target = v;
                            load();
                          }, names: {'': '一般找人', ...names}),
                          Wrap(
                            children: [
                              btn(only ? '查看全部' : '只看本領域關注', () {
                                only = !only;
                                load();
                              }),
                              btn(
                                '匯出本機 JSON',
                                () => SharePlus.instance.share(
                                  ShareParams(
                                    text: jsonEncode(data),
                                    sharePositionOrigin: const Rect.fromLTWH(
                                      12,
                                      12,
                                      1,
                                      1,
                                    ),
                                  ),
                                ),
                              ),
                              for (final all in [false, true])
                                btn(all ? '全部清除' : '清除此領域', () async {
                                  if (await confirm(
                                        '將清除${all ? '所有領域' : labels[domain]}的偏好與關注，清除後無法復原。',
                                        action: all ? '全部清除' : '清除此領域',
                                      ) &&
                                      mounted) {
                                    clearChoices(all);
                                  }
                                }),
                            ],
                          ),
                          const Text(
                            '每品牌或系列只算一次，至少五項。七成同向列為相近，三成以下可探索。排除合作、未揭露和待複核心得。',
                          ),
                          if (comparisons.isEmpty)
                            const Text('尚無符合條件的比較，可補選或按最新查看。'),
                          for (final x in comparisons)
                            Card(
                              child: Column(
                                children: [
                                  Text(
                                    "${x.lead['handle']} · ${labels[x.lead['sentiment']]}",
                                  ),
                                  btn(
                                    '作者頁',
                                    () => launchUrl(
                                      Uri.parse(
                                        'https://elix.cool/#/profiles/${Uri.encodeComponent(x.author)}',
                                      ),
                                    ),
                                  ),
                                  original(x.lead),
                                  ExpansionTile(
                                    title: Text(
                                      "${x.lead['handle']} 的${labels[domain]}公開心得",
                                    ),
                                    children: [
                                      for (final v in rows.where(
                                        (v) => v['author'] == x.author,
                                      ))
                                        ListTile(
                                          title: original(v),
                                          subtitle: Text(
                                            labels[v['disclosure']] ?? '',
                                          ),
                                        ),
                                      btn('本領域隱藏作者', () {
                                        hidden.add(x.author);
                                        follow.remove(x.author);
                                        load();
                                      }),
                                    ],
                                  ),
                                  btn(
                                    follow.contains(x.author)
                                        ? '取消關注'
                                        : '只關注這位作者的${labels[domain]}',
                                    () {
                                      if (!follow.remove(x.author)) {
                                        follow.add(x.author);
                                      }
                                      load();
                                    },
                                  ),
                                  if (x.n < 5)
                                    const Text('共同經驗不足')
                                  else
                                    ExpansionTile(
                                      title: Text(
                                        '${x.n < 10 ? "初步比較 · " : ""}共同 ${x.n} 項，${x.m} 項同向，${x.n - x.m} 項異向',
                                      ),
                                      children: [
                                        for (final v in x.evidence) ...[
                                          Text(
                                            "${names[v['id']]} · 你${labels[reader[v['id']]!['sentiment']]}，對方${labels[v['r']['sentiment']]}",
                                          ),
                                          for (final k in v['reasons'].keys)
                                            Text(
                                              "${labels[k]} · ${v['reasons'][k] ? '相同' : '不同'}",
                                            ),
                                          original(v['r']),
                                        ],
                                      ],
                                    ),
                                ],
                              ),
                            ),
                        ],
                        Semantics(
                          header: true,
                          child: Text(
                            '全部公開心得',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        if (sorted.isEmpty && meta['paused'] != true)
                          const Text('目前沒有公開心得，試著切換領域。'),
                        for (final r in sorted)
                          ListTile(
                            title: original(r),
                            subtitle: Text(
                              "${r['handle']} · ${names[r['item_id']]} · ${labels[r['sentiment']]} · ${labels[r['disclosure']]}${r['pending'] == true ? ' · 複核中' : ''}",
                            ),
                          ),
                      ],
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _Assist extends StatefulWidget {
  const _Assist({required this.model, required this.accept});
  final Map model;
  final ValueChanged<List<String>> accept;
  @override
  State<_Assist> createState() => _AssistState();
}

class _AssistState extends State<_Assist> {
  String excerpt = '';
  List<List<String>>? suggestions;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      TextField(
        decoration: const InputDecoration(labelText: '貼上本人選取的原文，僅在裝置分析'),
        enableSuggestions: false,
        autocorrect: false,
        maxLength: 500,
        onChanged: (v) => setState(() {
          excerpt = v;
          suggestions = null;
        }),
      ),
      TextButton(
        onPressed: () => setState(() {
          try {
            suggestions = suggestTaste(excerpt, widget.model);
          } catch (_) {
            suggestions = [];
          }
        }),
        child: const Text('幫我整理這篇心得'),
      ),
      if (suggestions?.isEmpty == true) const Text('無法確定，請手動選擇'),
      for (final v in suggestions ?? <List<String>>[])
        Column(
          children: [
            Text('「${v[2]}」 · ${labels[v.first]} · ${labels[v[1]]}'),
            Wrap(
              children: [
                for (final use in [true, false])
                  TextButton(
                    onPressed: () {
                      if (use) {
                        widget.accept(v);
                      }
                      setState(() => suggestions!.remove(v));
                    },
                    child: Text(use ? '採用' : '略過建議'),
                  ),
              ],
            ),
          ],
        ),
    ],
  );
}
