import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../l10n/trust_copy.dart';

bool isExternalTimelineItem(AppViewTimelineItem item) =>
    item.isExternal || item.authorReputationTier == 'external_unverified';

/// Uses only the server-reported result for one content item.
Future<void> showV3ContentInfo(
  BuildContext context, {
  required String contentId,
  required Object? sigVerified,
  bool isExternal = false,
  String? note,
}) {
  // Public content has only verified and external signature states.
  // If the result has not loaded, show no signature text.
  final String? state = sigVerified == true
      ? 'verified'
      : isExternal && sigVerified == false
      ? 'external'
      : null;
  final title = context.uiCopy(zh: '內容資訊', en: 'Content information');
  return showTrustInfoSheet(
    context,
    title: title,
    sheetKey: 'v3_content_info_' + contentId,
    paragraphs: [
      if (state != null) ...[
        trustCopy(context, 'content.signature.' + state),
        trustCopy(context, 'content.signature.' + state + '.summary'),
        trustCopy(context, 'content.signature.' + state + '.explain'),
      ],
      if (note != null) note,
    ],
  );
}

PopupMenuItem<T> v3ContentInfoMenuItem<T>(BuildContext context, T value) {
  return PopupMenuItem<T>(
    key: const Key('v3_content_info_action'),
    value: value,
    height: 48,
    child: Text(context.uiCopy(zh: '內容資訊', en: 'Content information')),
  );
}

/// Minimal menu for content that has no existing more-options menu.
class V3ContentInfoMenu extends StatelessWidget {
  const V3ContentInfoMenu({
    super.key,
    required this.contentId,
    required this.sigVerified,
    this.isExternal = false,
    this.note,
  });

  V3ContentInfoMenu.forItem(AppViewTimelineItem item, {super.key})
    : contentId = item.entityType + '_' + item.entityId,
      sigVerified = item.signatureVerified,
      isExternal = isExternalTimelineItem(item),
      note = null;

  final String contentId;
  final Object? sigVerified;
  final bool isExternal;
  final String? note;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      key: Key('v3_content_menu_' + contentId),
      tooltip: context.uiCopy(zh: '更多選項', en: 'More options'),
      icon: const Icon(Icons.more_horiz),
      constraints: const BoxConstraints(minWidth: 112),
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        minimumSize: Size.square(
          Theme.of(context).platform == TargetPlatform.android ? 48 : 44,
        ),
      ),
      onSelected: (_) => showV3ContentInfo(
        context,
        contentId: contentId,
        sigVerified: sigVerified,
        isExternal: isExternal,
        note: note,
      ),
      itemBuilder: (context) => [v3ContentInfoMenuItem(context, 'info')],
    );
  }
}
