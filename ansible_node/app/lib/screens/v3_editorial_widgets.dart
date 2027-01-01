import 'package:ansible_domain/ansible_domain.dart';
import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../theme/ansible_design.dart';
import '../services/v3_session_store.dart';
import '../services/v3_thin_client_service.dart';
import '../widgets/v3_reaction_actions.dart';
import '../widgets/v3_safety_actions.dart';

ThemeData v3EditorialTheme(Brightness brightness) {
  final base = brightness == Brightness.dark
      ? AnsibleDesign.darkTheme()
      : AnsibleDesign.theme();
  final dark = brightness == Brightness.dark;
  final accent = dark ? AnsibleDesign.darkOchre : AnsibleDesign.accent;
  return base.copyWith(
    colorScheme: base.colorScheme.copyWith(
      surface: dark ? AnsibleDesign.darkPaperElev : AnsibleDesign.paperWhite,
      primary: accent,
      onPrimary: dark ? AnsibleDesign.darkPaper : AnsibleDesign.paperWhite,
      onSurfaceVariant: dark
          ? AnsibleDesign.darkInkMuted
          : AnsibleDesign.inkMuted,
      surfaceContainerLowest: dark
          ? AnsibleDesign.darkPaper
          : AnsibleDesign.paperElev,
    ),
    navigationBarTheme: base.navigationBarTheme.copyWith(
      height: 72,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => TextStyle(
          fontFamily: AnsibleDesign.sans,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: states.contains(WidgetState.selected)
              ? accent
              : base.colorScheme.onSurfaceVariant,
        ),
      ),
    ),
    bottomSheetTheme: base.bottomSheetTheme.copyWith(
      constraints: const BoxConstraints(maxWidth: 680),
    ),
    chipTheme: base.chipTheme.copyWith(
      labelStyle: TextStyle(
        fontFamily: AnsibleDesign.sans,
        fontSize: 13,
        color: base.colorScheme.onSurface,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: base.filledButtonTheme.style?.copyWith(
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? base.colorScheme.onSurface.withValues(alpha: .38)
              : brightness == Brightness.dark
              ? AnsibleDesign.darkPaper
              : AnsibleDesign.paperWhite,
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? base.colorScheme.onSurface.withValues(alpha: .12)
              : brightness == Brightness.dark
              ? AnsibleDesign.darkOchre
              : AnsibleDesign.accent,
        ),
      ),
    ),
  );
}

/// Shared destinations; writing is a separate action, never a navigation tab.
List<NavigationDestination> v3Destinations(BuildContext context) => [
  NavigationDestination(
    key: const Key('v3_nav_0'),
    icon: const Icon(Icons.home_outlined),
    selectedIcon: const Icon(Icons.home_rounded),
    label: context.uiCopy(zh: '動態', en: 'Feed'),
  ),
  NavigationDestination(
    key: const Key('v3_nav_1'),
    icon: const Icon(Icons.grid_view_outlined),
    selectedIcon: const Icon(Icons.grid_view_rounded),
    label: context.uiCopy(zh: '看板', en: 'Boards'),
  ),
  NavigationDestination(
    key: const Key('v3_nav_2'),
    icon: const Icon(Icons.explore_outlined),
    selectedIcon: const Icon(Icons.explore),
    label: context.uiCopy(zh: '探索', en: 'Explore'),
  ),
  NavigationDestination(
    key: const Key('v3_nav_3'),
    icon: const Icon(Icons.person_outline),
    selectedIcon: const Icon(Icons.person),
    label: context.uiCopy(zh: '我', en: 'Me'),
  ),
];

class V3BottomBar extends StatelessWidget {
  const V3BottomBar({
    super.key,
    required this.selected,
    required this.onSelect,
  });
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) => NavigationBar(
    selectedIndex: selected,
    onDestinationSelected: onSelect,
    destinations: v3Destinations(context),
  );
}

/// The same routes stay reachable when a wider window gains a sidebar.
class V3SideBar extends StatelessWidget {
  const V3SideBar({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.onCompose,
  });
  final int selected;
  final ValueChanged<int> onSelect;
  final VoidCallback onCompose;

  @override
  Widget build(BuildContext context) => NavigationRail(
    extended: true,
    minExtendedWidth: 200,
    selectedIndex: selected,
    onDestinationSelected: onSelect,
    leading: Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      child: FilledButton.icon(
        key: const Key('v3_compose_fab'),
        onPressed: onCompose,
        icon: const Icon(Icons.edit_outlined),
        label: Text(context.uiCopy(zh: '撰寫', en: 'Write')),
      ),
    ),
    destinations: [
      for (final destination in v3Destinations(context))
        NavigationRailDestination(
          icon: destination.icon,
          selectedIcon: destination.selectedIcon,
          label: Text(destination.label, key: destination.key),
        ),
    ],
  );
}

