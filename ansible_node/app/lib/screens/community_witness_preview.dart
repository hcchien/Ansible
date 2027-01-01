import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../l10n/trust_copy.dart';

import '../l10n/app_l10n.dart';

// Isolated walkthrough. No account, network, analytics or persistent storage.
class CommunityWitnessPreview extends StatefulWidget {
  const CommunityWitnessPreview({super.key, this.clock = DateTime.now});
  final DateTime Function() clock;
  @override
  State<CommunityWitnessPreview> createState() => _WitnessPreviewState();
}

class _WitnessPreviewState extends State<CommunityWitnessPreview>
    with WidgetsBindingObserver {
  final _random = Random.secure();
  String? challenge, code, receipt;
  String notice = '';
  DateTime? expiry, deadline;
  int count = 0, remaining = 0;
  bool show = false, accepted = false, confirmed = false, scanned = false;
  late Timer timer;
  String token() =>
      base64UrlEncode(List<int>.generate(32, (_) => _random.nextInt(256)))
          .replaceAll('=', '');
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (deadline != null && !widget.clock().isBefore(deadline!)) {
        reset('申請已逾 24 小時，預留已解除。');
        return;
      }
      if (expiry != null) {
        setState(() {
          remaining = max(
            0,
            (expiry!.difference(widget.clock()).inMilliseconds / 1000).ceil(),
          );
          if (remaining == 0) {
            clearChallenge();
            notice = '核對逾時。請重新產生 QR。';
          }
        });
      }
    });
  }

  @override
  void dispose() {
    timer.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      setState(() {
        clearChallenge();
        notice = '回到前景後請重新產生 QR。';
      });
    }
  }

  void clearChallenge() {
    challenge = null;
    code = null;
    expiry = null;
    scanned = false;
    accepted = false;
    confirmed = false;
  }

  void reset(String reason) => setState(() {
    clearChallenge();
    count = 0;
    deadline = null;
    receipt = null;
    show = false;
    notice = reason;
  });
  void refresh() => setState(() {
    clearChallenge();
    deadline ??= widget.clock().add(const Duration(hours: 24));
    challenge = token();
    code = _random.nextInt(1000000).toString().padLeft(6, '0');
    expiry = widget.clock().add(const Duration(seconds: 120));
    remaining = 120;
    notice = '只含本次隨機挑戰。換碼後舊碼立即失效。';
  });
  void scan(String? data) {
    if (!mounted) return;
    setState(() {
      if (data == null ||
          challenge == null ||
          data != challenge ||
          !widget.clock().isBefore(expiry!)) {
        notice = '無法完成，請重試或重新產生 QR。';
        return;
      }
      scanned = true;
      notice = '比對兩邊的確認碼。掃描不扣名額，也無法證明雙方在同一地點。';
    });
  }

  Future<void> camera() async {
    bool done = false;
    final data = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          appBar: AppBar(title: const Text('掃描測試 QR')),
          body: MobileScanner(
            onDetect: (event) {
              if (done || event.barcodes.isEmpty) return;
              done = true;
              Navigator.pop(ctx, event.barcodes.first.rawValue);
            },
          ),
        ),
      ),
    );
    scan(data);
  }

  Widget button(String text, VoidCallback? action) =>
      OutlinedButton(onPressed: action, child: Text(text));
  Future<void> confirmExit(String action, String result) async {
    final previous = receipt;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text('$action？'),
        content: Text(
          count == 2
              ? '這筆社群見證會立即失效，兩位見證人的名額與申請裝置將進入 30 天冷卻期。這是模擬操作。'
              : '這次申請會結束，已預留的名額會釋放。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('返回'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: Text('確認$action'),
          ),
        ],
      ),
    );
    if (mounted && ok == true && previous == receipt) reset(result);
  }

  void complete() {
    if (!confirmed ||
        !accepted ||
        !scanned ||
        expiry == null ||
        !widget.clock().isBefore(expiry!)) {
      return;
    }
    setState(() {
      clearChallenge();
      count++;
      receipt = token();
      notice = '已模擬雙方確認。';
      if (count == 2) {
        deadline = null;
        notice = '資格有效 180 天，預設隱藏。';
      }
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('社群見證 · 合成演練')),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '只模擬合成帳號，不會核發正式資格。',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                Text(
                  trustCopy(context, 'u1.C.explain') +
                      context.uiCopy(
                        zh: '兩位見證人看不到彼此。',
                        en: ' The two witnesses cannot see each other.',
                      ),
                ),
                const Text(
                  '一台手機只能有一筆申請或資格。申請限 24 小時，資格限 180 天。可隨時取消或撤回，成案後撤銷將冷卻 30 天。',
                ),
                const SizedBox(height: 16),
                Semantics(
                  liveRegion: true,
                  header: true,
                  child: Text(
                    '申請進度 $count/2',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                ),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                  value: count / 2,
                  semanticsLabel: '共 2 位見證人，已完成 $count 位',
                ),
                const SizedBox(height: 12),
                Semantics(liveRegion: true, child: Text(notice)),
                if (count < 2) ...[
                  if (challenge == null)
                    FilledButton(
                      onPressed: refresh,
                      child: Text(deadline == null ? '了解並同意，開始模擬' : '產生新 QR'),
                    ),
                  if (challenge != null) ...[
                    Center(
                      child: Semantics(
                        label: '一次性見證 QR，剩餘 $remaining 秒',
                        child: QrImageView(
                          data: challenge!,
                          size: 216,
                          backgroundColor: Colors.white,
                        ),
                      ),
                    ),
                    const Text('請與見證人核對以下六位數字', textAlign: TextAlign.center),
                    Semantics(
                      label: '確認碼 ${code?.split('').join(' ')}',
                      excludeSemantics: true,
                      child: Text(
                        code!,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(
                              letterSpacing: 3,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                    Text('剩餘 $remaining 秒', textAlign: TextAlign.center),
                    button('刷新 QR', refresh),
                    if (!scanned) ...[
                      button('以相機核對測試碼', camera),
                      button('模擬另一支手機掃描', () => scan(challenge)),
                    ] else ...[
                      const Divider(),
                      Text('模擬見證端 · @demo · 確認碼 $code'),
                      const Text('本次占用 1 席，合計最多 10 席。撤回將終止整筆資格，不會告知對方由誰撤回。'),
                      CheckboxListTile(
                        value: confirmed,
                        title: const Text('申請人已確認雙端代碼一致'),
                        onChanged: (v) => setState(() => confirmed = v == true),
                      ),
                      CheckboxListTile(
                        value: accepted,
                        title: const Text('我在現實中認識申請人，相信對方為獨立真人，未收取報酬'),
                        onChanged: (v) => setState(() => accepted = v == true),
                      ),
                      button(
                        '模擬重新授權與簽署',
                        accepted && confirmed ? complete : null,
                      ),
                      button('拒絕', () {
                        setState(() {
                          clearChallenge();
                          notice = '未成立，沒有新增占用名額。';
                        });
                      }),
                    ],
                  ],
                  if (deadline != null)
                    button('取消申請', () => confirmExit('取消申請', '已取消。')),
                ] else ...[
                  SwitchListTile(
                    value: show,
                    onChanged: (v) => setState(() => show = v),
                    title: const Text('公開社群見證'),
                  ),
                  if (show) const Chip(label: Text('社群見證')),
                  button(
                    '撤銷資格',
                    () => confirmExit('撤銷資格', '已模擬撤銷。正式環境須冷卻 30 天。'),
                  ),
                ],
                if (receipt != null)
                  ExpansionTile(
                    title: const Text('模擬見證人本人 · 私人收據'),
                    children: [
                      const Text('本人使用 1 / 10 席。只有本人可撤回。'),
                      Text(receipt!),
                      button('撤回本次見證', () => confirmExit('撤回本次見證', '已模擬撤回。')),
                    ],
                  ),
                const ExpansionTile(
                  title: Text('共用裝置、換機與申訴'),
                  children: [
                    Text(
                      '若無法確認裝置，請維持原帳號使用或申請複核。不需提供前手資料。換機需原機授權、新機檢查與重新登入。遺失時先停用資格，無法確認控制權需重新見證。此演練不受理真實申訴。',
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
