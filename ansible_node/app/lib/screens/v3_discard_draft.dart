import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../services/v3_draft_sync_controller.dart';

enum V3DraftCloseAction { keepWriting, keepDraftAndClose, discard }

enum V3DraftConflictChoice { keepBoth, useServer, keepLocal }

enum V3LogoutDraftAction { cancel, keepEncrypted, discard }

enum V3DraftCloseSync { localOnly, active, inactive }

Future<V3DraftCloseAction?> confirmCloseDraft(
  BuildContext context, {
  bool guest = false,
  V3DraftCloseSync encryptedSync = V3DraftCloseSync.localOnly,
}) => showDialog<V3DraftCloseAction>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(context.uiCopy(zh: '離開這份草稿？', en: 'Leave this draft?')),
    content: Text(
      context.uiCopy(
        zh: guest
            ? '登入後才能保留草稿。離開會捨棄目前內容。'
            : switch (encryptedSync) {
                V3DraftCloseSync.active => '保留的草稿會端對端加密，並自動同步。捨棄後無法復原。',
                V3DraftCloseSync.inactive => '保留的草稿會加密儲存在這台裝置，目前未同步。捨棄後無法復原。',
                V3DraftCloseSync.localOnly => '保留的草稿會加密儲存在這台裝置。捨棄後無法復原。',
              },
        en: guest
            ? 'Sign in to save drafts. Leaving discards your text.'
            : switch (encryptedSync) {
                V3DraftCloseSync.active => 'Kept drafts are end-to-end encrypted and sync automatically. Discarding a draft permanently deletes it.',
                V3DraftCloseSync.inactive => 'Kept drafts are encrypted on this device and are not currently syncing. Discarding a draft permanently deletes it.',
                V3DraftCloseSync.localOnly => 'Kept drafts are encrypted on this device. Discarding a draft permanently deletes it.',
              },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, V3DraftCloseAction.keepWriting),
        child: Text(context.uiCopy(zh: '繼續撰寫', en: 'Keep writing')),
      ),
      if (!guest)
        TextButton(
          key: const Key('v3_keep_draft_close'),
          onPressed: () =>
              Navigator.pop(context, V3DraftCloseAction.keepDraftAndClose),
          child: Text(context.l10n.draftKeepAndClose),
        ),
      TextButton(
        key: const Key('v3_discard_draft'),
        onPressed: () => Navigator.pop(context, V3DraftCloseAction.discard),
        child: Text(context.uiCopy(zh: '捨棄草稿', en: 'Discard')),
      ),
    ],
  ),
);

/// Backward-compatible helper for callers expecting a bool discard result.
Future<bool?> confirmDiscardDraft(BuildContext context) async {
  final action = await confirmCloseDraft(context);
  return switch (action) {
    V3DraftCloseAction.discard => true,
    V3DraftCloseAction.keepWriting => false,
    V3DraftCloseAction.keepDraftAndClose => false,
    null => null,
  };
}

/// 409 conflict resolution dialog with "Keep both" as the default primary action.
Future<V3DraftConflictChoice?> showV3DraftConflictDialog(
  BuildContext context, {
  required String localPreview,
  required String serverPreview,
}) => showDialog<V3DraftConflictChoice>(
  context: context,
  barrierDismissible: false,
  builder: (context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(context.l10n.draftConflictTitle),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(context.l10n.draftConflictBody),
              const SizedBox(height: 12),
              Text(
                context.uiCopy(zh: '這台裝置', en: 'This device'),
                style: theme.textTheme.labelMedium,
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  localPreview.isEmpty ? '—' : localPreview,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                context.uiCopy(zh: '伺服器版本', en: 'Server version'),
                style: theme.textTheme.labelMedium,
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  serverPreview.isEmpty ? '—' : serverPreview,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const Key('v3_draft_conflict_use_server'),
          onPressed: () =>
              Navigator.pop(context, V3DraftConflictChoice.useServer),
          child: Text(context.l10n.draftConflictUseServer),
        ),
        TextButton(
          key: const Key('v3_draft_conflict_keep_local'),
          onPressed: () =>
              Navigator.pop(context, V3DraftConflictChoice.keepLocal),
          child: Text(context.l10n.draftConflictKeepLocal),
        ),
        FilledButton(
          key: const Key('v3_draft_conflict_keep_both'),
          onPressed: () =>
              Navigator.pop(context, V3DraftConflictChoice.keepBoth),
          child: Text(context.l10n.draftConflictKeepBoth),
        ),
      ],
    );
  },
);

