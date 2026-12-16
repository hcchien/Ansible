import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/v3_notifications.dart';

class V3NotificationsScreen extends StatelessWidget {
  const V3NotificationsScreen({
    super.key,
    required this.notifications,
    required this.onOpen,
  });
  final V3Notifications notifications;
  final Future<void> Function(Map<String, dynamic>) onOpen;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: notifications,
    builder: (context, _) => Scaffold(
      appBar: AppBar(
        title: Text(context.uiCopy(zh: '通知', en: 'Notifications')),
        actions: [
          if (notifications.unread > 0)
            IconButton(
              tooltip: context.uiCopy(zh: '全部標為已讀', en: 'Mark all read'),
              icon: const Icon(Icons.done_all),
              onPressed: () => notifications.markRead(
                notifications.items.map((n) => n['id'] as String),
              ),
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: notifications.refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: [
            ExpansionTile(
              title: Text(
                context.uiCopy(zh: '通知類型', en: 'Notification categories'),
              ),
              children: [
                for (final category in notifications.categories.keys)
                  SwitchListTile(
                    title: Text(switch (category) {
                      'mention' => context.uiCopy(zh: '提及', en: 'Mentions'),
                      'follow' => context.uiCopy(
                        zh: '新追蹤者',
                        en: 'New followers',
                      ),
                      'reaction' => context.uiCopy(zh: '表情反應', en: 'Reactions'),
                      _ => context.uiCopy(zh: '回覆', en: 'Replies'),
                    }),
                    value: notifications.categories[category]!,
                    onChanged: (enabled) =>
                        notifications.setCategory(category, enabled),
                  ),
              ],
            ),
            SwitchListTile(
              title: Text(
                context.uiCopy(
                  zh: '背景通知更新',
                  en: 'Background notification updates',
                ),
              ),
              subtitle: Text(
                context.uiCopy(
                  zh: '只傳送更新提示，已讀狀態保留在這部裝置。',
                  en: 'Content-free updates. Read status stays on this device.',
                ),
              ),
              value: notifications.pushEnabled,
              onChanged: notifications.pushBusy ? null : notifications.setPush,
            ),
            if (notifications.error == 'push_unavailable')
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  context.uiCopy(
                    zh: '這部裝置目前無法啟用推播，仍可下拉更新通知。',
                    en: 'Push is unavailable on this device. Pull to refresh notifications.',
                  ),
                ),
              ),
            if (notifications.busy) const LinearProgressIndicator(),
            if (notifications.error == 'notifications_unavailable' &&
                !notifications.failedMore)
              _retry(context)
            else if (!notifications.busy &&
                notifications.items.isEmpty &&
                !notifications.failedMore)
              Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  notifications.categories.containsValue(true)
                      ? context.uiCopy(zh: '目前沒有通知', en: 'No notifications yet')
                      : context.uiCopy(
                          zh: '所有通知類型都已關閉。請展開「通知類型」選擇要顯示的通知。',
                          en: 'All categories are off. Open Notification categories to choose what to show.',
                        ),
                  textAlign: TextAlign.center,
                ),
              ),
            for (final item in notifications.items)
              ListTile(
                key: ValueKey('notification-${item['id']}'),
                leading: Icon(
                  notifications.isRead(item)
                      ? Icons.notifications_none
                      : Icons.notifications_active,
                  semanticLabel: notifications.isRead(item)
                      ? null
                      : context.uiCopy(zh: '未讀', en: 'Unread'),
                  color: notifications.isRead(item)
                      ? null
                      : Theme.of(context).colorScheme.primary,
                ),
                title: Text(
                  (item['actorHandle'] as String?) ??
                      item['actorDid'] as String,
                  style: notifications.isRead(item)
                      ? null
                      : const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_label(context, item['type'] as String)),
                    if (DateTime.tryParse(item['createdAt'] as String? ?? '')
                            ?.toLocal()
                        case final date?)
                      Text(
                        '${MaterialLocalizations.of(context).formatShortDate(date)} '
                        '${TimeOfDay.fromDateTime(date).format(context)}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                  ],
                ),
                onTap: () async {
                  await notifications.markRead([item['id'] as String]);
                  if (!context.mounted) return;
                  try {
                    await onOpen(item);
                  } catch (_) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            context.uiCopy(
                              zh: '內容目前無法讀取',
                              en: 'Content is unavailable',
                            ),
                          ),
                        ),
                      );
                    }
                  }
                },
              ),
            if (notifications.failedMore)
              _retry(context)
            else if (notifications.nextCursor != null &&
                notifications.categories.containsValue(true))
              TextButton(
                onPressed: notifications.busy
                    ? null
                    : () => notifications.refresh(more: true),
                child: Text(
                  context.uiCopy(zh: '載入更早的通知', en: 'Load older notifications'),
                ),
              ),
          ],
        ),
      ),
    ),
  );
  Widget _retry(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      children: [
        Semantics(
          liveRegion: true,
          child: Text(
            notifications.failedMore
                ? context.uiCopy(
                    zh: '無法載入更早的通知。',
                    en: 'Could not load older notifications.',
                  )
                : context.uiCopy(
                    zh: '無法更新通知。',
                    en: 'Could not refresh notifications.',
                  ),
          ),
        ),
        TextButton.icon(
          onPressed: () =>
              notifications.refresh(more: notifications.failedMore),
          icon: const Icon(Icons.refresh),
          label: Text(context.uiCopy(zh: '重試', en: 'Retry')),
        ),
      ],
    ),
  );

  String _label(BuildContext context, String type) => switch (type) {
    'mention' => context.uiCopy(zh: '提到了你', en: 'mentioned you'),
    'new_follower' => context.uiCopy(zh: '開始追蹤你', en: 'followed you'),
    'reaction' => context.uiCopy(zh: '對你的貼文作出反應', en: 'reacted to your post'),
    _ => context.uiCopy(
      zh: '回覆了你發表或參與的討論',
      en: 'replied to a discussion you authored or joined',
    ),
  };
}
