import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';

const publicScope = 'elix:public';
final _id = RegExp(r'^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$');

bool isPublicDeliberationLink(Uri uri) {
  final parts = uri.pathSegments;
  return uri.scheme == 'https' &&
      uri.host == 'elix.cool' &&
      parts.isNotEmpty &&
      parts.first == 'deliberations' &&
      (parts.length == 1 || (parts.length == 2 && _id.hasMatch(parts.last)));
}

class DeliberationHighlights extends StatelessWidget {
  const DeliberationHighlights({
    super.key,
    required this.data,
    required this.open,
  });
  final Map<String, dynamic> data;
  final ValueChanged<String?> open;

  @override
  Widget build(BuildContext context) {
    if (data['enabled'] != true) return const SizedBox.shrink();
    final theme = Theme.of(context);
    Widget list(String key, String label) {
      final raw = data[key];
      final topics = (raw is List ? raw : const [])
          .whereType<Map>()
          .where(
            (t) =>
                t['id'] is String &&
                _id.hasMatch(t['id']) &&
                t['title'] is String &&
                (t['title'] as String).trim().isNotEmpty,
          )
          .take(5)
          .toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              label,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          if (topics.isEmpty)
            Text(context.uiCopy(zh: '目前沒有進行中的審議', en: 'No open topics')),
          for (final (index, topic) in topics.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              minLeadingWidth: 16,
              horizontalTitleGap: 8,
              leading: Text('${index + 1}', style: theme.textTheme.labelLarge),
              title: Text(
                topic['title'],
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.chevron_right, size: 18),
              onTap: () => open(topic['id']),
            ),
        ],
      );
    }

    final latest = list('latest', context.uiCopy(zh: '最新審議', en: 'Latest'));
    final hot = list('hot', context.uiCopy(zh: '熱門審議', en: 'Popular'));
    return Card.outlined(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.uiCopy(zh: '公共審議', en: 'Public deliberation'),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                TextButton(
                  onPressed: () => open(null),
                  child: Text(context.uiCopy(zh: '查看全部', en: 'View all')),
                ),
              ],
            ),
            LayoutBuilder(
              builder: (_, box) => box.maxWidth >= 520
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: latest),
                        const SizedBox(width: 20),
                        Expanded(child: hot),
                      ],
                    )
                  : Column(children: [latest, const Divider(), hot]),
            ),
            const SizedBox(height: 8),
            Text(
              context.uiCopy(
                zh: '熱門按近 7 天公開回覆人數排序，同分時新題優先。',
                en: 'Popular by distinct public repliers over 7 days, newest first on ties.',
              ),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}
