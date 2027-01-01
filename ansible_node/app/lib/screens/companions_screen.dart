import 'dart:async';

import 'package:flutter/material.dart';

import '../services/v3_thin_client_service.dart';

const _domains = {'food': '美食聚餐', 'film': '電影同好會'};
const _notice = '看板公開顯示帳號和參加意願。只有主辦人確認後才成行。請勿留下聯絡方式或精確位置。品味與社群見證都不保證見面安全。';

class CompanionsScreen extends StatefulWidget {
  const CompanionsScreen({
    super.key,
    required this.service,
    required this.board,
    required this.post,
  });
  final V3ThinClientService service;
  final String board, post;
  @override
  State<CompanionsScreen> createState() => _CompanionsState();
}

class _CompanionsState extends State<CompanionsScreen>
    with WidgetsBindingObserver {
  V3ThinClientService get service => widget.service;
  String? owner;
  int sequence = 0;
  Timer? expiry;
  Map<String, dynamic>? data;
  String domain = 'food', area = '北部', period = '上午', day = '', message = '';
  final hidden = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    owner = service.account?.did;
    service.addListener(changed);
    load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    service.removeListener(changed);
    expiry?.cancel();
    super.dispose();
  }

  void changed() {
    if (owner != service.account?.did) {
      owner = service.account?.did;
      hidden.clear();
      domain = 'food';
      area = '北部';
      period = '上午';
      day = '';
      load();
    } else {
      setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      load();
    }
    if (state == AppLifecycleState.paused) {
      sequence++;
      expiry?.cancel();
      setState(() => data = null);
    }
  }

  Future<void> load([Map<String, dynamic>? body]) async {
    final seq = ++sequence;
    expiry?.cancel();
    setState(() {
      data = null;
      message = '';
    });
    try {
      if (body != null) {
        await service.relayClient.companions(
          widget.board,
          widget.post,
          token: service.session!.sessionToken,
          body: body,
        );
        if (!mounted || sequence != seq) return;
      }
      final next = await service.relayClient.companions(
        widget.board,
        widget.post,
      );
      if (!mounted || sequence != seq) return;
      if (next['event'] != null) {
        final seconds = (next['event']['until'] as int) - (next['now'] as int);
        if (seconds <= 0) {
          next['event'] = null;
        } else {
          expiry = Timer(Duration(seconds: seconds), () => load());
        }
      }
      setState(() {
        data = next;
        if (body?['action'] == 'report') message = '已送交板主審查';
      });
    } catch (_) {
      if (mounted && seq == sequence) {
        setState(() => message = '活動已更新或無法操作，請確認登入、日期及看板權限，再重新讀取。');
      }
    }
  }

  Widget action(
    String key,
    String label,
    String detail, [
    Map<String, dynamic> fields = const {},
  ]) {
    final seq = sequence;
    return OutlinedButton(
      onPressed: () async {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            scrollable: true,
            title: Text(label),
            content: Text('$detail\n${key == "report" ? "僅交由板主審查" : _notice}'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('返回'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('確認'),
              ),
            ],
          ),
        );
        if (ok != true ||
            !mounted ||
            seq != sequence ||
            owner == null ||
            owner != service.account?.did) {
          return;
        }
        await load({
          'revision': data!['revision'],
          'version': data!['version'],
          'action': key,
          'consent': true,
          ...fields,
        });
      },
      child: Text(label),
    );
  }

  Widget pick(
    String label,
    List<String> options,
    String value,
    ValueChanged<String> change,
  ) => DropdownButtonFormField<String>(
    decoration: InputDecoration(labelText: label),
    initialValue: value,
    items: [
      for (final v in options)
        DropdownMenuItem(value: v, child: Text(_domains[v] ?? v)),
    ],
    onChanged: (v) => setState(() => change(v!)),
  );

  bool blocked(String id) => hidden.contains(id) || service.isAuthorBlocked(id);
  List<Widget> content(Map<String, dynamic> current) {
    final author = current['author'] as String;
    final host = owner == author;
    final paused = current['paused'] == true;
    final event = current['event'];
    if (event == null) {
      if (paused || !host) return [Text(paused ? '暫停招募' : '目前沒有邀約。')];
      return [
        pick('活動', _domains.keys.toList(), domain, (v) => domain = v),
        pick('地區', ['北部', '中部', '南部', '東部', '離島'], area, (v) => area = v),
        ListTile(
          title: Text(day.isEmpty ? '選擇日期（台灣時間）' : day),
          trailing: const Icon(Icons.calendar_month),
          onTap: () async {
            final seq = sequence;
            final now = DateTime.now().toUtc().add(const Duration(hours: 8));
            final date = await showDatePicker(
              context: context,
              firstDate: now,
              lastDate: now.add(const Duration(days: 90)),
            );
            if (date != null && mounted && seq == sequence) {
              setState(() => day = date.toIso8601String().split('T').first);
            }
          },
        ),
        pick('時段', ['上午', '下午', '晚上'], period, (v) => period = v),
        if (day.isNotEmpty)
          action(
            'invite',
            '預覽並公開邀約',
            '${_domains[domain]} · $area · $day · $period',
            {'domain': domain, 'area': area, 'day': day, 'period': period},
          ),
      ];
    }
    final description =
        "${_domains[event['domain']]} · ${event['day']} · ${event['period']} · ${event['area']}（台灣時間）";
    final members = event['members'] as Map<String, dynamic>;
    return [
      if (paused) const Text('暫停招募，仍可退出或取消。'),
      if (members.containsKey(owner)) action('leave', '退出活動', description),
      if (host) action('cancel', '取消活動', description),
      if (blocked(author))
        const Text('已隱藏主辦人')
      else ...[
        Text(description, style: Theme.of(context).textTheme.titleMedium),
        if (owner == null) const Text('登入後可表達意願。'),
        if (owner != null && !host && !paused && !members.containsKey(owner))
          action('join', '公開表達參加意願', description),
        for (final entry in members.entries)
          if (!blocked(entry.key)) ...[
            Text(
              "${entry.value['handle']} · ${entry.value['confirmed'] == true ? '雙方已確認' : '等待主辦人確認'}",
            ),
            if (host && !paused && entry.value['confirmed'] == false)
              action(
                'confirm',
                '確認參加',
                "${entry.value['handle']} · $description",
                {'target': entry.key},
              ),
            if (host)
              action('remove', '移除並封鎖本場參與者', entry.value['handle'], {
                'target': entry.key,
              }),
            if (entry.key != owner)
              TextButton(
                onPressed: () => setState(() => hidden.add(entry.key)),
                child: const Text('此頁隱藏參與者'),
              ),
          ],
        if (owner != null) action('report', '檢舉活動騷擾', description),
        if (!host)
          TextButton(
            onPressed: () => setState(() => hidden.add(author)),
            child: const Text('此頁隱藏主辦人'),
          ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('公開找伴'),
      actions: [
        IconButton(
          onPressed: () => load(),
          tooltip: '更新活動',
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(_notice),
          const SizedBox(height: 16),
          if (message.isNotEmpty) Text(message),
          if (data != null)
            ...content(data!)
          else if (message.isEmpty)
            const LinearProgressIndicator(),
        ],
      ),
    ),
  );
}
