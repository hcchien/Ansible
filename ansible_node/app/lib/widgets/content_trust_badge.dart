import 'package:flutter/material.dart';

import '../l10n/trust_copy.dart';

/// Legacy author badge. Signature status belongs in each item's content info.
class ContentTrustBadge extends StatelessWidget {
  const ContentTrustBadge({
    super.key,
    required this.human,
    required this.color,
  });
  final bool human;
  final Color color;
  @override
  Widget build(BuildContext context) {
    if (!human) return const SizedBox.shrink();
    final title = trustCopy(context, 'trust.badge.lv2');
    return TrustInfoTarget(
      semanticLabel: title,
      onTap: () => showTrustInfoSheet(
        context,
        title: title,
        paragraphs: [
          trustCopy(context, 'trust.summary.lv2'),
          trustCopy(context, 'trust.explain.lv2'),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.person_outline, size: 17, color: color),
          const SizedBox(width: 4),
          Text(title, style: TextStyle(color: color, fontSize: 12)),
        ],
      ),
    );
  }
}
