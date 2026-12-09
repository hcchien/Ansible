import 'dart:convert';

import 'package:ansible_store/ansible_store.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/credential_payload_codec.dart';
import '../services/user_presence_verifier.dart';
import '../theme/ansible_design.dart';
import '../widgets/ansible_screen_chrome.dart';

class TwdiwCredentialDetailScreen extends StatefulWidget {
  const TwdiwCredentialDetailScreen({
    super.key,
    required this.credential,
    required this.repository,
    this.payloadCodec = const SecureCredentialPayloadCodec(),
    this.reader,
    this.userPresenceVerifier,
  });

  final WalletCredential credential;
  final WalletRepository repository;
  final SecureCredentialPayloadCodec payloadCodec;
  final TwdiwCredentialReader? reader;
  final UserPresenceVerifier? userPresenceVerifier;

  @override
  State<TwdiwCredentialDetailScreen> createState() =>
      _TwdiwCredentialDetailScreenState();
}

class _TwdiwCredentialDetailScreenState
    extends State<TwdiwCredentialDetailScreen> {
  late final Future<TwdiwCredential> _credential = _load();
  bool _revealed = false;
  bool _authenticating = false;

  Future<TwdiwCredential> _load() async {
    final encoded = await widget.repository.getEncryptedPayload(
      widget.credential.credentialId,
    );
    if (encoded == null) throw StateError('Credential payload is unavailable.');
    final payload = await widget.payloadCodec.decode(encoded);
    if (payload['format'] != 'twdiw_vcdm_sd_jwt_v1' ||
        payload['compact'] is! String) {
      throw const FormatException('Credential payload format is unsupported.');
    }
    final reader =
        widget.reader ??
        TwdiwCredentialReader(
          verifier: PlatformP256CredentialSignatureVerifier(),
        );
    return reader.read(payload['compact'] as String, enforceValidity: false);
  }

  Future<void> _reveal() async {
    if (_authenticating) return;
    setState(() => _authenticating = true);
    final accepted =
        await (widget.userPresenceVerifier ?? LocalDeviceUserPresenceVerifier())
            .verify(
              reason: context.uiCopy(
                zh: '驗證後顯示政府憑證中的個人資料',
                en: 'Authenticate to reveal personal data in this credential',
              ),
            );
    if (!mounted) return;
    setState(() {
      _authenticating = false;
      if (accepted) _revealed = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnsibleScreenScaffold(
      title: context.uiCopy(zh: '政府憑證', en: 'Government credential'),
      leadingLabel: context.uiCopy(zh: '← 皮夾', en: '← Wallet'),
      child: FutureBuilder<TwdiwCredential>(
        future: _credential,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError || snapshot.data == null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Text(
                  context.uiCopy(
                    zh: '無法在本機重新驗證這張憑證。完整內容沒有傳送到任何服務。',
                    en: 'This credential could not be reverified locally. Its contents were not sent to any service.',
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          final credential = snapshot.data!;
          return ListView(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 32),
            children: [
              Row(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: AnsibleDesign.ochre.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.account_balance_outlined,
                      color: AnsibleDesign.ochre,
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.credential.displayName,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          _statusLabel(context, widget.credential.status),
                          style: const TextStyle(color: AnsibleDesign.ochre),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _Panel(
                title: context.uiCopy(zh: '驗證資訊', en: 'Verification'),
                children: [
                  _Row(
                    label: context.uiCopy(zh: '本機簽章', en: 'Local signature'),
                    value: context.uiCopy(
                      zh: 'ES256 與 SD-JWT disclosure 已通過',
                      en: 'ES256 and SD-JWT disclosures verified',
                    ),
                  ),
                  _Row(
                    label: context.uiCopy(zh: '撤銷狀態', en: 'Revocation'),
                    value: _statusLabel(context, widget.credential.status),
                  ),
                  _Row(
                    label: context.uiCopy(zh: '發行者', en: 'Issuer'),
                    value: _short(credential.issuerDid),
                  ),
                  _Row(
                    label: context.uiCopy(zh: '有效期間', en: 'Validity'),
                    value:
                        '${_date(credential.notBefore)} — ${_date(credential.expiresAt)}',
                  ),
                ],
              ),
              const SizedBox(height: 14),
              _Panel(
                title: context.uiCopy(zh: '選擇性揭露欄位', en: 'Disclosed claims'),
                children: [
                  for (final disclosure in credential.disclosures)
                    _Row(
                      label: disclosure.name,
                      value: _revealed
                          ? _claimValue(disclosure.value)
                          : '••••••••',
                    ),
                  const SizedBox(height: 4),
                  if (!_revealed)
                    FilledButton.icon(
                      key: const Key('twdiw_reveal_claims'),
                      onPressed: _authenticating ? null : _reveal,
                      icon: const Icon(Icons.fingerprint),
                      label: Text(
                        context.uiCopy(
                          zh: _authenticating ? '驗證中…' : '驗證後顯示資料',
                          en: _authenticating
                              ? 'Authenticating…'
                              : 'Reveal after authentication',
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AnsibleDesign.paperDeep,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  context.uiCopy(
                    zh: '完整憑證與個人資料只從此裝置的安全儲存區讀取，不會出現在公開個人檔案，也不會自動同步。TWDIW 目前沒有為撤銷清單簽章金鑰提供可獨立驗證的信任錨；狀態「尚未檢查」不等於有效。',
                    en: 'The full credential and personal data are read only from protected storage on this device. They are never added to your public profile or synced automatically. TWDIW currently provides no independently verifiable trust anchor for its status-list signing key; “Unchecked” does not mean active.',
                  ),
                  style: const TextStyle(
                    height: 1.6,
                    color: AnsibleDesign.inkMuted,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: AnsibleDesign.paperElev,
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: AnsibleDesign.ruleSoft, width: 0.5),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title.toUpperCase(),
          style: const TextStyle(
            fontFamily: AnsibleDesign.mono,
            fontSize: 10,
            letterSpacing: 1.3,
            color: AnsibleDesign.inkFaint,
          ),
        ),
        const SizedBox(height: 12),
        ...children,
      ],
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 112,
          child: Text(
            label,
            style: const TextStyle(color: AnsibleDesign.inkMuted, fontSize: 12),
          ),
        ),
        Expanded(child: SelectableText(value)),
      ],
    ),
  );
}

String _statusLabel(
  BuildContext context,
  WalletCredentialStatus status,
) => switch (status) {
  WalletCredentialStatus.active => context.uiCopy(zh: '有效', en: 'Active'),
  WalletCredentialStatus.unchecked => context.uiCopy(
    zh: '尚未檢查撤銷狀態',
    en: 'Revocation status unchecked',
  ),
  WalletCredentialStatus.stale => context.uiCopy(
    zh: '撤銷資料已過期',
    en: 'Revocation data stale',
  ),
  WalletCredentialStatus.expired => context.uiCopy(zh: '已過期', en: 'Expired'),
  WalletCredentialStatus.revoked => context.uiCopy(zh: '已撤銷', en: 'Revoked'),
  WalletCredentialStatus.suspended => context.uiCopy(
    zh: '已暫停',
    en: 'Suspended',
  ),
  WalletCredentialStatus.deleted => context.uiCopy(zh: '已刪除', en: 'Deleted'),
};

String _claimValue(Object? value) =>
    value is String ? value : jsonEncode(value);
String _short(String value) => value.length <= 30
    ? value
    : '${value.substring(0, 16)}…${value.substring(value.length - 10)}';
String _date(DateTime value) =>
    value.toLocal().toIso8601String().split('T').first;
