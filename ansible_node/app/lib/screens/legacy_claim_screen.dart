import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/canonical_identity_store.dart';
import '../services/legacy_claim.dart';
import '../services/v3_relay_client.dart';
import '../services/v3_thin_client_service.dart';

class LegacyClaimScreen extends StatefulWidget {
  const LegacyClaimScreen({
    super.key,
    required this.service,
    required this.owner,
    this.store = const SecureCanonicalIdentityStore(),
    this.flow,
  });
  final V3ThinClientService service;
  final String owner;
  final CanonicalIdentityStore store;
  final LegacyClaim? flow;
  @override
  State<LegacyClaimScreen> createState() => _LegacyClaimScreenState();
}

class _LegacyClaimScreenState extends State<LegacyClaimScreen> {
  late final flow = widget.flow ?? LegacyClaim(widget.service, widget.owner);
  CanonicalIdentity? source;
  Map<String, dynamic>? preview;
  bool busy = true, done = false;
  String? error;
  @override
  void dispose() {
    flow.close();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final identity = await widget.store.load();
      if (!mounted || !flow.current) return;
      if (identity != null && identity.did != widget.owner) {
        source = identity;
        done = await widget.service.hasLegacyClaim(widget.owner, identity.did);
      }
    } catch (_) {
      error = 'unavailable';
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _run() async {
    if (busy || !flow.current || source == null) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = preview == null
          ? await flow.preview(source!)
          : await flow.confirm(source!, preview!);
      done = result['step'] == 'complete';
      preview = done ? null : result;
    } catch (e) {
      preview = null;
      error = e is V3RelayException ? e.error : 'failed';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    String copy(String zh, String en) => context.uiCopy(zh: zh, en: en);
    return Scaffold(
      appBar: AppBar(title: Text(copy('認領 V2 帳號', 'Claim a V2 account'))),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: widget.service,
          builder: (context, _) {
            if (!flow.current) {
              return Center(
                child: Text(
                  copy('帳號已切換，請重新開啟。', 'Account changed. Reopen this page.'),
                ),
              );
            }
            final account = widget.service.account!;
            final p = preview;
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  copy(
                    '目前的 V3 帳號 · 伺服器代管',
                    'Current V3 account · Hosted custody',
                  ),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                SelectableText('@${account.handle}\n${widget.owner}'),
                const SizedBox(height: 20),
                if (source != null) ...[
                  Text(
                    copy(
                      '原裝置的 V2 帳號 · 金鑰由你保管',
                      'V2 account · You hold the key',
                    ),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  SelectableText('@${source!.handle}\n${source!.did}'),
                  const SizedBox(height: 20),
                ],
                if (busy)
                  const LinearProgressIndicator()
                else if (done)
                  Text(
                    copy(
                      '已完成連結。私人追蹤仍保密，原金鑰留在此裝置。',
                      'Account linked. Private follows stay private. Your original key remains on this device.',
                    ),
                  )
                else if (source == null)
                  Text(
                    copy(
                      '找不到舊身分。請在保有 V2 金鑰的原裝置開啟，或先復原舊身分。',
                      'Open this on the device holding your V2 key, or recover the old identity first.',
                    ),
                  )
                else ...[
                  Text(
                    copy(
                      '兩個帳號將公開連結。由 V3 代簽符合資格的公開貼文、留言和反應，延續追蹤。私人追蹤不公開、不通知。金鑰、登入權限、驗證資格與裝置內私人資料不移轉。',
                      'Your accounts will be publicly linked. V3 will sign eligible public content and reactions and carry over follows. Private follows remain silent and private. Keys, logins, verification and local private data stay separate.',
                    ),
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(switch (error) {
                        'claim_conflict' ||
                        'source_not_active' ||
                        'invalid_source_proof' => copy(
                          '無法驗證原帳號或已有其他連結。請核對原裝置與金鑰。',
                          'Check the original device and key. The account may already be linked or locked.',
                        ),
                        'expired_or_replayed' || 'snapshot_changed' => copy(
                          '預覽已過期或資料已變更，請重新預覽。',
                          'Preview expired or data changed. Preview again.',
                        ),
                        'integrity_required' || 'claim_not_available' => copy(
                          '請在可驗證的原裝置登入後再試。',
                          'Sign in on a supported original device and try again.',
                        ),
                        _ => copy(
                          '無法確認結果。請重新開啟查看狀態或再試一次。',
                          'Unable to confirm. Reopen to check status or retry.',
                        ),
                      }),
                    ),
                  if (p != null) ...[
                    const Divider(height: 32),
                    Text(
                      copy(
                        '公開內容與反應 ${p['publications']} 筆，追蹤異動 ${p['outgoing_follows']} 筆，略過 ${p['skipped']} 筆。',
                        '${p['publications']} publications and reactions, ${p['outgoing_follows']} follow changes, ${p['skipped']} skipped.',
                      ),
                    ),
                    Text(
                      copy(
                        '確認後無法自行復原。請再次核對兩個帳號。',
                        'Check both accounts. You cannot undo this link yourself.',
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  FilledButton(
                    onPressed: _run,
                    child: Text(
                      p == null
                          ? copy('用舊金鑰簽署並預覽', 'Sign to preview')
                          : copy('確認連結並移轉', 'Confirm and link accounts'),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(copy('取消', 'Cancel')),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
