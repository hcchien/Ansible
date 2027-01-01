import 'dart:convert';

import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_store/ansible_store.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../l10n/trust_copy.dart';
import '../services/credential_payload_codec.dart';
import '../services/natural_person_card_issuance_service.dart';
import '../services/vc_issuer_client.dart';
import '../theme/ansible_design.dart';

class NaturalPersonCardCredentialPanel extends StatefulWidget {
  const NaturalPersonCardCredentialPanel({
    super.key,
    required this.holderDid,
    required this.walletRepository,
    this.issuerClient,
    this.localProver,
    this.holderSigner,
    this.onCredentialStored,
  });

  final String holderDid;
  final WalletRepository? walletRepository;
  final VcIssuerClient? issuerClient;
  final NaturalPersonCardLocalProver? localProver;
  final DidSigner? holderSigner;
  final VoidCallback? onCredentialStored;

  @override
  State<NaturalPersonCardCredentialPanel> createState() =>
      _NaturalPersonCardCredentialPanelState();
}

class _NaturalPersonCardCredentialPanelState
    extends State<NaturalPersonCardCredentialPanel> {
  bool _accepted = false;
  bool _busy = false;
  bool _done = false;
  String? _error;

  Future<void> _issue() async {
    if (!_accepted || _busy) return;
    final repository = widget.walletRepository;
    if (repository == null) {
      setState(
        () => _error = _copy(zh: 'Wallet 尚未準備完成。', en: 'Wallet is not ready.'),
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final service = NaturalPersonCardIssuanceService(
        issuerClient: widget.issuerClient,
        localProver: widget.localProver,
        holderSigner: widget.holderSigner,
      );
      if (!await service.isAvailable()) {
        throw StateError('native_unavailable');
      }
      final raw = await service.issue(holderDid: widget.holderDid);
      final credential = TrisAuraCredential.fromJson(
        Map<String, Object?>.from(raw),
      );
      final payload = await const SecureCredentialPayloadCodec().seal(
        credentialId: credential.id,
        payloadJson: jsonEncode(credential.json),
      );
      final now = DateTime.now().toUtc();
      await repository.saveCredential(
        metadata: WalletCredential(
          credentialId: credential.id,
          issuerDid: credential.issuerDid,
          holderDid: credential.holderDid,
          credentialType: 'TrisAuraHumanityCredential',
          status: WalletCredentialStatus.active,
          validFrom: credential.validFrom,
          validUntil: credential.validUntil,
          displayName: trustCopyTable['credential.citizenCard.name']!.$1,
          createdAt: now,
          updatedAt: now,
        ),
        encryptedPayload: payload.encodedPayload,
        encryptionVersion: payload.encryptionVersion,
      );
      widget.onCredentialStored?.call();
      if (!mounted) return;
      setState(() => _done = true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().contains('native_unavailable')
            ? _copy(
                zh: '此版本尚未具備經審查的 TP07 NFC／ZK 模組；你仍可另行選擇 MobileMoica 驗證。',
                en: 'This build does not yet include the reviewed TP07 NFC/ZK module. MobileMoica remains a separate option.',
              )
            : _copy(
                zh: '自然人憑證隱私驗證未完成，沒有建立或儲存憑證。',
                en: 'Natural-person-card verification did not complete. No credential was created or stored.',
              );
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _copy({required String zh, required String en}) =>
      context.uiCopy(zh: zh, en: en);

  @override
  Widget build(BuildContext context) {
    if (_done) {
      return _message(
        icon: Icons.verified_outlined,
        text: trustCopy(context, 'credential.citizenCard.added'),
      );
    }
    return Column(
      key: const ValueKey('natural-person-card-zkp-content'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Icon(Icons.nfc, size: 56, color: AnsibleDesign.moss),
        const SizedBox(height: 12),
        Text(
          _copy(
            zh: '自然人憑證 NFC 隱私驗證',
            en: 'Natural-person-card NFC privacy proof',
          ),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        Text(
          trustCopy(context, 'credential.citizenCard.disclosure'),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: _accepted,
          onChanged: _busy
              ? null
              : (value) => setState(() => _accepted = value ?? false),
          title: Text(trustCopy(context, 'credential.citizenCard.consent')),
          controlAffinity: ListTileControlAffinity.leading,
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ],
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _accepted && !_busy ? _issue : null,
          icon: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.nfc),
          label: Text(
            _copy(
              zh: _busy ? '正在建立證明…' : '感應自然人憑證',
              en: _busy ? 'Creating proof…' : 'Scan natural-person card',
            ),
          ),
        ),
      ],
    );
  }

  Widget _message({required IconData icon, required String text}) => Column(
    key: const ValueKey('natural-person-card-zkp-done'),
    children: [
      Icon(icon, size: 56, color: AnsibleDesign.moss),
      const SizedBox(height: 12),
      Text(text, textAlign: TextAlign.center),
    ],
  );
}
