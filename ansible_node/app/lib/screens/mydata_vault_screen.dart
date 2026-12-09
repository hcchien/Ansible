import 'package:ansible_did/ansible_did.dart';
import 'package:ansible_vc/ansible_vc.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/mydata_download_service.dart';
import '../services/mydata_derived_credential_request_service.dart';
import '../services/mydata_vault.dart';
import '../services/vc_issuer_client.dart';
import '../theme/ansible_design.dart';
import '../widgets/ansible_screen_chrome.dart';

typedef MyDataInventoryLoader = Future<List<MyDataVaultEntry>> Function();
typedef MyDataDownloadRunner =
    Future<MyDataVaultEntry?> Function(String documentId);
typedef MyDataDerivedRequestRunner =
    Future<MyDataDerivedCredentialRequestResult> Function(
      String documentId,
      MinimalDerivedClaim claim,
    );

class MyDataVaultScreen extends StatefulWidget {
  const MyDataVaultScreen({
    super.key,
    required this.vault,
    required this.holderDid,
    this.downloadGateway = const PlatformMyDataDownloadGateway(),
    this.inventoryLoader,
    this.downloadRunner,
    this.vcIssuerClient,
    this.derivedRequestRunner,
  });

  final MyDataVault vault;
  final String holderDid;
  final MyDataDownloadGateway downloadGateway;
  final MyDataInventoryLoader? inventoryLoader;
  final MyDataDownloadRunner? downloadRunner;
  final VcIssuerClient? vcIssuerClient;
  final MyDataDerivedRequestRunner? derivedRequestRunner;

  @override
  State<MyDataVaultScreen> createState() => _MyDataVaultScreenState();
}

class _MyDataVaultScreenState extends State<MyDataVaultScreen> {
  late Future<_MyDataViewState> _state;
  String? _busyDocumentId;

  @override
  void initState() {
    super.initState();
    _state = _load();
  }

  Future<_MyDataViewState> _load() async {
    final values = await Future.wait([
      (widget.inventoryLoader ?? widget.vault.inventory)(),
      widget.downloadGateway.isAvailable(),
    ]);
    return _MyDataViewState(
      inventory: values[0] as List<MyDataVaultEntry>,
      downloadAvailable: values[1] as bool,
    );
  }

  void _reload() => setState(() => _state = _load());