/// Logout confirmation when unsynced local drafts remain (spec v0.3 §6.1).
Future<V3LogoutDraftAction?> showV3LogoutDraftsDialog(BuildContext context) =>
    showDialog<V3LogoutDraftAction>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.draftLogoutUnsyncedTitle),
        content: Text(context.l10n.draftLogoutUnsyncedBody),
        actions: [
          TextButton(
            key: const Key('v3_logout_draft_cancel'),
            onPressed: () => Navigator.pop(context, V3LogoutDraftAction.cancel),
            child: Text(context.uiCopy(zh: '取消', en: 'Cancel')),
          ),
          TextButton(
            key: const Key('v3_logout_draft_discard'),
            onPressed: () =>
                Navigator.pop(context, V3LogoutDraftAction.discard),
            child: Text(context.l10n.draftLogoutDiscard),
          ),
          FilledButton(
            key: const Key('v3_logout_draft_keep'),
            onPressed: () =>
                Navigator.pop(context, V3LogoutDraftAction.keepEncrypted),
            child: Text(context.l10n.draftLogoutKeepEncrypted),
          ),
        ],
      ),
    );

/// Compact Apple-design draft status indicator shared by public & reply composers.
class V3DraftStatusStrip extends StatelessWidget {
  const V3DraftStatusStrip({
    super.key,
    required this.controller,
    this.onRetrySync,
    this.onResolveConflict,
    this.onRetryPublish,
    this.onSaveAsNew,
    this.onDiscardUndecryptable,
  });

  final V3DraftSyncController controller;
  final VoidCallback? onRetrySync;
  final VoidCallback? onResolveConflict;
  final VoidCallback? onRetryPublish;
  final VoidCallback? onSaveAsNew;
  final VoidCallback? onDiscardUndecryptable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final state = controller.state;

    if (state == V3DraftSyncState.idle && controller.localPersisted) {
      return const SizedBox.shrink();
    }

    IconData icon = Icons.cloud_done_outlined;
    Color color = theme.colorScheme.onSurfaceVariant;
    String label = '';
    Widget? action;

