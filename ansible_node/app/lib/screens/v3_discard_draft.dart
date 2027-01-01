import 'package:flutter/material.dart';

import '../l10n/app_l10n.dart';
import '../l10n/drafts_copy.dart';
import '../services/v3_draft_sync_controller.dart';

enum V3DraftCloseAction { keepWriting, keepDraftAndClose, discard }

enum V3DraftConflictChoice { keepBoth, useServer, keepLocal }

enum V3LogoutDraftAction { cancel, keepEncrypted, discard }

Future<V3DraftCloseAction?> confirmCloseDraft(
  BuildContext context, {
  bool guest = false,
}) => showDialog<V3DraftCloseAction>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(context.draftsCopy('drafts.close.title')),
    content: Text(
      context.draftsCopy(
        guest ? 'drafts.close.guest' : 'drafts.close.keepBody',
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, V3DraftCloseAction.keepWriting),
        child: Text(context.draftsCopy('drafts.close.keepWriting')),
      ),
      if (!guest)
        TextButton(
          key: const Key('v3_keep_draft_close'),
          onPressed: () =>
              Navigator.pop(context, V3DraftCloseAction.keepDraftAndClose),
          child: Text(context.draftsCopy('drafts.close.keepAndClose')),
        ),
      TextButton(
        key: const Key('v3_discard_draft'),
        onPressed: () => Navigator.pop(context, V3DraftCloseAction.discard),
        child: Text(context.draftsCopy('drafts.close.discard')),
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

enum V3LogoutRecoveryState { configured, missing, unknown }

/// Confirmation before logout deletes the local draft key.
/// Returns false when the user cancels.
Future<bool> showV3LogoutWarning(
  BuildContext context, {
  required V3LogoutRecoveryState recovery,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const Key('v3_logout_warning'),
      title: Text(context.draftsCopy('drafts.logout.title')),
      content: Text(_logoutWarning(context, recovery)),
      actions: [
        TextButton(
          key: const Key('v3_logout_warning_cancel'),
          onPressed: () => Navigator.pop(context, false),
          child: Text(context.draftsCopy('drafts.action.cancel')),
        ),
        FilledButton(
          key: const Key('v3_logout_warning_confirm'),
          onPressed: () => Navigator.pop(context, true),
          child: Text(context.draftsCopy('drafts.logout.confirm')),
        ),
      ],
    ),
  );
  return result == true;
}

String _logoutWarning(BuildContext context, V3LogoutRecoveryState recovery) {
  final body = context.draftsCopy('drafts.logout.body');
  return switch (recovery) {
    V3LogoutRecoveryState.configured => body,
    V3LogoutRecoveryState.missing => [
      body,
      context.draftsCopy('drafts.logout.noCode'),
    ].join('\n\n'),
    V3LogoutRecoveryState.unknown => [
      body,
      context.draftsCopy('drafts.logout.unknown'),
    ].join('\n\n'),
  };
}