/// A grouped surface shared by profile, directory and empty-state content.
class V3Surface extends StatelessWidget {
  const V3Surface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    borderRadius: BorderRadius.circular(20),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: padding, child: child),
  );
}

String v3ContentLabel(BuildContext context, String type) => switch (type) {
  'murmur' => context.uiCopy(zh: '構想', en: 'Idea'),
  'note' => 'Note',
  'post' => context.uiCopy(zh: '回覆', en: 'Reply'),
  _ => context.uiCopy(zh: '討論', en: 'Discussion'),
};

class V3ProfileHeader extends StatelessWidget {
  const V3ProfileHeader({
    super.key,
    required this.did,
    this.handle,
    this.displayName,
    this.tier,
  });
  final String did;
  final String? handle, displayName;
  final V3TrustTier? tier;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final username = (handle ?? '').trim().replaceFirst(RegExp(r'^@'), '');
    final name = displayName?.trim() ?? '';
    final label = name.isNotEmpty
        ? name
        : username.isNotEmpty
        ? '@$username'
        : context.uiCopy(zh: 'Elix 使用者', en: 'Elix member');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        V3Surface(
          child: Row(
            children: [
              ExcludeSemantics(
                child: CircleAvatar(
                  radius: 28,
                  backgroundColor: theme.colorScheme.primary.withValues(
                    alpha: .1,
                  ),
                  foregroundColor: theme.colorScheme.primary,
                  child: Text(
                    (name.isEmpty ? username : name).characters.firstOrNull
                            ?.toUpperCase() ??
                        'E',
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(
                      header: true,
                      child: Text(label, style: theme.textTheme.titleLarge),
                    ),
                    if (name.isNotEmpty && username.isNotEmpty)
                      Text(
                        '@$username',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        V3Surface(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (tier != null) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    children: [
                      Text(
                        context.uiCopy(zh: '信任層級', en: 'Trust tier'),
                        style: theme.textTheme.bodyLarge,
                      ),
                      V3VerificationBadge(tier: tier!),
                    ],
                  ),
                ),
                const Divider(indent: 16, endIndent: 16, height: 1),
              ],
              ExpansionTile(
                // Keep the disclosure bool separate from the feed's scroll offset.
                key: PageStorageKey<String>('profile-did-$did'),
                title: Text(
                  context.uiCopy(zh: '帳號識別碼（DID）', en: 'Account ID (DID)'),
                ),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                expandedAlignment: Alignment.centerLeft,
                children: [
                  // SelectableText also owns a scrollable when restored.
                  SelectableText(
                    did,
                    key: PageStorageKey<String>('profile-did-text-$did'),
                  ),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(6, 24, 6, 10),
          child: Semantics(
            header: true,
            child: Text(
              context.uiCopy(zh: '公開貼文', en: 'Public posts'),
              style: theme.textTheme.titleMedium,
            ),
          ),
        ),
      ],
    );
  }
}

/// Profile opened from a notification. Use only the target's public identity.
class V3PublicProfile extends StatelessWidget {
  const V3PublicProfile({
    super.key,
    required this.did,
    required this.handle,
    required this.posts,
    required this.service,
    required this.onOpen,
  });
  final String did;
  final String? handle;
  final List<AppViewTimelineItem> posts;
  final V3ThinClientService service;
  final ValueChanged<AppViewTimelineItem> onOpen;

  @override
  Widget build(BuildContext context) {
    final title = context.uiCopy(zh: '個人檔案', en: 'Profile');
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: service,
          builder: (context, _) {
            if (service.isAuthorBlocked(did)) {
              return Center(
                child: Text(
                  context.uiCopy(zh: '無法顯示此個人檔案', en: 'Profile unavailable'),
                ),
              );
            }
            final visible = posts
                .where((p) => !service.isAuthorBlocked(p.authorDid))
                .toList();
            final author = visible.where((p) => p.authorDid == did).firstOrNull;
            return Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    V3ProfileHeader(
                      did: did,
                      handle: author?.authorHandle ?? handle,
                      displayName: author?.authorDisplayName,
                    ),
                    if (did.isNotEmpty && service.account?.did != did)
                      Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: V3SafetyActions(
                          service: service,
                          item: AppViewTimelineItem(
                            entityType: 'profile',
                            entityId: did,
                            authorDid: did,
                            authorHandle: author?.authorHandle ?? handle,
                            authorDisplayName: author?.authorDisplayName,
                            payload: const {},
                          ),
                        ),
                      ),
                    if (service.account case final owner? when owner.did != did)
                      _PrivateAuthorButton(
                        key: ValueKey((owner.did, did)),
                        service: service,
                        owner: owner.did,
                        did: did,
                      ),
                    if (visible.isEmpty)
                      V3Surface(
                        child: Text(
                          context.uiCopy(
                            zh: '目前沒有公開貼文。',
                            en: 'No public posts yet.',
                          ),
                        ),
                      ),
                    for (final post in visible)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: V3PostCard(
                          service: service,
                          item: post,
                          onTap: () => onOpen(post),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _PrivateAuthorButton extends StatefulWidget {
  const _PrivateAuthorButton({
    super.key,
    required this.service,
    required this.owner,
    required this.did,
  });
  final V3ThinClientService service;
  final String owner;
  final String did;
  @override
  State<_PrivateAuthorButton> createState() => _PrivateAuthorButtonState();
}

class _PrivateAuthorButtonState extends State<_PrivateAuthorButton> {
  bool? active;
  bool busy = true;
  @override
  void initState() {
    super.initState();
    _request(null);
  }

  Future<void> _request(bool? value) async {
    bool? result;
    try {
      result = await widget.service.privateAuthor(
        widget.owner,
        widget.did,
        subscribed: value,
      );
    } catch (_) {
      // The server may have accepted a timed-out write. Read again before retrying.
      result = null;
    }
    if (mounted) {
      setState(() {
        active = result;
        busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final label = active == null
        ? context.uiCopy(zh: '重新載入追蹤狀態', en: 'Retry private follow status')
        : active!
        ? context.uiCopy(zh: '取消私人追蹤', en: 'Stop private follow')
        : context.uiCopy(zh: '私人追蹤', en: 'Follow privately');
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        children: [
          OutlinedButton(
            onPressed: busy
                ? null
                : () {
                    setState(() => busy = true);
                    _request(active == null ? null : !active!);
                  },
            child: busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(label),
          ),
          Text(
            context.uiCopy(
              zh: '只加入你的首頁，不公開、不通知對方。',
              en: 'Only on your home feed. No notification is sent.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}

/// Verification is not an endorsement of a post or a public legal identity.
class V3VerificationBadge extends StatelessWidget {
  const V3VerificationBadge({
    super.key,
    required this.tier,
    this.compact = false,
  });

  final V3TrustTier tier;
  final bool compact;

  static Color color(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark
      ? const Color(0xFF80BFFF)
      : const Color(0xFF1769AA);

  @override
  Widget build(BuildContext context) {
    final level = tier.level;
    if (level == 0) {
      return Text(
        context.uiCopy(zh: '基本帳號', en: 'Basic account'),
        key: const Key('v3_badge_lv0'),
        style: Theme.of(context).textTheme.labelSmall,
      );
    }
    final label = level == 2
        ? context.uiCopy(zh: '進階驗證 · Lv.2', en: 'Advanced verification · Lv.2')
        : context.uiCopy(zh: '帳號驗證 · Lv.1', en: 'Account verification · Lv.1');
    final explanation = level == 2
        ? context.uiCopy(
            zh: '已完成證件驗證與重複帳號檢查，不公開證件身分，也不代表內容獲得背書。',
            en: 'Document verification and duplicate-account checks completed. Legal identity is not public, and posts are not endorsed.',
          )
        : context.uiCopy(
            zh: '已完成防濫用帳號驗證（Google、GitHub 或門號），不代表已完成證件驗證，也不保證一人一號。',
            en: 'Anti-abuse account verification completed through Google, GitHub or a phone number. This is not document verification or a guarantee of one account per person.',
          );
    return Tooltip(
      key: Key('v3_badge_lv$level'),
      message: '$label\n$explanation',
      excludeFromSemantics: true,
      triggerMode: TooltipTriggerMode.tap,
      child: Semantics(
        label: '$label. $explanation',
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                level == 2 ? Icons.verified : Icons.verified_outlined,
                size: compact ? 18 : 20,
                color: level == 2
                    ? color(context)
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              if (!compact) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The existing filter selects Lv.2; do not silently broaden it to Lv.1.
class V3VerifiedFilter extends StatelessWidget {
  const V3VerifiedFilter({
    super.key,
    required this.selected,
    required this.onSelected,
  });
  final bool selected;
  final ValueChanged<bool> onSelected;

  @override
  Widget build(BuildContext context) => FilterChip(
    avatar: Icon(
      Icons.verified,
      size: 18,
      color: V3VerificationBadge.color(context),
    ),
    label: Text(context.uiCopy(zh: '僅看已驗證', en: 'Verified only')),
    tooltip: context.uiCopy(
      zh: '僅顯示完成進階驗證（Lv.2）的帳號所發布的內容。',
      en: 'Only show posts from accounts with advanced verification (Lv.2).',
    ),
    selected: selected,
    onSelected: onSelected,
  );
}

class V3PostCard extends StatelessWidget {
  const V3PostCard({
    super.key,
    required this.item,
    this.onTap,
    this.expanded = false,
    this.service,
    this.onReply,
    this.onAuthor,
    this.boardLabel,
  });
  final AppViewTimelineItem item;
  final VoidCallback? onTap;
  final bool expanded;
  final V3ThinClientService? service;
  final VoidCallback? onReply;
  final VoidCallback? onAuthor;
  final String? boardLabel;

  @override
  Widget build(BuildContext context) => service == null
      ? _card(context)
      : ListenableBuilder(
          listenable: service!,
          builder: (context, _) => service!.isAuthorBlocked(item.authorDid)
              ? const SizedBox.shrink()
              : _card(context),
        );

  Widget _card(BuildContext context) {
    final theme = Theme.of(context);
    final title = (item.payload['title'] as String? ?? '').trim();
    final body =
        (item.payload['content'] ??
                item.payload['body'] ??
                item.payload['text'] ??
                '')
            .toString();
    final author =
        item.authorDisplayName ??
        item.authorHandle ??
        context.uiCopy(zh: 'Elix 使用者', en: 'Elix member');
    final time = item.createdAt?.toLocal();
    return Material(
      color: theme.colorScheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: theme.colorScheme.outlineVariant, width: .5),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  CircleAvatar(
                    radius: 16,
                    backgroundColor: theme.colorScheme.primary.withValues(
                      alpha: .1,
                    ),
                    child: Text(
                      author.characters.firstOrNull?.toUpperCase() ?? 'E',
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: InkWell(
                            onTap: onAuthor,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 44),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                widthFactor: 1,
                                child: Text(
                                  author,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelLarge,
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (V3TrustTier.fromReputationTier(
                              item.authorReputationTier,
                            ).level >
                            0) ...[
                          const SizedBox(width: 4),
                          V3VerificationBadge(
                            tier: V3TrustTier.fromReputationTier(
                              item.authorReputationTier,
                            ),
                            compact: true,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (service != null)
                    V3SafetyActions(service: service!, item: item),
                ],
              ),
              if (boardLabel != null) ...[
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.grid_view_outlined,
                      size: 14,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        '${context.uiCopy(zh: '看板', en: 'Board')} · $boardLabel',
                        key: Key('v3_post_board_${item.entityId}'),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (title.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  title,
                  maxLines: expanded ? null : 3,
                  overflow: expanded ? null : TextOverflow.ellipsis,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    height: 1.7,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
              if (body.isNotEmpty) ...[
                const SizedBox(height: 12),
                if (expanded)
                  SelectableText(
                    body,
                    style: theme.textTheme.bodyLarge?.copyWith(height: 1.8),
                  )
                else
                  Text(
                    body,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge?.copyWith(height: 1.7),
                  ),
              ],
              const SizedBox(height: 16),
              Wrap(
                spacing: 14,
                runSpacing: 6,
                children: [
                  if (time != null)
                    Text(
                      '${time.month.toString().padLeft(2, '0')}.${time.day.toString().padLeft(2, '0')} · ${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}',
                      style: theme.textTheme.labelSmall,
                    ),
                ],
              ),
              V3ReactionActions(
                key: ValueKey(
                  '${item.entityType}:${item.entityId}:${service?.account?.did}',
                ),
                item: item,
                service: service,
                onReply: onReply ?? onTap,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class V3EmptyState extends StatelessWidget {
  const V3EmptyState({
    super.key,
    required this.title,
    required this.message,
    this.action,
  });
  final String title;
  final String message;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 48),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const AnsibleMark(size: 36),
        const SizedBox(height: 20),
        Text(
          title,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 10),
        Text(
          message,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(height: 1.7),
        ),
        if (action != null) ...[const SizedBox(height: 22), action!],
      ],
    ),
  );
}
