import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/v3_thin_client_service.dart';
import 'report_dialog.dart';

class V3SafetyActions extends StatelessWidget {
  const V3SafetyActions({super.key, required this.service, required this.item});
  final V3ThinClientService service;
  final AppViewTimelineItem item;

  Future<void> _choose(BuildContext context, bool block) async {
    final messenger = ScaffoldMessenger.of(context);
    final did = service.account?.did;
    if (did == null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            context.uiCopy(
              zh: '請先登入以檢舉或封鎖使用者。不需要額外驗證資格。',
              en: 'Sign in to report or block a user. No additional verification is required.',
            ),
          ),
        ),
      );
      return;
    }
    final draft = await showReportDialog(
      context,
      blockUser: block,
      hostedAccount: true,
    );
    if (draft == null || !context.mounted || did != service.account?.did) {
      return;
    }
    final pendingText = context.uiCopy(
      zh: block ? '已封鎖。檢舉保留待送，可在「安全與封鎖」重試。' : '檢舉保留待送，可在「安全與封鎖」重試。',
      en: block
          ? 'Blocked. Report queued; retry in Safety and blocked users.'
          : 'Report queued; retry in Safety and blocked users.',
    );
    final sentText = context.uiCopy(
      zh: block ? '已封鎖，並已通知管理者。' : '檢舉已送交管理者。',
      en: block
          ? 'Blocked and reported to the operator.'
          : 'Report sent to the operator.',
    );
    final failedText = context.uiCopy(
      zh: '無法儲存此操作，請重試。',
      en: 'Could not save this action. Please retry.',
    );
    try {
      final sent = await service.safety.report(
        authorDid: item.authorDid,
        entityType: item.entityType,
        entityId: item.entityId,
        reasonCode: draft.reasonCode,
        note: draft.note,
        block: block,
      );
      // The source card may have been removed by the block notification.
      if (messenger.mounted && service.account?.did == did) {
        messenger.showSnackBar(
          SnackBar(content: Text(sent ? sentText : pendingText)),
        );
      }
    } catch (_) {
      if (messenger.mounted && service.account?.did == did) {
        messenger.showSnackBar(SnackBar(content: Text(failedText)));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (item.authorDid.isEmpty || item.authorDid == service.account?.did) {
      return const SizedBox.shrink();
    }
    return PopupMenuButton<bool>(
      key: Key('v3_safety_menu_${item.entityType}_${item.entityId}'),
      tooltip: context.uiCopy(zh: '內容安全操作', en: 'Content safety actions'),
      icon: const Icon(Icons.more_horiz),
      onSelected: (block) => _choose(context, block),
      itemBuilder: (context) => [
        PopupMenuItem(
          key: const Key('v3_report_content'),
          value: false,
          child: ListTile(
            leading: const Icon(Icons.flag_outlined),
            title: Text(context.uiCopy(zh: '檢舉內容', en: 'Report content')),
          ),
        ),
        PopupMenuItem(
          key: const Key('v3_block_user'),
          value: true,
          child: ListTile(
            leading: const Icon(Icons.block),
            title: Text(
              context.uiCopy(zh: '封鎖並檢舉使用者', en: 'Block and report user'),
            ),
          ),
        ),
      ],
    );
  }
}