  Future<void> _download(MyDataDocumentType document) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          context.uiCopy(zh: '從 MyData 下載？', en: 'Download from MyData?'),
        ),
        content: Text(
          context.uiCopy(
            zh: 'Elix 會開啟政府 MyData 頁面，由你登入並選擇下載。原始 PDF 或 ZIP 只存放在這台裝置的受保護、排除備份資料夾；不會上傳、公開或自動同步。',
            en: 'Elix will open the government MyData page for you to sign in and choose the download. The original PDF or ZIP stays only in protected, backup-excluded storage on this device. It is not uploaded, published, or synced automatically.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.uiCopy(zh: '取消', en: 'Cancel')),
          ),
          FilledButton(
            key: const Key('mydata_download_confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(context.uiCopy(zh: '開啟 MyData', en: 'Open MyData')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busyDocumentId = document.id);
    try {
      final entry =
          await (widget.downloadRunner ??
              MyDataDownloadService(
                vault: widget.vault,
                gateway: widget.downloadGateway,
              ).downloadAndImport)(document.id);
      if (!mounted || entry == null) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.uiCopy(
              zh: '已儲存在本機 MyData 資料保險箱',
              en: 'Saved in the local MyData vault',
            ),
          ),
        ),
      );
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.uiCopy(
              zh: '下載未完成，未保存任何新資料。',
              en: 'The download did not complete. No new data was saved.',
            ),
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _busyDocumentId = null;
          _state = _load();
        });
      }
    }
  }

  Future<void> _delete(MyDataDocumentType document) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          context.uiCopy(zh: '刪除本機原檔？', en: 'Delete local original?'),
        ),
        content: Text(
          context.uiCopy(
            zh: '只會刪除這台裝置上的 ${document.titleZh}，無法復原。',
            en: 'This deletes ${document.titleEn} from this device only and cannot be undone.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.uiCopy(zh: '取消', en: 'Cancel')),
          ),
          FilledButton(
            key: const Key('mydata_delete_confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(context.uiCopy(zh: '刪除', en: 'Delete')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.vault.delete(document.id);
    if (mounted) _reload();
  }

  Future<void> _createDerivedRequest(MyDataDocumentType document) async {
    final options = MyDataDerivedCredentialPolicy.optionsFor(document.id);
    final selected = await showDialog<MyDataDerivedClaimOption>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          context.uiCopy(
            zh: '建立哪一項最小化請求？',
            en: 'Create which minimal request?',
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.uiCopy(
                zh: '先選一項要證明的最小化聲明。下一步會清楚列出一次性政府證據驗證所需上傳的資料。',
                en: 'First choose one minimal claim to prove. The next step lists exactly what the one-time government-evidence verification uploads.',
              ),
            ),
            const SizedBox(height: 16),
            for (final option in options)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonal(
                    key: Key('mydata_derived_claim_${option.claim.name}'),
                    onPressed: () => Navigator.of(dialogContext).pop(option),
                    child: Text(
                      context.uiCopy(zh: option.labelZh, en: option.labelEn),
                    ),
                  ),
                ),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(context.uiCopy(zh: '取消', en: 'Cancel')),
          ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    final uploadApproved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          context.uiCopy(
            zh: '同意一次性上傳原始資料包？',
            en: 'Allow one-time original upload?',
          ),
        ),
        content: Text(
          context.uiCopy(
            zh: '為了驗證政府簽章，Elix 會把這份原始 ZIP 一次性送到 ${widget.vcIssuerClient?.expectedDerivedAudience.host ?? 'Issuer'}，並送出你選的聲明、用途、holder DID、SHA-256 與 5 分鐘 challenge。Issuer 只在受限記憶體 session 中驗證憑證鏈、撤銷狀態、manifest 簽章與檔案雜湊；不保存原檔、不寫入 log、不同步或公開。這一步只驗證證據，尚不核發憑證。',
            en: 'To verify the government signature, Elix uploads this original ZIP once to the Issuer together with your selected claim, purpose, holder DID, SHA-256, and a five-minute challenge. The Issuer verifies the certificate chain, revocation status, manifest signature, and file hashes only in a bounded in-memory session. It does not retain, log, sync, or publish the original. This verifies evidence only; it does not issue a credential.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.uiCopy(zh: '取消', en: 'Cancel')),
          ),
          FilledButton(
            key: const Key('mydata_evidence_upload_confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(context.uiCopy(zh: '同意上傳並驗證', en: 'Upload and verify')),
          ),
        ],
      ),
    );
    if (uploadApproved != true || !mounted) return;
    setState(() => _busyDocumentId = document.id);
    try {
      final result =
          await (widget.derivedRequestRunner ??
              (documentId, claim) {
                final client = widget.vcIssuerClient ?? VcIssuerClient();
                return MyDataDerivedCredentialRequestService(
                  vault: widget.vault,
                  challengeProvider: client,
                  evidenceProvider: client,
                  signer: DidSignerImpl(),
                ).create(
                  documentId: documentId,
                  claim: claim,
                  holderDid: widget.holderDid,
                );
              })(document.id, selected.claim);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            context.uiCopy(zh: '最小化請求已建立', en: 'Minimal request created'),
          ),
          content: Text(
            context.uiCopy(
              zh: '${selected.labelZh}\n驗證方：${result.request.audience.host}\n政府 envelope：已驗證\n資料檔數：${result.evidenceReceipt.dataFileCount}\n\n本機原檔仍在 vault；Issuer 的一次性驗證 session 已結束且不保留原檔。尚未核發憑證。',
              en: '${selected.labelEn}\nVerifier: ${result.request.audience.host}\nGovernment envelope: verified\nData files: ${result.evidenceReceipt.dataFileCount}\n\nThe local original remains in the vault. The Issuer one-time verification session has ended without retaining it. No credential has been issued yet.',
            ),
          ),
          actions: [
            FilledButton(
              key: const Key('mydata_derived_done'),
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(context.uiCopy(zh: '完成', en: 'Done')),
            ),
          ],
        ),
      );
    } on MyDataDerivedCredentialException catch (error) {
      if (!mounted) return;
      final sourceNotVerified = error.code == 'source_not_government_verified';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            sourceNotVerified
                ? context.uiCopy(
                    zh: '這份檔案沒有完整的政府簽章 envelope，不能用作政府證據。',
                    en: 'This file has no complete government signature envelope and cannot be used as government evidence.',
                  )
                : context.uiCopy(
                    zh: '政府證據驗證失敗；Issuer 不保留原始文件。',
                    en: 'Government-evidence verification failed. The Issuer does not retain the original.',
                  ),
          ),
        ),
      );
    } on Object {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.uiCopy(
              zh: '政府證據驗證失敗；Issuer 不保留原始文件。',
              en: 'Government-evidence verification failed. The Issuer does not retain the original.',
            ),
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busyDocumentId = null);
    }
  }

  @override
  Widget build(BuildContext context) => AnsibleScreenScaffold(
    title: context.uiCopy(zh: 'MyData 資料保險箱', en: 'MyData vault'),
    eyebrow: 'LOCAL VAULT · NO BACKUP · EXPLICIT UPLOAD ONLY',
    child: FutureBuilder<_MyDataViewState>(
      future: _state,
      builder: (context, snapshot) {
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final state = snapshot.data!;
        final byId = {
          for (final entry in state.inventory) entry.documentId: entry,
        };
        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 30),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AnsibleDesign.paperDeep,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                context.uiCopy(
                  zh: '你主動選擇下載後，Elix 才會接收該份原始文件。除非你另外同意一次性證據上傳，檔案只留在本機受保護儲存區。本機檔案雜湊不等於政府簽章。',
                  en: 'Elix receives an original document only after you choose to download it. It stays in protected local storage unless you separately approve a one-time evidence upload. A local file hash is not a government signature.',
                ),
                style: const TextStyle(
                  color: AnsibleDesign.inkMuted,
                  height: 1.55,
                ),
              ),
            ),
            const SizedBox(height: 14),
            for (final document in MyDataDocumentRegistry.documents) ...[
              _DocumentCard(
                document: document,
                entry: byId[document.id],
                downloadAvailable: state.downloadAvailable,
                busy: _busyDocumentId == document.id,
                onDownload: () => _download(document),
                onDelete: byId.containsKey(document.id)
                    ? () => _delete(document)
                    : null,
                onCreateDerived:
                    byId.containsKey(document.id) &&
                        MyDataDerivedCredentialPolicy.optionsFor(
                          document.id,
                        ).isNotEmpty
                    ? () => _createDerivedRequest(document)
                    : null,
              ),
              const SizedBox(height: 10),
            ],
          ],
        );
      },
    ),
  );
}

