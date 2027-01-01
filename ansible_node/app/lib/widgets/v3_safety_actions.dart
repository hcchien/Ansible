import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/v3_thin_client_service.dart';
import 'report_dialog.dart';

import '../screens/v3_content_info.dart';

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
    final pendingText = context.uiCopy(
      zh: block ? '已封鎖。檢舉保留待送，可在「安全與封鎖」重試。' : '檢舉保留待送，可在「安全與封鎖」重試。',
      en: block
          ? 'Blocked. Report queued; retry in Safety and blocked users.'
          : 'Report queued; retry in Safety and blocked users.',
    );
    final sentText = context.uiCopy(
      zh: block ? '已封鎖，系統已受理檢舉。' : '檢舉已送交管理者。',
      en: block ? 'Blocked. Report received.' : 'Report sent to the operator.',
    );
    final failedText = context.uiCopy(
      zh: '無法儲存此操作，請重試。',
      en: 'Could not save this action. Please retry.',
    );
    final draft = await showReportDialog(
      context,
      blockUser: block,
      hostedAccount: true,
    );
    if (draft == null ||
        did != service.account?.did ||
        service.safety.owner != did) {
      return;
    }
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
    final canReport =
        item.authorDid.isNotEmpty && item.authorDid != service.account?.did;
    final contentId = item.entityType + '_' + item.entityId;
    return PopupMenuButton<String>(
      key: Key(
        (canReport ? 'v3_safety_menu_' : 'v3_content_menu_') + contentId,
      ),
      tooltip: context.uiCopy(zh: '更多選項', en: 'More options'),
      icon: const Icon(Icons.more_horiz),
      style: IconButton.styleFrom(
        minimumSize: Size.square(
          Theme.of(context).platform == TargetPlatform.android ? 48 : 44,
        ),
      ),
      onSelected: (action) {
        if (action == 'info') {
          showV3ContentInfo(
            context,
            contentId: contentId,
            sigVerified: item.signatureVerified,
            isExternal: isExternalTimelineItem(item),
          );
        } else {
          _choose(context, action == 'block');
        }
      },
      itemBuilder: (context) => [
        v3ContentInfoMenuItem(context, 'info'),
        if (canReport) ...[
          PopupMenuItem(
            key: const Key('v3_report_content'),
            value: 'report',
            child: ListTile(
              leading: const Icon(Icons.flag_outlined),
              title: Text(context.uiCopy(zh: '檢舉內容', en: 'Report content')),
            ),
          ),
          PopupMenuItem(
            key: const Key('v3_block_user'),
            value: 'block',
            child: ListTile(
              leading: const Icon(Icons.block),
              title: Text(
                context.uiCopy(zh: '封鎖並檢舉使用者', en: 'Block and report user'),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
