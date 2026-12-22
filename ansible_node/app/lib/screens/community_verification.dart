import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../config/app_environment.dart';
import '../services/community_client.dart';
import '../services/v3_session_store.dart';

/// Always query the isolated issuer. A local copy is never evidence of validity.
class CommunityVerification extends StatefulWidget {
  const CommunityVerification({
    super.key,
    required this.client,
    required this.witness,
    required this.account,
    required this.current,
    this.store = const FlutterSecureV3Store(),
    this.connectivity,
  });
  final CommunityClient client;
  final bool witness;
  final Listenable account;
  final bool Function() current;
  final V3SecureKeyValueStore store;
  final Stream<List<ConnectivityResult>>? connectivity;
  @override
  State<CommunityVerification> createState() => _VerificationState();
}

class _VerificationState extends State<CommunityVerification>
    with WidgetsBindingObserver {
  CommunityClient get client => widget.client;
  WitnessResult? data;
  String? scanned, message;
  bool busy = false, foreground = true, online = true, ended = false;
  int generation = 0;
  int? checkedAt;
  bool scanning = false;
  Timer? timeout;
  StreamSubscription<List<ConnectivityResult>>? network;
  String get storageKey =>
      'elix_cv_v1_${base64Url.encode(utf8.encode(jsonEncode([client.issuer.origin, client.issuerDid, client.did])))}';
  bool get current =>
      mounted && !ended && widget.current() && foreground && online;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.account.addListener(accountChanged);
    network = (widget.connectivity ?? Connectivity().onConnectivityChanged)
        .listen((modes) {
          final connected = modes.any((m) => m != ConnectivityResult.none);
          if (connected == online || !mounted) return;
          online = connected;
          clear();
          if (current) run(client.me);
        });
    run(client.me);
  }

  void accountChanged() {
    if (widget.current() || ended) return;
    ended = true;
    client.invalidate();
    clear();
  }

  void clear() {
    timeout?.cancel();
    generation++;
    if (mounted) {
      setState(() {
        data = null;
        scanned = null;
        message = null;
        busy = false;
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Face ID and camera permission prompts briefly interrupt the app.
    // A real background transition still clears the pending operation.
    if ((busy || scanning) &&
        foreground &&
        (state == AppLifecycleState.inactive ||
            state == AppLifecycleState.resumed)) {
      return;
    }
    foreground = state == AppLifecycleState.resumed;
    clear();
    if (current) run(client.me);
  }

  @override
  void dispose() {
    generation++;
    widget.account.removeListener(accountChanged);
    WidgetsBinding.instance.removeObserver(this);
    network?.cancel();
    timeout?.cancel();
    client.invalidate();
    super.dispose();
  }

  Future<void> run(
    Future<WitnessResult> Function() action, {
    String? scan,
  }) async {
    if (!current || busy) return;
    clear();
    final id = generation;
    setState(() => busy = true);
    try {
      final result = await action();
      if (!current || id != generation) return;
      final phase = result['phase'];
      if (phase != null) {
        try {
          if (phase == 'active') {
            await widget.store.write(
              storageKey,
              jsonEncode(result['credential']),
            );
          } else {
            await widget.store.delete(storageKey);
          }
        } catch (_) {
          if (current && id == generation) message = '無法更新本機安全儲存區，請稍後重新確認。';
        }
      }
      if (!current || id != generation) return;
      final until = result['challenge_until'] ?? result['until'];
      if (until is int) {
        final delay = DateTime.fromMillisecondsSinceEpoch(until * 1000)
            .difference(DateTime.now());
        if (delay <= Duration.zero) throw StateError('expired');
        timeout = Timer(delay, () {
          if (mounted && id == generation) clear();
        });
      }
      setState(() {
        checkedAt = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        data = result;
        scanned = scan;
      });
    } catch (error) {
      if (current && id == generation) {
        setState(
          () => message =
              error is StateError && error.message == 'community_unavailable'
              ? '社群見證服務尚未開放或暫時停用，目前無法確認憑證狀態。'
              : switch (error is StateError ? error.message : '') {
                  'challenge_expired' => 'QR 已失效，請申請人重新產生後再掃描。',
                  'device_unavailable' => '這支手機已占用或無法驗證。申請人和兩位見證人須各用一支手機。',
                  'cooldown' => '仍在冷卻期，請重新整理查看截止時間。',
                  _ => '暫時無法確認，請重新整理後再試。',
                },
        );
      }
    } finally {
      if (mounted && id == generation) setState(() => busy = false);
    }
  }

  Future<void> camera() async {
    final id = generation;
    var done = false;
    scanning = true;
    final token = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: const Text('掃描見證 QR')),
          body: MobileScanner(
            onDetect: (capture) {
              if (done || capture.barcodes.isEmpty) return;
              final value = capture.barcodes.first.rawValue;
              if (value == null ||
                  !RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(value)) {
                return;
              }
              done = true;
              Navigator.pop(ctx, value);
            },
          ),
        ),
      ),
    );
    scanning = false;
    if (current && token != null && id == generation) {
      await run(() => client.scan(token), scan: token);
    }
  }

  Future<void> ask(
    String title,
    String explanation,
    Future<WitnessResult> Function() action,
  ) async {
    final id = generation;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(explanation),
        scrollable: true,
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
    if (ok == true && current && id == generation) await run(action);
  }

  Widget button(String text, VoidCallback tap) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: OutlinedButton(onPressed: tap, child: Text(text)),
  );
  String date(int seconds) =>
      DateTime.fromMillisecondsSinceEpoch(seconds * 1000)
          .toString()
          .split('.')
          .first;

  @override
  Widget build(BuildContext context) {
    final r = current ? data : null;
    final phase = r?['phase'], version = r?['version'], vc = r?['credential'];
    final token = scanned ?? r?['challenge'];
    const pilot = bool.fromEnvironment('ELIX_CV_PASSPORT_PILOT');
    const warning = '資格會立即失效，名額與申請裝置將冷卻 30 天。';
    return Scaffold(
      appBar: AppBar(title: const Text('我的驗證')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            if (AppEnvironment.name == AppEnvironmentName.staging)
              const Text('開發環境 · 此處的操作與憑證只在開發站有效。'),
            Text('社群見證', style: Theme.of(context).textTheme.titleLarge),
            const Text('兩位有效 Lv.2 使用者確認後自動簽發。社群見證不保證唯一真人，不改變等級、權限或排序。'),
            if (pilot)
              Text(
                widget.witness
                    ? '限有效的 NFC 護照驗證。若舊驗證無法確認真人憑證，請返回個人頁點「重新驗證護照 NFC」。請用另一支手機掃描申請人的 QR，雙方核對後各自確認。三人須使用三支不同的手機，換帳號也不能重複見證。'
                    : '請在 24 小時內邀請兩位已通過 NFC 護照驗證的朋友，各自用不同手機掃描不同的 QR。憑證最長有效 180 天，任一人撤回即失效。',
              ),
            if (!current) const Text('無法確認目前的帳號或連線。'),
            if (busy) const LinearProgressIndicator(),
            if (message != null) Text(message!),
            if (phase == 'active') ...[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '社群見證憑證 · 簽章已驗證',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text('簽發者\n${vc['issuer']}'),
                      Text('簽發時間\n${date(vc['valid_from'])}'),
                      Text('最晚到期日\n${date(vc['valid_until'])}'),
                      Text('上次線上確認\n${date(checkedAt!)}'),
                      const Text('任一人撤回見證或真人憑證遭撤銷，社群見證立即失效。社群見證到期後須重新申請。'),
                    ],
                  ),
                ),
              ),
              if (!pilot)
                SwitchListTile(
                  title: const Text('公開社群見證徽章'),
                  subtitle: const Text('只展示徽章，不公開憑證或見證關係。'),
                  value: r!['public'] == true,
                  onChanged: (value) =>
                      run(() => client.visibility(version, value)),
                ),
              button(
                '遺失裝置，停用憑證',
                () => ask('停用憑證？', warning, () => client.lost(version)),
              ),
            ],
            if (phase == 'review') const Text('複核中，暫停採計。見證人的真人憑證到期後有 7 天可續驗，逾期社群見證即失效。'),
            if (phase == 'active' || phase == 'review')
              button(
                '撤銷資格',
                () => ask('撤銷社群見證？', warning, () => client.revoke(version)),
              ),
            if (phase == 'cooldown') Text('資格已失效，冷卻至 ${date(r!['until'])}。'),
            if (phase == 'none' && !widget.witness)
              button(
                '申請社群見證',
                () => ask(
                  '開始申請？',
                  pilot
                      ? '申請會占用這支 iPhone，並以 Apple DeviceCheck 標記裝置。重裝 App 不會清除標記。憑證僅自己可見。'
                      : '請在 24 小時內分別請兩位認識你的見證人掃碼。完成後預設僅自己可見。',
                  () => client.apply(accept: true),
                ),
              ),
            if (phase == 'pending') ...[
              Text('見證進度 ${r!['progress']}/2 · 截止 ${date(r['until'])}'),
              if (token != null && r['scanned'] != true) ...[
                Center(
                  child: QrImageView(
                    data: token,
                    size: 208,
                    backgroundColor: Colors.white,
                    semanticsLabel: '單次見證 QR',
                  ),
                ),
                Text('對方掃描後請重新整理，並核對確認碼 ${r['code']}。'),
              ],
              button(
                token == null ? '產生 QR' : '更換 QR',
                () => run(() => client.challenge(r['application'], version)),
              ),
              button(
                '取消申請',
                () => ask(
                  '取消申請？',
                  '已預留的名額將釋放。',
                  () => client.cancel(r['application'], version),
                ),
              ),
            ],
            if (widget.witness && phase != null) ...[
              Text('使用名額 ${r!['used']}/10'),
              button('掃描見證 QR', camera),
            ],
            if (scanned != null || r?['scanned'] == true) ...[
              if (scanned != null) Text('申請人 @${r!['handle']}'),
              Text('請雙方核對確認碼 ${r!['code']}'),
              button(
                '確認見證',
                () => ask(
                  '確認碼相同？',
                  scanned == null
                      ? '我同意接受本次見證。'
                      : '我在現實中認識此人，相信對方是獨立真人，且未收取報酬。',
                  () => client.confirm(token, r['code'], version, accept: true),
                ),
              ),
              button(
                '拒絕',
                () => run(
                  () =>
                      client.confirm(token, r['code'], version, accept: false),
                ),
              ),
            ],
            for (final receipt in (r?['receipts'] as List? ?? const []).indexed)
              button(
                '撤回見證 · 私人收據 ${receipt.$2.toString().substring(0, 8)}',
                () =>
                    ask('撤回這筆見證？', warning, () => client.withdraw(receipt.$2)),
              ),
            if (current && !busy) button('重新整理', () => run(client.me)),
          ],
        ),
      ),
    );
  }
}