class _DocumentCard extends StatelessWidget {
  const _DocumentCard({
    required this.document,
    required this.entry,
    required this.downloadAvailable,
    required this.busy,
    required this.onDownload,
    required this.onDelete,
    required this.onCreateDerived,
  });

  final MyDataDocumentType document;
  final MyDataVaultEntry? entry;
  final bool downloadAvailable;
  final bool busy;
  final VoidCallback onDownload;
  final VoidCallback? onDelete;
  final VoidCallback? onCreateDerived;

  @override
  Widget build(BuildContext context) {
    final stored = entry;
    return Container(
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
            context.uiCopy(zh: document.titleZh, en: document.titleEn),
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
          ),
          const SizedBox(height: 5),
          Text(
            stored == null
                ? context.uiCopy(zh: '尚未下載', en: 'Not downloaded')
                : context.uiCopy(
                    zh: '已存於本機 · ${stored.mediaType.name.toUpperCase()} · ${_size(stored.byteLength)}',
                    en: 'Stored locally · ${stored.mediaType.name.toUpperCase()} · ${_size(stored.byteLength)}',
                  ),
            style: const TextStyle(color: AnsibleDesign.inkMuted),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  key: Key('mydata_download_${document.id}'),
                  onPressed: downloadAvailable && !busy ? onDownload : null,
                  icon: busy
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.download_outlined, size: 18),
                  label: Text(
                    stored == null
                        ? context.uiCopy(zh: '從 MyData 下載', en: 'Download')
                        : context.uiCopy(zh: '重新下載並取代', en: 'Replace'),
                  ),
                ),
              ),
              if (onDelete != null) ...[
                const SizedBox(width: 8),
                IconButton(
                  key: Key('mydata_delete_${document.id}'),
                  onPressed: busy ? null : onDelete,
                  tooltip: context.uiCopy(
                    zh: '刪除本機原檔',
                    en: 'Delete local original',
                  ),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ],
          ),
          if (!downloadAvailable)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                context.uiCopy(
                  zh: '此裝置尚未提供安全的 MyData 下載介面。',
                  en: 'Secure MyData download is not available on this device.',
                ),
                style: const TextStyle(
                  color: AnsibleDesign.inkMuted,
                  fontSize: 12,
                ),
              ),
            ),
          if (onCreateDerived != null) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                key: Key('mydata_derived_${document.id}'),
                onPressed: !busy && _canSubmitEnvelope(stored)
                    ? onCreateDerived
                    : null,
                icon: const Icon(Icons.verified_user_outlined, size: 18),
                label: Text(
                  context.uiCopy(
                    zh: '建立最小化憑證請求',
                    en: 'Create minimal credential request',
                  ),
                ),
              ),
            ),
            if (stored != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _envelopeAvailabilityCopy(context, stored),
                  style: const TextStyle(
                    color: AnsibleDesign.inkMuted,
                    fontSize: 12,
                    height: 1.45,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _MyDataViewState {
  const _MyDataViewState({
    required this.inventory,
    required this.downloadAvailable,
  });
  final List<MyDataVaultEntry> inventory;
  final bool downloadAvailable;
}

String _size(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

bool _canSubmitEnvelope(MyDataVaultEntry? entry) =>
    entry?.signatureEnvelope == MyDataSignatureEnvelope.presentUnverified ||
    entry?.signatureEnvelope == MyDataSignatureEnvelope.verified;

String _envelopeAvailabilityCopy(
  BuildContext context,
  MyDataVaultEntry entry,
) => switch (entry.signatureEnvelope) {
  MyDataSignatureEnvelope.presentUnverified => context.uiCopy(
    zh: '已找到完整政府 envelope；選擇後會由 Issuer 驗證簽章、憑證鏈、CRL 與檔案雜湊。',
    en: 'A complete government envelope was found. The Issuer will verify its signature, certificate chain, CRL, and file hashes after consent.',
  ),
  MyDataSignatureEnvelope.verified => context.uiCopy(
    zh: '政府 envelope 曾由 Issuer 驗證；每次新的請求仍會重新驗證目前原檔。',
    en: 'The government envelope was verified by the Issuer. Each new request still re-verifies the current original.',
  ),
  MyDataSignatureEnvelope.malformed => context.uiCopy(
    zh: '資料包只有部分簽章檔，屬於不完整 envelope，維持不可用。',
    en: 'The package contains only part of the signature files. The incomplete envelope is unavailable.',
  ),
  MyDataSignatureEnvelope.absent => context.uiCopy(
    zh: '一般「個人下載」沒有可驗證的政府 envelope，不能用作政府背書的衍生憑證。SHA-256 只能證明本機檔案未變更。',
    en: 'An ordinary personal download has no verifiable government envelope and cannot back a government-derived credential. SHA-256 proves only local file integrity.',
  ),
  MyDataSignatureEnvelope.notInspected => context.uiCopy(
    zh: '尚未辨識政府 envelope，維持不可用。',
    en: 'The government envelope has not been identified and remains unavailable.',
  ),
};
