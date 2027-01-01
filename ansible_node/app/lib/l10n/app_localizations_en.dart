// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Elix';

  @override
  String get settingsTitle => 'SETTINGS';

  @override
  String get done => 'Done';

  @override
  String get localIdentity => 'Local Identity';

  @override
  String get localDid => 'Local DID';

  @override
  String get edit => 'Edit';

  @override
  String get identityAndDevice => 'Identity & Device';

  @override
  String get wallet => 'Wallet';

  @override
  String get walletSubtitleEmpty => 'No credentials';

  @override
  String walletSubtitleCount(int count) {
    return '$count credentials';
  }

  @override
  String get empty => 'Empty';

  @override
  String get sync => 'Sync';

  @override
  String get syncSubtitle => 'Elix Relay settings';

  @override
  String get configured => 'Settings';

  @override
  String get accessAudit => 'Access & Audit';

  @override
  String get accessAuditSubtitle => 'Who can see which identity';

  @override
  String get noSuspiciousAccess => '0 suspicious';

  @override
  String get language => 'Language';

  @override
  String get languageSubtitle => 'Choose the app interface language';

  @override
  String get systemDefault => 'System default';

  @override
  String get daily => 'Daily';

  @override
  String get inbox => 'Inbox';

  @override
  String get inboxSubtitle => 'Circle replies, new members, sync';

  @override
  String get notifications => 'Notifications';

  @override
  String get notificationsSubtitle => 'Decide what can interrupt you';

  @override
  String get light => 'Light';

  @override
  String get readingPreferences => 'Reading Preferences';

  @override
  String get readingPreferencesSubtitle => 'Text size, line height, theme';

  @override
  String get defaultValue => 'Default';

  @override
  String get boundaries => 'Boundaries';

  @override
  String get lock => 'Lock';

  @override
  String get lockSubtitle => 'Turn the app into a blank cover';

  @override
  String get off => 'Off';

  @override
  String get backupRestore => 'Backup & Restore';

  @override
  String get backupRestoreSubtitle => 'Passphrase, new device migration';

  @override
  String get notSet => 'Not set';

  @override
  String get blockedList => 'Blocked List';

  @override
  String get blockedListSubtitle =>
      'You cannot see them, and they cannot see you';

  @override
  String get about => 'About Elix';

  @override
  String get aboutSubtitle => 'A signal across stellar distance';

  @override
  String get manual => 'Manual';

  @override
  String get signOutDevice => 'Sign out of this device';

  @override
  String get signOutSubtitle => 'Keep data; passkey required next time';

  @override
  String get languagePickerTitle => 'Language';

  @override
  String get languageSystemDescription => 'Use this device\'s language setting';

  @override
  String get feedAll => 'Feed';

  @override
  String get feedFollowing => 'Following';

  @override
  String get feedBoards => 'Boards';

  @override
  String get searchBack => '← Meadow';

  @override
  String get clear => 'Clear';

  @override
  String get searchHint => 'Search ideas, notes, discussions';

  @override
  String get searchScopeAll => 'All';

  @override
  String get searchScopeMy => 'My';

  @override
  String get searchScopeCircle => 'Circle';

  @override
  String get searchScopePublic => 'Public';

  @override
  String searchResultCount(int count) {
    return 'Found $count mentions';
  }

  @override
  String get searchSortRelevant => '↓ Relevant';

  @override
  String notesSectionCount(int count) {
    return 'Notes · $count';
  }

  @override
  String murmursSectionCount(int count) {
    return 'Ideas · $count';
  }

  @override
  String threadsSectionCount(int count) {
    return 'Threads · $count';
  }

  @override
  String get noNotesYet => 'No notes yet';

  @override
  String get noMatchingNotes => 'No matching notes';

  @override
  String get noMurmursYet => 'No ideas yet';

  @override
  String get noMatchingMurmurs => 'No matching ideas';

  @override
  String get noThreadsYet => 'No threads yet';

  @override
  String get noMatchingThreads => 'No matching threads';

  @override
  String get murmurTitle => 'IDEA';

  @override
  String get local => 'Local';

  @override
  String get send => 'Send';

  @override
  String get murmurPrompt => 'What half-formed thing\nis on your mind?';

  @override
  String get murmurPrivateHint =>
      'A sentence, an instinct, an unresolved question all fit here. No one else will see it.';

  @override
  String get murmurSyncHint =>
      'A sentence, an instinct, an unresolved question all fit here. This one will be marked syncable.';

  @override
  String get murmurInputHint => 'What I have been thinking about lately is';

  @override
  String get murmurPrivateVisibilityHint => 'Only for me';

  @override
  String get murmurUnlistedVisibilityHint => 'Syncable but unlisted';

  @override
  String get murmurPublicVisibilityHint => 'Publish publicly';

  @override
  String get looseMurmurs => 'Loose';

  @override
  String get looseMurmursEmpty => 'Sent ideas stay here first.';

  @override
  String get sent => 'Sent';

  @override
  String get deletedMurmur => 'Idea deleted';

  @override
  String get unused => 'Unused';

  @override
  String referenceCount(int count) {
    return '$count references';
  }

  @override
  String get search => 'Search';

  @override
  String get settingsNav => 'Settings';

  @override
  String get publicIdentity => 'Public identity';

  @override
  String get murmurTab => 'Idea';

  @override
  String get notesTab => 'Notes';

  @override
  String get discussionsTab => 'Boards';

  @override
  String get discussionsTabCompact => 'Boards';

  @override
  String get networkOnline => 'Online';

  @override
  String get networkOffline => 'Offline';

  @override
  String get networkChecking => 'Checking';

  @override
  String get workingNotes => 'Working Notes';

  @override
  String get newest => 'Newest';

  @override
  String get oldest => 'Oldest';

  @override
  String get newNote => 'New Note';

  @override
  String get drawInAction => '↗ Draw in';

  @override
  String get noLooseMurmursYet => 'No loose ideas yet.';

  @override
  String get lineage => 'Lineage';

  @override
  String get noteCreated => 'Note created';

  @override
  String get cancel => 'Cancel';

  @override
  String get draftLocal => 'Draft stays local';

  @override
  String get editing => 'Editing';

  @override
  String get noteTitleHint => 'Note title';

  @override
  String get noteTitleRequired => 'Enter a title';

  @override
  String get noteBodyHint => 'Keep writing, or drag a idea in from below...';

  @override
  String get noteBodyRequired => 'Enter note body';

  @override
  String get noteSubjectLabel => 'this note';

  @override
  String get drawIn => 'Draw in';

  @override
  String get noMurmursToDraw => 'No ideas to draw in yet.';

  @override
  String get noNotesDescription =>
      'Ideas stay loose locally first; when they start to connect, shape them into a note.';

  @override
  String get noteUpdated => 'Note updated';

  @override
  String get visibilityUpdated => 'Visibility updated';

  @override
  String get lineageDescription =>
      'Notes shaped from ideas keep their source lineage here.';

  @override
  String get notePrivateSummary => 'No one else can see this yet';

  @override
  String get noteNostrSummary => 'Publishing sends this to Nostr relays';

  @override
  String get noteActivityPubSummary =>
      'Publishing sends this to the ActivityPub relay';

  @override
  String get noteBothSummary =>
      'Publishing sends this to Nostr relays and the ActivityPub relay';

  @override
  String get noteLocalPublicSummary => 'Public state, but not sent yet';

  @override
  String get createDiscussion => 'Create Discussion';

  @override
  String get chooseHostedBoard => 'Choose board';

  @override
  String get hostedBoardMissing => 'Join or create an Elix Relay board first';

  @override
  String get hostedBoardRequired => 'Choose a board';

  @override
  String get titleLabel => 'Title';

  @override
  String get discussionTitleHint => 'Enter discussion title';

  @override
  String get titleRequired => 'Title is required';

  @override
  String get contentLabel => 'Content';

  @override
  String get discussionContentHint => 'Enter discussion content';

  @override
  String get contentRequired => 'Content is required';

  @override
  String get create => 'Create';

  @override
  String get uncategorized => 'Uncategorized';

  @override
  String get addForumHostFirst =>
      'Add an Elix Relay in Sync settings first. Discussion boards are created by Elix Relays.';

  @override
  String syncedPublicCount(int count) {
    return 'Synced $count public items';
  }

  @override
  String get publicQueuedRelayFailed =>
      'Public content was queued, but relay publishing failed';

  @override
  String get noWritableNostrRelay => 'No writable Nostr relay is configured';

  @override
  String syncFailedMessage(String error) {
    return 'Sync failed: $error';
  }

  @override
  String get justNow => 'Just now';

  @override
  String minutesAgo(int count) {
    return '$count minutes ago';
  }

  @override
  String hoursAgo(int count) {
    return '$count hours ago';
  }

  @override
  String daysAgo(int count) {
    return '$count days ago';
  }

  @override
  String get circleSection => 'Circle';

  @override
  String get allActivity => 'All Activity';

  @override
  String boardCount(int count) {
    return '$count boards';
  }

  @override
  String get manageSubscriptions => 'Manage Subscriptions';

  @override
  String get newPost => 'New Post';

  @override
  String get addBoardTooltip => 'Add Board';

  @override
  String get newDiscussion => 'New Board Thread';

  @override
  String get createNewDiscussion => 'Create Board Thread';

  @override
  String get boardsShort => 'Boards';

  @override
  String get manageBoardsShort => 'Manage Boards';

  @override
  String get aiAssistant => 'AI Assistant';

  @override
  String get aiSummary => 'AI Summary';

  @override
  String get noPostsYet => 'No feed posts yet';

  @override
  String get subscribe => 'Subscribe';

  @override
  String get discussionAreaTitle => 'Feed';

  @override
  String get feedSocialIdentitySubtitle =>
      'Notes and Ideas are personal posts. People who follow you see them in their feed; boards add shared discussions.';

  @override
  String get publicOpen => 'People + Boards';

  @override
  String get noContentYet => '(No content yet)';

  @override
  String commentsCount(int count) {
    return '$count comments';
  }

  @override
  String get manageBoards => 'Manage Boards';

  @override
  String get noBoardsYet => 'No boards yet';

  @override
  String get deleteBoard => 'Delete Board';

  @override
  String deleteBoardConfirm(String title) {
    return 'Delete \"$title\"? This cannot be undone.';
  }

  @override
  String get delete => 'Delete';

  @override
  String get close => 'Close';

  @override
  String get addBoard => 'Add Board';

  @override
  String get draftStatusSaving => 'Saving draft…';

  @override
  String get draftStatusSaved => 'Draft saved';

  @override
  String get draftStatusLocalOnly => 'Saved on this device only';

  @override
  String get draftStatusOffline => 'Offline · saved on this device';

  @override
  String get draftStatusSaveFailed => 'Could not sync draft';

  @override
  String get draftStatusLocked => 'Drafts locked · unlock to sync';

  @override
  String get draftStatusUndecryptable => 'Unable to decrypt this draft';

  @override
  String get draftStatusPublished => 'This draft has already been published';

  @override
  String get draftStatusNearLimit => 'Draft is close to the size limit';

  @override
  String get draftRetryAction => 'Retry';

  @override
  String get draftSaveAsNew => 'Save as new draft';

  @override
  String get draftKeepAndClose => 'Keep draft & close';

  @override
  String get draftConflictTitle => 'Newer draft on another device';

  @override
  String get draftConflictBody =>
      'This draft was updated elsewhere. Choose which version to keep.';

  @override
  String get draftConflictKeepBoth => 'Keep both';

  @override
  String get draftConflictUseServer => 'Use server version';

  @override
  String get draftConflictKeepLocal => 'Keep this device\'s version';

  @override
  String get draftPublishUnknown =>
      'Could not confirm whether your post was published. Retry with the same request?';

  @override
  String get draftRetryPublish => 'Retry publish';

  @override
  String get draftSyncSettingTitle => 'Sync encrypted drafts';

  @override
  String get draftSyncSettingSubtitle =>
      'Encrypt drafts on this device before syncing across devices.';

  @override
  String get draftResetKeyTitle => 'Reset draft key';

  @override
  String get draftLogoutUnsyncedTitle => 'Unsynced drafts on this device';

  @override
  String get draftLogoutUnsyncedBody =>
      'Some drafts have not finished syncing. Choose what to do before signing out.';

  @override
  String get draftLogoutKeepEncrypted => 'Keep encrypted copy & sign out';

  @override
  String get draftLogoutDiscard => 'Discard & sign out';

  @override
  String get v3rEntryPost => 'Report this post';

  @override
  String get v3rEntryReply => 'Report this reply';

  @override
  String get v3rEntryAccount => 'Report this account';

  @override
  String get v3rEntryBlock => 'Block and report user';

  @override
  String get v3rEntryBlockHint => 'Hides this user only on your device';

  @override
  String get v3rLogin =>
      'Sign in to report. No additional verification is required.';

  @override
  String get v3rPickerPrompt => 'Choose a reason for reporting';

  @override
  String get v3rGroupInfo => 'Information and account credibility';

  @override
  String get v3rGroupAccount => 'Account';

  @override
  String get v3rGroupBehavior => 'Behavior and community rules';

  @override
  String get v3rGroupOther => 'Other situations';

  @override
  String get v3rCatMisinfo => 'Suspected misinformation';

  @override
  String get v3rCatMisinfoDesc =>
      'Inaccurate, misleading, or missing important context';

  @override
  String get v3rCatAi => 'Suspected automated or AI account';

  @override
  String get v3rCatAiDesc => 'Report the author of this content';

  @override
  String get v3rCatHarassment => 'Harassment or abuse';

  @override
  String get v3rCatImpersonation => 'Impersonation';

  @override
  String get v3rCatSpam => 'Spam';

  @override
  String get v3rCatIllegal => 'Illegal content';

  @override
  String get v3rCatOfftopic => 'Off topic';

  @override
  String get v3rCatOther => 'Other';

  @override
  String get v3rProfileMisinfoHint =>
      'To report misinformation, report a specific post or reply.';

  @override
  String get v3rMisinfoOpinion =>
      'A difference of opinion alone doesn\'t need to be reported.';

  @override
  String get v3rNote => 'Brief details (optional)';

  @override
  String get v3rMisinfoNotePlaceholder => 'Which part do you question?';

  @override
  String get v3rNoteError =>
      'Details can be up to 300 characters. Shorten your text to submit.';

  @override
  String get v3rOtherNote => 'Details (required)';

  @override
  String get v3rOtherError => 'Add details when you choose Other.';

  @override
  String get v3rPrivacyInput =>
      'Don\'t include ID documents, passwords, or other personal information.';

  @override
  String v3rAiTarget(String name) {
    return 'Reporting this account: $name';
  }

  @override
  String get v3rAiFromPost => 'Started from this post';

  @override
  String get v3rAiFromReply => 'Started from this reply';

  @override
  String get v3rAiHint =>
      'You don\'t need to provide proof. Using AI to help with writing isn\'t a violation in itself.';

  @override
  String get v3rAiSwitch =>
      'Pretending to be a specific person? Choose impersonation';

  @override
  String get v3rReviewerPlatform => 'Elix platform administrators';

  @override
  String get v3rReviewerBoard => 'the moderators of this board';

  @override
  String get v3rBeforePrivate => 'Visible only to reviewers';

  @override
  String v3rBeforeManual(String reviewer) {
    return 'Reviewed by $reviewer';
  }

  @override
  String get v3rBeforeNoaction => 'No automatic removal or penalty';

  @override
  String get v3rBeforePlatform =>
      'Elix platform administrators will manually review your report. Reporting won\'t automatically remove content or penalize anyone.';

  @override
  String get v3rBeforeBoard =>
      'The moderators of this board will manually review your report. Reporting won\'t automatically remove content or penalize anyone.';

  @override
  String get v3rSubmit => 'Submit report';

  @override
  String get v3rSubmitBlock => 'Block and submit report';

  @override
  String get v3rSending => 'Sending…';

  @override
  String get v3rBack => 'Back';

  @override
  String get v3rCancel => 'Cancel';

  @override
  String get v3rClose => 'Close';

  @override
  String get v3rDone => 'Done';

  @override
  String get v3rSuccessTitle => 'Report received';

  @override
  String get v3rSuccessPlatform =>
      'Reporting won\'t automatically remove content or penalize anyone. Elix platform administrators will manually review your report.';

  @override
  String get v3rSuccessBoard =>
      'Reporting won\'t automatically remove content or penalize anyone. The moderators of this board will manually review your report.';

  @override
  String get v3rSuccessAnonymous =>
      'The reported user will not know who reported them.';

  @override
  String get v3rSuccessRecorded =>
      'Reviewers can see your account and use it only to handle the report.';

  @override
  String get v3rSuccessPublic =>
      'This report won\'t be made public to the reported user or other users.';

  @override
  String get v3rSuccessFeedback =>
      'To protect everyone\'s privacy, we don\'t share the outcome of individual reports. Thank you for helping look after the community.';

  @override
  String v3rSuccessId(String id) {
    return 'Report #$id';
  }

  @override
  String get v3rBlockDone =>
      'Blocked: this user\'s content won\'t appear on this device.';

  @override
  String get v3rDuplicateTitle => 'You\'ve already reported this';

  @override
  String v3rDuplicatePlatform(String category) {
    return 'You\'ve already reported this as \"$category\". Elix platform administrators have received this report. This won\'t be submitted again.';
  }

  @override
  String v3rDuplicateBoard(String category) {
    return 'You\'ve already reported this as \"$category\". The moderators of this board have received this report. This won\'t be submitted again.';
  }

  @override
  String get v3rDuplicateExtra =>
      'The additional details you entered this time weren\'t sent.';

  @override
  String get v3rDuplicateOther => 'Choose another reason';

  @override
  String get v3rErrorUnknown =>
      'We couldn\'t confirm whether your report was sent. Your details are still here.';

  @override
  String get v3rErrorSave =>
      'Couldn\'t send or queue your report. Your details are still on this screen.';

  @override
  String get v3rRetry => 'Try again';

  @override
  String get v3rPendingTitle => 'Not delivered yet';

  @override
  String get v3rPendingBody =>
      'Saved to send later, and we\'ll retry when you\'re online. Reviewers can\'t see this report until it\'s delivered.';

  @override
  String get v3rPendingView => 'View queued reports';

  @override
  String get v3rPendingCancel => 'Cancel queued report';

  @override
  String get v3rPendingFailed => 'Couldn\'t send';

  @override
  String get v3rErrorAuth =>
      'Your session has expired. Sign in again to submit.';

  @override
  String get v3rErrorGone =>
      'This content is currently unavailable and can\'t be reported.';

  @override
  String get v3rErrorCategory =>
      'This report reason is temporarily unavailable. Choose another reason or try again later.';

  @override
  String get v3rErrorNoaccount => 'This account can\'t be reported right now.';

  @override
  String v3rLimitBody(int minutes) {
    return 'To prevent mass or abusive reporting, there\'s a limit on how many reports you can send in a short time. Try again in $minutes min. Your details are still here.';
  }

  @override
  String get v3rLimitBodyUnknown =>
      'To prevent mass or abusive reporting, there\'s a limit on how many reports you can send in a short time. Try again later. Your details are still here.';

  @override
  String get v3rSupport => 'Contact support';

  @override
  String get v3rDiscardTitle => 'Discard this report?';

  @override
  String get v3rDiscardKeep => 'Keep editing';

  @override
  String get v3rDiscardConfirm => 'Discard';

  @override
  String get v3rModerationUnknown => 'Other reason';

  @override
  String get v3rMenu => 'Content safety actions';

  @override
  String get v3rMember => 'Elix member';

  @override
  String get v3rAnonymous => 'Anonymous';

  @override
  String get v3rProfile => 'Profile';

  @override
  String get v3rPost => 'Post';

  @override
  String get v3rReply => 'Reply';

  @override
  String get v3rAiProfile =>
      'Suspected automated account or undisclosed use of AI';

  @override
  String get v3rConflict =>
      'A different report for this target is already queued. Your current details are still here but have not been saved. View the queued report to retry or cancel it.';

  @override
  String get v3rAccountChanged =>
      'Your account has changed. Close this panel and start again.';

  @override
  String get v3rQueuedSaved =>
      'Your details are saved in your private report queue on this device.';

  @override
  String get v3rEdit => 'Cancel and edit';

  @override
  String get v3rCancelFailed =>
      'Could not cancel the queued report. Your details are still here.';

  @override
  String get v3rRejected =>
      'The server did not accept these report details. Check them and try again.';

  @override
  String v3rMismatch(String category) {
    return 'An existing report for this target uses a different reason: $category. This report was not added.';
  }

  @override
  String get v3rInvalid =>
      'Check the selected reason and the length of your details.';

  @override
  String get v3rDeleteConfirm => 'Delete this queued report?';

  @override
  String get v3rOffline =>
      'Your account, the content reference, the reason and your details will be sent privately for review.';

  @override
  String get v3rMisinfoQuestion => 'What seems wrong? (Optional, select any)';

  @override
  String get v3rAiQuestion => 'What have you noticed? (Optional, select any)';

  @override
  String get v3rMisinfoUrl => 'Source link (optional)';

  @override
  String get v3rMisinfoUrlError =>
      'Enter a valid link starting with http:// or https://, or clear this field.';

  @override
  String get v3rCombinedError =>
      'Your selections, source link and details together can be up to 2,000 characters. Shorten them to submit. Your input is still here.';

  @override
  String get v3rSigInaccurate => 'Doesn\'t match the facts';

  @override
  String get v3rSigOutdated => 'Outdated information';

  @override
  String get v3rSigMisleading => 'Out of context or misleading';

  @override
  String get v3rSigUnsourced => 'Lacks supporting sources';

  @override
  String get v3rSigHighFrequency => 'Lots of posts in a short time';

  @override
  String get v3rSigRepeated => 'Repeated content';

  @override
  String get v3rSigIrrelevant => 'Irrelevant replies';

  @override
  String get v3rSigSimilar => 'Similar content across multiple accounts';

  @override
  String get v3rSigExternal => 'Frequent links to external sites';

  @override
  String get v3rSigAutomated =>
      'Claims to be human but seems to post automatically';

  @override
  String get v3rProfileMisinfoError =>
      'Profiles can\'t be reported as suspected misinformation. Report a specific post or reply, or choose another reason. Your details are still here.';

  @override
  String get v3rSuccessTimeline =>
      'Reports are usually reviewed within a week.';
}
