import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../l10n/app_l10n.dart';
import '../services/twdiw_oid4vci_client.dart';

typedef TwdiwQrScannerBuilder =
    Widget Function(
      BuildContext context,
      ValueChanged<BarcodeCapture> onDetect,
    );

class TwdiwCredentialScannerScreen extends StatefulWidget {
  const TwdiwCredentialScannerScreen({
    super.key,
    required this.client,
    this.onCredentialStored,
    this.scannerBuilder,
  });

  final TwdiwOid4vciClient client;
  final Future<void> Function()? onCredentialStored;
  final TwdiwQrScannerBuilder? scannerBuilder;

  @override
  State<TwdiwCredentialScannerScreen> createState() =>
      _TwdiwCredentialScannerScreenState();
}

class _TwdiwCredentialScannerScreenState
    extends State<TwdiwCredentialScannerScreen> {
  bool _handling = false;
  String? _error;

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_handling) return;
    final value = capture.barcodes
        .map((barcode) => barcode.rawValue)
        .whereType<String>()
        .firstOrNull;
    if (value == null || value.isEmpty) return;
    setState(() {
      _handling = true;
      _error = null;
    });
    try {
      final receipt = await widget.client.collect(value);
      await widget.onCredentialStored?.call();
      if (!mounted) return;
      Navigator.of(context).pop(receipt);
    } on TwdiwOid4vciException catch (error) {
      if (!mounted) return;
      setState(() {
        _handling = false;
        _error = _message(error.code);
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _handling = false;
        _error = context.uiCopy(
          zh: '領取憑證失敗；沒有儲存憑證或殘留 holder key。',
          en: 'Credential collection failed; no credential or holder key was retained.',
        );
      });
    }
  }

  String _message(String code) => switch (code) {
    'untrusted_issuer' ||
    'registry_unverified' ||
    'issuer_mismatch' => context.uiCopy(
      zh: '這個發行者未通過官方名錄與鏈上登記檢查，因此 Elix 沒有向它送出請求。',
      en: 'This issuer did not pass the official directory and registry checks, so Elix did not contact it.',
    ),
    'transaction_code_required' => context.uiCopy(
      zh: '這張憑證需要交易碼；目前的領取畫面尚未支援。',
      en: 'This credential requires a transaction code, which this collection screen does not support yet.',
    ),
    'expired' => context.uiCopy(
      zh: '發行者傳回的憑證已過期。',
      en: 'The issuer returned an expired credential.',
    ),
    _ => context.uiCopy(
      zh: '無法領取這張憑證；沒有將未驗證的內容存進 Wallet。',
      en: 'This credential could not be collected. Unverified content was not stored.',
    ),
  };

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        context.uiCopy(zh: '掃描政府憑證', en: 'Scan government credential'),
      ),
    ),
    body: Stack(
      children: [
        (widget.scannerBuilder ?? _defaultScanner)(context, _onDetect),
        Align(
          alignment: Alignment.topCenter,
          child: Material(
            color: Colors.black.withValues(alpha: 0.72),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Text(
                _handling
                    ? context.uiCopy(
                        zh: '正在驗證發行者並領取…',
                        en: 'Verifying issuer and collecting…',
                      )
                    : context.uiCopy(
                        zh: '掃描 TWDIW 領卡 QR；Elix 會先驗證發行者，才會連線或簽章。',
                        en: 'Scan a TWDIW offer. Elix verifies the issuer before connecting or signing.',
                      ),
                style: const TextStyle(color: Colors.white),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
        if (_handling) const Center(child: CircularProgressIndicator()),
        if (_error != null)
          Align(
            alignment: Alignment.bottomCenter,
            child: Material(
              color: Colors.black87,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  _error!,
                  style: const TextStyle(color: Colors.white),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

Widget _defaultScanner(
  BuildContext context,
  ValueChanged<BarcodeCapture> onDetect,
) => MobileScanner(onDetect: onDetect);
