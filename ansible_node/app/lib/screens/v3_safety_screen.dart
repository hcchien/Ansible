import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../l10n/v3_report_copy.dart';
import '../services/v3_safety_state.dart';
import '../theme/elix_screen_style.dart';
import '../theme/ansible_design.dart';
import '../widgets/v3_report_sheet.dart';
import '../services/v3_thin_client_service.dart';
import '../services/external_url_launcher.dart';
import '../config/app_environment.dart';

class V3SafetyScreen extends StatelessWidget {
  const V3SafetyScreen({
    super.key,
    required this.service,
    this.launcher = const UrlLauncherExternalUrlLauncher(),
  });
  final ExternalUrlLauncher launcher;

  Future<void> _open(BuildContext context, String path) async {
    final uri = Uri.parse(AppEnvironment.forumWebBaseUrl).resolve(path);
    try {
      if (await launcher.open(uri)) return;
    } catch (_) {
      // A restricted device may have no browser. Keep the URL copyable.
    }
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          context.uiCopy(
            zh: '無法開啟網頁，請複製網址',
            en: 'Copy this link to open it in a browser',
          ),
        ),
        content: SelectableText(uri.toString()),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.uiCopy(zh: '關閉', en: 'Close')),
          ),
        ],
      ),
    );
  }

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
            onTap: () => _open(context, '/terms'),
          ),
          ListTile(
            key: const Key('v3_safety_support'),
            leading: const Icon(Icons.support_agent_outlined),
            title: Text(
              context.uiCopy(
                zh: '聯絡客服與回報問題',
                en: 'Contact support and report a problem',
              ),
            ),
            subtitle: const Text('support@reviz.tw'),
            onTap: () => _open(context, '/support'),
          ),
          ListTile(
            key: const Key('v3_safety_privacy'),
            leading: const Icon(Icons.privacy_tip_outlined),
            title: Text(context.uiCopy(zh: '隱私權政策', en: 'Privacy policy')),
            onTap: () => _open(context, '/privacy'),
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
                    : () => _run(context, service.safety.retryAll),
                child: Text(context.uiCopy(zh: '重試', en: 'Retry')),
              ),
            ),
            for (final report in service.safety.pendingReports)
              _PendingReportTile(
                key: ValueKey('v3_pending_${report.id}'),
                service: service,
                report: report,
                run: (action) => _run(context, action),
              ),
            if (service.lastSafetyReceipt != null)
              ListTile(
                title: Text(context.uiCopy(
                  zh: '最近受理案件 #${service.lastSafetyReceipt}',
                  en: 'Latest receipt #${service.lastSafetyReceipt}',
                )),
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

class _PendingReportTile extends StatelessWidget {
  const _PendingReportTile({
    super.key,
    required this.service,
    required this.report,
    required this.run,
  });

  final V3ThinClientService service;
  final V3PendingReport report;
  final Future<void> Function(Future<void> Function()) run;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final style = ElixScreenStyleData.of(context);
    final safety = service.safety;
    final generation = safety.generation;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: style.surface,
        borderRadius: BorderRadius.circular(AnsibleDesign.compactRadius),
        border: Border.all(color: style.rule, width: AnsibleDesign.hairline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            report.permanentlyFailed
                ? l.v3rPendingFailed
                : l.v3rPendingTitle,
            style: TextStyle(fontSize: 12.5, color: style.muted),
          ),
          const SizedBox(height: 4),
          Text(
            v3ReportReasonLabel(l, report.reasonCode),
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: style.foreground,
            ),
          ),
          if (report.blocked) ...[
            const SizedBox(height: 4),
            Text(l.v3rBlockDone, style: TextStyle(color: style.muted)),
          ],
          if (report.signals.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              report.signals.map((s) => v3ReportSignalLabel(l, s)).join(' · '),
              style: TextStyle(color: style.foreground),
            ),
          ],
          if (report.sourceUrl != null && report.sourceUrl!.isNotEmpty) ...[
            const SizedBox(height: 6),
            SelectableText(
              report.sourceUrl!,
              style: TextStyle(color: style.foreground),
            ),
          ],
          if (report.note != null && report.note!.isNotEmpty) ...[
            const SizedBox(height: 6),
            SelectableText(report.note!, style: TextStyle(color: style.foreground)),
          ],
          const SizedBox(height: 6),
          Text(
            v3ReportPendingMessage(l, report),
            style: TextStyle(fontSize: 12.5, height: 1.4, color: style.muted),
          ),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            children: [
              TextButton(
                key: ValueKey(['v3_pending_retry', report.id].join('_')),
                onPressed: report.canRetry(safety.now)
                    ? () => run(() async {
                          await safety.retryReport(
                            report.id,
                            expectedGeneration: generation,
                          );
                        })
                    : null,
                child: Text(l.v3rRetry),
              ),
              if (report.authorDid.isNotEmpty)
                TextButton(
                  key: ValueKey(['v3_pending_open', report.id].join('_')),
                  onPressed: report.sending
                      ? null
                      : () {
                            showV3ReportSheet(
                              context,
                              service: service,
                              restored: report,
                              blockUser: report.blocked,
                              accountReport: report.accountReport,
                              item: AppViewTimelineItem(
                                entityType: report.entityType,
                                entityId: report.entityId,
                                authorDid: report.authorDid,
                                payload: const {},
                              ),
                            );
                          },
                  child: Text(l.v3rPendingView),
                ),
              TextButton(
                key: ValueKey(['v3_pending_cancel', report.id].join('_')),
                onPressed: report.sending
                    ? null
                    : () async {
                          final confirmed = await showDialog<bool>(
                            context: context,
                            builder: (c) => AlertDialog(
                              title: Text(l.v3rDeleteConfirm),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(c, false),
                                  child: Text(l.v3rCancel),
                                ),
                                TextButton(
                                  key: const Key('v3_pending_delete_confirm'),
                                  onPressed: () => Navigator.pop(c, true),
                                  child: Text(l.v3rDiscardConfirm),
                                ),
                              ],
                            ),
                          );
                          if (confirmed == true) {
                            await run(
                              () => safety.cancelPending(
                                report.id,
                                expectedGeneration: generation,
                              ),
                            );
                          }
                        },
                child: Text(l.v3rPendingCancel),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
