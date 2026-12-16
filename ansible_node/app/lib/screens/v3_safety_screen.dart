import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/v3_thin_client_service.dart';
import '../services/external_url_launcher.dart';
import '../config/app_environment.dart';

class V3SafetyScreen extends StatelessWidget {
  const V3SafetyScreen({super.key, required this.service});
  final V3ThinClientService service;
  Future<void> _run(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.uiCopy(
                zh: '無法儲存，請重試。',
                en: 'Could not save. Please retry.',
              ),
            ),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: service,
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        title: Text(
          context.uiCopy(zh: '安全與封鎖', en: 'Safety and blocked users'),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: Text(
              context.uiCopy(
                zh: '服務條款與社群安全規範',
                en: 'Terms and Community Safety Rules',
              ),
            ),
            onTap: () => const UrlLauncherExternalUrlLauncher().open(
              Uri.parse('${AppEnvironment.forumWebBaseUrl}/terms'),
            ),
          ),
          if (service.account == null)
            Text(
              context.uiCopy(
                zh: '登入後可管理自己的封鎖名單。',
                en: 'Sign in to manage your blocked users.',
              ),
            )
          else ...[
            if (!service.safety.ready)
              ListTile(
                title: Text(
                  context.uiCopy(
                    zh: '無法載入安全偏好，暫時隱藏內容。',
                    en: 'Safety preferences unavailable. Content is temporarily hidden.',
                  ),
                ),
                trailing: TextButton(
                  onPressed: () => _run(context, service.reloadSafety),
                  child: Text(context.uiCopy(zh: '重試', en: 'Retry')),
                ),
              ),
            ListTile(
              title: Text(
                context.uiCopy(
                  zh: '待送檢舉：${service.safety.pendingCount}',
                  en: 'Reports awaiting delivery: ${service.safety.pendingCount}',
                ),
              ),
              subtitle: Text(
                context.uiCopy(
                  zh: '重新開啟 App 或重新整理時會重試；封鎖立即生效。',
                  en: 'Retried on app resume or refresh. Blocking takes effect immediately.',
                ),
              ),
              trailing: TextButton(
                key: const Key('v3_safety_retry'),
                onPressed: service.safety.pendingCount == 0
                    ? null
                    : () => _run(context, service.safety.flush),
                child: Text(context.uiCopy(zh: '重試', en: 'Retry')),
              ),
            ),
            const Divider(),
            Text(
              context.uiCopy(
                zh: '這台裝置上此帳號的封鎖名單',
                en: 'Blocked for this account on this device',
              ),
            ),
            if (service.safety.ready && service.safety.blocked.isEmpty)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  context.uiCopy(zh: '尚未封鎖使用者。', en: 'No blocked users.'),
                ),
              ),
            for (final did in service.safety.blocked)
              ListTile(
                title: Text(did),
                trailing: TextButton(
                  key: ValueKey('v3_unblock_$did'),
                  onPressed: () =>
                      _run(context, () => service.safety.unblock(did)),
                  child: Text(context.uiCopy(zh: '解除封鎖', en: 'Unblock')),
                ),
              ),
          ],
        ],
      ),
    ),
  );
}