/// Logout confirmation when unsynced local drafts remain (spec v0.3 §6.1).
Future<V3LogoutDraftAction?> showV3LogoutDraftsDialog(
  BuildContext context, {
  V3LogoutRecoveryState? recovery,
}) => showDialog<V3LogoutDraftAction>(
  context: context,
  barrierDismissible: false,
  builder: (context) => AlertDialog(
    title: Text(context.l10n.draftLogoutUnsyncedTitle),
    content: SingleChildScrollView(
      child: Text(
        recovery == null
            ? context.l10n.draftLogoutUnsyncedBody
            : '${context.l10n.draftLogoutUnsyncedBody}\n\n${_logoutWarning(context, recovery)}',
      ),
    ),
    actions: [
      TextButton(
        key: const Key('v3_logout_draft_cancel'),
        onPressed: () => Navigator.pop(context, V3LogoutDraftAction.cancel),
        child: Text(context.draftsCopy('drafts.action.cancel')),
      ),
      TextButton(
        key: const Key('v3_logout_draft_discard'),
        onPressed: () => Navigator.pop(context, V3LogoutDraftAction.discard),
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
    this.showSyncExplanation = false,
    this.syncUnavailable = false,
  });

  final V3DraftSyncController controller;
  final bool showSyncExplanation;
  final bool syncUnavailable;
  final VoidCallback? onRetrySync;
  final VoidCallback? onResolveConflict;
  final VoidCallback? onRetryPublish;
  final VoidCallback? onSaveAsNew;
  final VoidCallback? onDiscardUndecryptable;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    String d(String key) => context.draftsCopy(key);
    final state = controller.state;

    if (state == V3DraftSyncState.idle &&
        controller.localPersisted &&
        !showSyncExplanation) {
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
        label = d(
          state == V3DraftSyncState.saving && controller.isServerSyncActive
              ? 'drafts.status.saving'
              : 'drafts.status.notSynced',
        );
        if (controller.isPrivateDraft ||
            (!controller.isServerSyncActive && !syncUnavailable)) {
          label = d('drafts.status.localOnly');
        }
      case V3DraftSyncState.saved:
        icon = controller.isServerSyncActive
            ? Icons.cloud_done_outlined
            : Icons.lock_outline;
        if (controller.isServerSyncActive &&
            !controller.isDirty &&
            controller.baseRevision > 0) {
          label = d('drafts.status.synced');
        } else if (controller.isServerSyncActive || syncUnavailable) {
          label = d('drafts.status.notSynced');
        } else {
          label = d('drafts.status.localOnly');
        }
      case V3DraftSyncState.editing:
        icon = Icons.lock_outline;
        label = d(
          controller.isServerSyncActive || syncUnavailable
              ? 'drafts.status.notSynced'
              : 'drafts.status.localOnly',
        );
      case V3DraftSyncState.offline:
        icon = Icons.cloud_off_outlined;
        label = d('drafts.status.offline');
        if (onRetrySync != null) {
          action = TextButton(
            key: const Key('v3_draft_retry_sync'),
            onPressed: onRetrySync,
            child: Text(d('drafts.action.retry')),
          );
        }
      case V3DraftSyncState.saveFailed:
        icon = Icons.error_outline;
        color = theme.colorScheme.error;
        label = controller.errorCode == 'draft_too_large'
            ? l10n.draftStatusNearLimit
            : controller.localPersisted
            ? d('drafts.status.syncFailed')
            : d('drafts.status.saveFailedLocal');
        if (onRetrySync != null && controller.errorCode != 'invalid_origin') {
          action = TextButton(
            key: const Key('v3_draft_retry_sync'),
            onPressed: onRetrySync,
            child: Text(d('drafts.action.retry')),
          );
        }
      case V3DraftSyncState.authRequired:
        icon = Icons.lock_person_outlined;
        color = theme.colorScheme.error;
        label = d('drafts.status.authRequired');
      case V3DraftSyncState.locked:
        icon = Icons.key_outlined;
        label = d('drafts.status.locked');
      case V3DraftSyncState.undecryptable:
        icon = Icons.no_encryption_gmailerrorred_outlined;
        color = theme.colorScheme.error;
        label = d('drafts.status.undecryptable');
        if (onDiscardUndecryptable != null) {
          action = TextButton(
            key: const Key('v3_draft_discard_undecryptable'),
            onPressed: onDiscardUndecryptable,
            child: Text(d('drafts.close.discard')),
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
              child: Text(d('drafts.action.saveAsNew')),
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
          label = d('drafts.status.localUnavailable');
        } else if (controller.isNearSizeLimit) {
          icon = Icons.info_outline;
          label = l10n.draftStatusNearLimit;
        } else if (showSyncExplanation && state == V3DraftSyncState.idle) {
          icon = Icons.lock_outline;
          label = d(
            controller.isServerSyncActive
                ? 'drafts.status.notSynced'
                : syncUnavailable
                ? 'drafts.status.notSynced'
                : 'drafts.status.localOnly',
          );
        } else {
          return const SizedBox.shrink();
        }
    }

    if (controller.isGuest) {
      label = d('drafts.status.guest');
    } else if (!controller.localPersisted && !controller.isLockedForPublish) {
      icon = Icons.warning_amber_outlined;
      color = theme.colorScheme.error;
      label = d('drafts.status.saveFailedLocal');
    }
    final text = Text(
      label,
      style: theme.textTheme.bodySmall?.copyWith(color: color),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 6),
      child: Row(
        key: const Key('v3_draft_status_strip'),
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 6),
          Expanded(
            child: showSyncExplanation
                ? InkWell(
                    key: const Key('v3_draft_status_details'),
                    onTap: () => _showDetails(context),
                    child: Row(
                      children: [
                        Flexible(child: text),
                        const SizedBox(width: 4),
                        Icon(Icons.info_outline, size: 14, color: color),
                      ],
                    ),
                  )
                : text,
          ),
          if (action != null) action,
        ],
      ),
    );
  }

  Future<void> _showDetails(BuildContext context) => showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      key: const Key('v3_draft_privacy_dialog'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              dialogContext.draftsCopy(
                controller.isGuest
                    ? 'drafts.privacy.guest'
                    : controller.isServerSyncActive
                    ? 'drafts.privacy.syncedDetail'
                    : 'drafts.privacy.localDetail',
              ),
            ),
            if (!controller.isGuest) ...[
              const SizedBox(height: 8),
              ExpansionTile(
                key: const Key('v3_draft_composer_metadata'),
                tilePadding: EdgeInsets.zero,
                title: Text(
                  dialogContext.draftsCopy('drafts.privacy.metadataTitle'),
                ),
                children: [
                  Text(dialogContext.draftsCopy('drafts.privacy.metadata')),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (controller.state == V3DraftSyncState.undecryptable &&
            onSaveAsNew != null)
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              onSaveAsNew!();
            },
            child: Text(dialogContext.draftsCopy('drafts.action.saveAsNew')),
          ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(MaterialLocalizations.of(dialogContext).closeButtonLabel),
        ),
      ],
    ),
  );
}