    switch (state) {
      case V3DraftSyncState.restoring:
      case V3DraftSyncState.saving:
        icon = Icons.sync;
        label = l10n.draftStatusSaving;
      case V3DraftSyncState.saved:
        icon = controller.isServerSyncActive
            ? Icons.cloud_done_outlined
            : Icons.lock_outline;
        label = controller.isServerSyncActive
            ? l10n.draftStatusSaved
            : l10n.draftStatusLocalOnly;
      case V3DraftSyncState.editing:
        icon = Icons.lock_outline;
        label = controller.isServerSyncActive
            ? l10n.draftStatusSaving
            : l10n.draftStatusLocalOnly;
      case V3DraftSyncState.offline:
        icon = Icons.cloud_off_outlined;
        label = l10n.draftStatusOffline;
        if (onRetrySync != null) {
          action = TextButton(
            key: const Key('v3_draft_retry_sync'),
            onPressed: onRetrySync,
            child: Text(l10n.draftRetryAction),
          );
        }
      case V3DraftSyncState.saveFailed:
        icon = Icons.error_outline;
        color = theme.colorScheme.error;
        label = controller.errorCode == 'draft_too_large'
            ? l10n.draftStatusNearLimit
            : l10n.draftStatusSaveFailed;
        if (onRetrySync != null && controller.errorCode != 'invalid_origin') {
          action = TextButton(
            key: const Key('v3_draft_retry_sync'),
            onPressed: onRetrySync,
            child: Text(l10n.draftRetryAction),
          );
        }
      case V3DraftSyncState.authRequired:
        icon = Icons.lock_person_outlined;
        color = theme.colorScheme.error;
        label = context.uiCopy(
          zh: '需要重新登入才能同步草稿（已保留本機副本）',
          en: 'Sign in again to sync drafts (saved locally)',
        );
      case V3DraftSyncState.locked:
        icon = Icons.key_outlined;
        label = l10n.draftStatusLocked;
      case V3DraftSyncState.undecryptable:
        icon = Icons.no_encryption_gmailerrorred_outlined;
        color = theme.colorScheme.error;
        label = l10n.draftStatusUndecryptable;
        if (onDiscardUndecryptable != null) {
          action = TextButton(
            key: const Key('v3_draft_discard_undecryptable'),
            onPressed: onDiscardUndecryptable,
            child: Text(context.uiCopy(zh: '捨棄草稿', en: 'Discard')),
          );
        }
      case V3DraftSyncState.conflict:
        icon = Icons.call_split_outlined;
        color = theme.colorScheme.error;
        label = l10n.draftConflictTitle;
        if (onResolveConflict != null) {
          action = TextButton(
            key: const Key('v3_draft_resolve_conflict'),
            onPressed: onResolveConflict,
            child: Text(context.uiCopy(zh: '解決衝突', en: 'Resolve')),
          );
        }
      case V3DraftSyncState.publishUnknown:
        icon = Icons.help_outline;
        color = theme.colorScheme.error;
        label = l10n.draftPublishUnknown;
        if (onRetryPublish != null) {
          action = FilledButton.tonal(
            key: const Key('v3_draft_retry_publish'),
            onPressed: onRetryPublish,
            child: Text(l10n.draftRetryPublish),
          );
        }
      case V3DraftSyncState.published:
        if (controller.errorCode == 'draft_published') {
          icon = Icons.check_circle_outline;
          label = l10n.draftStatusPublished;
          if (onSaveAsNew != null && controller.plaintext.hasUserText) {
            action = TextButton(
              key: const Key('v3_draft_save_as_new'),
              onPressed: onSaveAsNew,
              child: Text(l10n.draftSaveAsNew),
            );
          }
        } else {
          return const SizedBox.shrink();
        }
      case V3DraftSyncState.idle:
      case V3DraftSyncState.publishing:
      case V3DraftSyncState.publishFailed:
      case V3DraftSyncState.discarding:
      case V3DraftSyncState.discarded:
        if (!controller.localPersisted) {
          icon = Icons.warning_amber_outlined;
          color = theme.colorScheme.error;
          label = context.uiCopy(
            zh: '本機儲存暫時無法使用，請保持此頁並重試。',
            en: 'Local storage unavailable. Keep this page open and retry.',
          );
        } else if (controller.isNearSizeLimit) {
          icon = Icons.info_outline;
          label = l10n.draftStatusNearLimit;
        } else {
          return const SizedBox.shrink();
        }
    }

    if (controller.isGuest) {
      label = context.uiCopy(zh: '登入後才能保留草稿', en: 'Sign in to save drafts');
    } else if (!controller.localPersisted && !controller.isLockedForPublish) {
      icon = Icons.warning_amber_outlined;
      color = theme.colorScheme.error;
      label = context.uiCopy(
        zh: '無法儲存草稿，請勿關閉此頁。',
        en: 'Draft could not be saved. Keep this page open.',
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 6),
      child: Row(
        key: const Key('v3_draft_status_strip'),
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
          if (action != null) action,
        ],
      ),
    );
  }
}
