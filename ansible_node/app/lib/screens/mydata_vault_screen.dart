import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/mydata_download_service.dart';
import '../services/mydata_vault.dart';
import '../theme/ansible_design.dart';
import '../widgets/ansible_screen_chrome.dart';

typedef MyDataInventoryLoader = Future<List<MyDataVaultEntry>> Function();
typedef MyDataDownloadRunner = Future<MyDataVaultEntry?> Function(
  String documentId,
);

class MyDataVaultScreen extends StatefulWidget {
  const MyDataVaultScreen({
    super.key,
    required this.vault,
    required this.holderDid,
    this.downloadGateway = const PlatformMyDataDownloadGateway(),
    this.inventoryLoader,
    this.downloadRunner,
  });

  final MyDataVault vault;
  final String holderDid;
  final MyDataDownloadGateway downloadGateway;
  final MyDataInventoryLoader? inventoryLoader;
  final MyDataDownloadRunner? downloadRunner;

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
  });

  final MyDataDocumentType document;
  final MyDataVaultEntry? entry;
  final bool downloadAvailable;
  final bool busy;
  final VoidCallback onDownload;
  final VoidCallback? onDelete;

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
