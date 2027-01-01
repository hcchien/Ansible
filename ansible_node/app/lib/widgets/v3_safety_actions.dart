import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../screens/v3_content_info.dart';
import '../screens/v3_safety_screen.dart';
import '../services/v3_thin_client_service.dart';
import 'v3_report_sheet.dart';

enum _SafetyAction { content, account, block }

class V3SafetyActions extends StatelessWidget {
  const V3SafetyActions({super.key, required this.service, required this.item});
  final V3ThinClientService service;
  final AppViewTimelineItem item;

  Future<void> _choose(BuildContext context, _SafetyAction action) async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final l = context.l10n;
    final did = service.account?.did;
    if (did == null) {
      messenger.showSnackBar(SnackBar(content: Text(l.v3rLogin)));
      return;
    }
    final generation = service.safety.generation;
    final result = await showV3ReportSheet(
      context,
      service: service,
      item: item,
      blockUser: action == _SafetyAction.block,
      accountReport:
          action == _SafetyAction.account || item.entityType == 'profile',
    );
    if (result == V3ReportResult.viewPending &&
        navigator.mounted &&
        service.account?.did == did &&
        service.safety.owner == did &&
        service.safety.generation == generation) {
      await navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => V3SafetyScreen(service: service),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final canReport =
        item.authorDid.isNotEmpty && item.authorDid != service.account?.did;
    final l = context.l10n;
    final profile = item.entityType == 'profile';
    if (profile && !canReport) return const SizedBox.shrink();
    final reply = item.entityType == 'post' || item.entityType == 'comment';
    final contentId = [item.entityType, item.entityId].join('_');
    return PopupMenuButton<String>(
      key: Key(
        (canReport ? 'v3_safety_menu_' : 'v3_content_menu_') + contentId,
      ),
      tooltip: l.v3rMenu,
      icon: const Icon(Icons.more_horiz),
      style: IconButton.styleFrom(
        minimumSize: Size.square(
          Theme.of(context).platform == TargetPlatform.android ? 48 : 44,
        ),
      ),
      onSelected: (action) {
        switch (action) {
          case 'info':
            showV3ContentInfo(
              context,
              contentId: contentId,
              sigVerified: item.signatureVerified,
              isExternal: isExternalTimelineItem(item),
            );
          case 'report':
            _choose(context, _SafetyAction.content);
          case 'account':
            _choose(context, _SafetyAction.account);
          case 'block':
            _choose(context, _SafetyAction.block);
        }
      },
      itemBuilder: (context) => [
        if (!profile) v3ContentInfoMenuItem(context, 'info'),
        if (canReport) ...[
          if (!profile)
            PopupMenuItem(
              key: const Key('v3_report_content'),
              value: 'report',
              child: ListTile(
                leading: const Icon(Icons.flag_outlined),
                title: Text(reply ? l.v3rEntryReply : l.v3rEntryPost),
              ),
            ),
          PopupMenuItem(
            key: const Key('v3_report_account'),
            value: 'account',
            child: ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text(l.v3rEntryAccount),
            ),
          ),
          PopupMenuItem(
            key: const Key('v3_block_user'),
            value: 'block',
            child: ListTile(
              leading: const Icon(Icons.block),
              title: Text(l.v3rEntryBlock),
              subtitle: Text(l.v3rEntryBlockHint),
            ),
          ),
        ],
      ],
    );
  }
}
