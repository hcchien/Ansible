import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';

String deliberationTime(dynamic raw) {
  final parsed = DateTime.tryParse(raw?.toString() ?? '');
  if (parsed == null) return '尚未提供';
  final t = parsed.toUtc().add(const Duration(hours: 8));
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${t.year}/${pad(t.month)}/${pad(t.day)} ${pad(t.hour)}:${pad(t.minute)}（台北時間）';
}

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

/// Same display allocation as Web. The newest topic owns the lead slot;
/// popular topics get the next unique slots, then backfill latest.
({List<Map> latest, List<Map> hot, Set<String> ids}) selectHighlights(
  Map<String, dynamic> data,
) {
  final seen = <String>{};
  List<Map> take(dynamic raw, int limit) {
    final topics = <Map>[];
    for (final t in raw is List ? raw.whereType<Map>() : <Map>[]) {
      if (topics.length >= limit) break;
      final id = t['id'], title = t['title'];
      if (id is! String ||
          !_id.hasMatch(id) ||
          title is! String ||
          title.trim().isEmpty ||
          !seen.add(id)) {
        continue;
      }
      topics.add(t);
    }
    return topics;
  }

  if (data['enabled'] != true ||
      data['latest'] is! List ||
      data['hot'] is! List) {
    return (latest: <Map>[], hot: <Map>[], ids: seen);
  }
  final lead = take(data['latest'], 1);
  final hot = take(data['hot'], 5);
  final latest = [...lead, ...take(data['latest'], 5 - lead.length)];
  return (latest: latest, hot: hot, ids: seen);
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
    final selection = selectHighlights(data);
    Widget list(String key, String label, List<Map> topics) {
      final featured =
          key == 'latest' &&
          topics.isNotEmpty &&
          topics.first['prompt'] is String;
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
          for (final (index, topic) in topics.indexed)
            ListTile(
              tileColor: featured && index == 0
                  ? theme.colorScheme.surfaceContainerLow
                  : null,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              subtitle: featured && index == 0
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 6),
                        Text(topic['prompt'], style: theme.textTheme.bodyLarge),
                        if (topic['closes_at'] != null)
                          Text(
                            "${context.uiCopy(zh: '截止', en: 'Closes')} ${deliberationTime(topic['closes_at'])}",
                            style: theme.textTheme.bodySmall,
                          ),
                        const SizedBox(height: 8),
                        Text(
                          context.uiCopy(zh: '看看話題 →', en: 'Read topic →'),
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    )
                  : null,
              contentPadding: featured && index == 0
                  ? const EdgeInsets.all(12)
                  : EdgeInsets.zero,
              minLeadingWidth: 16,
              horizontalTitleGap: 8,
              leading: featured && index == 0
                  ? null
                  : Text('${index + 1}', style: theme.textTheme.labelLarge),
              title: Text(
                topic['title'],
                style: featured && index == 0
                    ? theme.textTheme.titleLarge
                    : null,
                maxLines: featured && index == 0 ? null : 2,
                overflow: featured && index == 0
                    ? TextOverflow.visible
                    : TextOverflow.ellipsis,
              ),
              trailing: featured && index == 0
                  ? null
                  : const Icon(Icons.chevron_right, size: 18),
              onTap: () => open(topic['id']),
            ),
        ],
      );
    }

    final latest = selection.latest.isEmpty
        ? null
        : list(
            'latest',
            context.uiCopy(zh: '最新話題', en: 'Latest'),
            selection.latest,
          );
    final hot = selection.hot.isEmpty
        ? null
        : list('hot', context.uiCopy(zh: '熱門話題', en: 'Popular'), selection.hot);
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
                    context.uiCopy(zh: '大家怎麼看', en: 'What do you think?'),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
                TextButton(
                  onPressed: () => open(null),
                  child: Text(context.uiCopy(zh: '查看全部', en: 'View all')),
                ),
              ],
            ),
            if (latest == null && hot == null)
              Text(context.uiCopy(zh: '目前沒有進行中的話題', en: 'No open topics'))
            else if (latest == null)
              hot!
            else if (hot == null)
              latest
            else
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
            if (hot != null) ...[
              const SizedBox(height: 8),
              Text(
                context.uiCopy(
                  zh: '熱門按近 7 天公開回覆人數排序，同分時新題優先；同一話題只顯示一次。',
                  en: 'Popular by distinct public repliers over 7 days, newest first on ties; each topic is shown once.',
                ),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
