// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh([String locale = 'zh']) : super(locale);

  @override
  String get appTitle => 'Elix';

  @override
  String get settingsTitle => 'SETTINGS';

  @override
  String get done => '完成';

  @override
  String get localIdentity => '本機身分';

  @override
  String get localDid => '本機 DID';

  @override
  String get edit => '編輯';

  @override
  String get identityAndDevice => '身分與裝置 · IDENTITY';

  @override
  String get wallet => '皮夾';

  @override
  String get walletSubtitleEmpty => '尚無憑證';

  @override
  String walletSubtitleCount(int count) {
    return '$count 個憑證';
  }

  @override
  String get empty => '空';

  @override
  String get sync => '同步';

  @override
  String get syncSubtitle => 'Elix Relay 設定';

  @override
  String get configured => '設定';

  @override
  String get accessAudit => '存取與審計';

  @override
  String get accessAuditSubtitle => '誰看見了哪一個我';

  @override
  String get noSuspiciousAccess => '0 可疑';

  @override
  String get language => '語言';

  @override
  String get languageSubtitle => '選擇 app 介面語言';

  @override
  String get systemDefault => '跟隨系統';

  @override
  String get daily => '日常 · DAILY';

  @override
  String get inbox => '收信';

  @override
  String get inboxSubtitle => '圈內回覆、新成員、同步';

  @override
  String get notifications => '通知';

  @override
  String get notificationsSubtitle => '決定哪些事會打擾你';

  @override
  String get light => '輕';

  @override
  String get readingPreferences => '閱讀偏好';

  @override
  String get readingPreferencesSubtitle => '字級、行距、主題';

  @override
  String get defaultValue => '預設';

  @override
  String get boundaries => '邊界 · BOUNDARIES';

  @override
  String get lock => '鎖定';

  @override
  String get lockSubtitle => '把 app 變成空白封面';

  @override
  String get off => '關閉';

  @override
  String get backupRestore => '備份與還原';

  @override
  String get backupRestoreSubtitle => 'passphrase、新裝置遷移';

  @override
  String get notSet => '未設';

  @override
  String get blockedList => '封鎖名單';

  @override
  String get blockedListSubtitle => '你看不到，他們也看不到你';

  @override
  String get about => '關於 Elix';

  @override
  String get aboutSubtitle => '信號越過星際的距離';

  @override
  String get manual => '使用手冊';

  @override
  String get signOutDevice => '登出此裝置';

  @override
  String get signOutSubtitle => '保留資料；下次需要 passkey';

  @override
  String get languagePickerTitle => '語言';

  @override
  String get languageSystemDescription => '使用裝置的語言設定';

  @override
  String get feedAll => '動態';

  @override
  String get feedFollowing => '追蹤';

  @override
  String get feedBoards => '看板';

  @override
  String get searchBack => '← 草地';

  @override
  String get clear => '清除';

  @override
  String get searchHint => '搜尋 構想、筆記、討論';

  @override
  String get searchScopeAll => '全部';

  @override
  String get searchScopeMy => '我的';

  @override
  String get searchScopeCircle => '圈內';

  @override
  String get searchScopePublic => '公開';

  @override
  String searchResultCount(int count) {
    return '找到 $count 處提及';
  }

  @override
  String get searchSortRelevant => '↓ 相關';

  @override
  String notesSectionCount(int count) {
    return '筆記 · NOTES · $count';
  }

  @override
  String murmursSectionCount(int count) {
    return '構想 · $count';
  }

  @override
  String threadsSectionCount(int count) {
    return '討論串 · FORUM · $count';
  }

  @override
  String get noNotesYet => '目前沒有筆記';

  @override
  String get noMatchingNotes => '沒有符合的筆記';

  @override
  String get noMurmursYet => '目前沒有構想';

  @override
  String get noMatchingMurmurs => '沒有符合的構想';

  @override
  String get noThreadsYet => '目前沒有討論串';

  @override
  String get noMatchingThreads => '沒有符合的討論串';

  @override
  String get murmurTitle => '構想';

  @override
  String get local => '本地';

  @override
  String get send => '送出';

  @override
  String get murmurPrompt => '現在腦子裡\n有什麼半成形的東西嗎？';

  @override
  String get murmurPrivateHint => '一句話、一個直覺、一個還沒理順的問題都可以。沒人會看到。';

  @override
  String get murmurSyncHint => '一句話、一個直覺、一個還沒理順的問題都可以。這則會標記為可同步。';

  @override
  String get murmurInputHint => '這幾個月一直在想的事情是';

  @override
  String get murmurPrivateVisibilityHint => '只給自己';

  @override
  String get murmurUnlistedVisibilityHint => '不列出但可同步';

  @override
  String get murmurPublicVisibilityHint => '公開發布';

  @override
  String get looseMurmurs => '散落';

  @override
  String get looseMurmursEmpty => '送出的構想會先留在這裡。';

  @override
  String get sent => '已送出';

  @override
  String get deletedMurmur => '已刪除構想';

  @override
  String get unused => '未使用';

  @override
  String referenceCount(int count) {
    return '$count 篇引用';
  }

  @override
  String get search => '搜尋';

  @override
  String get settingsNav => '設定';

  @override
  String get publicIdentity => '公開身分';

  @override
  String get murmurTab => '構想';

  @override
  String get notesTab => '筆記';

  @override
  String get discussionsTab => '看板';

  @override
  String get discussionsTabCompact => '看板';

  @override
  String get networkOnline => '已連線';

  @override
  String get networkOffline => '離線';

  @override
  String get networkChecking => '檢查中';

  @override
  String get workingNotes => '草地';

  @override
  String get newest => '最近';

  @override
  String get oldest => '最舊';

  @override
  String get newNote => '新增筆記';

  @override
  String get drawInAction => '↗ 編入';

  @override
  String get noLooseMurmursYet => '還沒有散落的構想。';

  @override
  String get lineage => '來源 · LINEAGE';

  @override
  String get noteCreated => '已建立筆記';

  @override
  String get cancel => '取消';

  @override
  String get draftLocal => '草稿保留 · 本機';

  @override
  String get editing => '編輯中 · EDITING';

  @override
  String get noteTitleHint => '筆記標題';

  @override
  String get noteTitleRequired => '請輸入標題';

  @override
  String get noteBodyHint => '繼續寫下去，或從下方拖一個 構想 進來……';

  @override
  String get noteBodyRequired => '請輸入內文';

  @override
  String get noteSubjectLabel => '這篇 note';

  @override
  String get drawIn => '編入 · DRAW IN';

  @override
  String get noMurmursToDraw => '還沒有可以編入的構想。';

  @override
  String get noNotesDescription => '構想會先散落在本地；等它們慢慢靠近，再編成一篇筆記。';

  @override
  String get noteUpdated => '已更新筆記';

  @override
  String get visibilityUpdated => '可見性已更新';

  @override
  String get lineageDescription => '由 構想 編成的筆記會在這裡保留來源。';

  @override
  String get notePrivateSummary => '還沒讓任何人看見';

  @override
  String get noteNostrSummary => '公開後會送到 Nostr Relay';

  @override
  String get noteActivityPubSummary => '公開後會送到 ActivityPub relay';

  @override
  String get noteBothSummary => '公開後會送到 Nostr Relay 與 ActivityPub Relay';

  @override
  String get noteLocalPublicSummary => '公開狀態，但暫不送出';

  @override
  String get createDiscussion => '建立討論';

  @override
  String get chooseHostedBoard => '選擇託管看板';

  @override
  String get hostedBoardMissing => '請先加入或建立 Elix Relay 的託管看板';

  @override
  String get hostedBoardRequired => '請選擇託管看板';

  @override
  String get titleLabel => '標題';

  @override
  String get discussionTitleHint => '輸入討論標題';

  @override
  String get titleRequired => '標題為必填';

  @override
  String get contentLabel => '內容';

  @override
  String get discussionContentHint => '輸入討論內容';

  @override
  String get contentRequired => '內容為必填';

  @override
  String get create => '建立';

  @override
  String get uncategorized => '未分類';

  @override
  String get addForumHostFirst => '請先在同步設定新增 Elix Relay。討論看板由 Elix Relay 建立。';

  @override
  String syncedPublicCount(int count) {
    return '已同步 $count 篇公開內容';
  }

  @override
  String get publicQueuedRelayFailed => '公開內容已排入同步，但 Relay 發佈失敗';

  @override
  String get noWritableNostrRelay => '尚未設定可寫入的 Nostr Relay';

  @override
  String syncFailedMessage(String error) {
    return '同步失敗：$error';
  }

  @override
  String get justNow => '剛剛';

  @override
  String minutesAgo(int count) {
    return '$count 分鐘前';
  }

  @override
  String hoursAgo(int count) {
    return '$count 小時前';
  }

  @override
  String daysAgo(int count) {
    return '$count 天前';
  }

  @override
  String get circleSection => '圈 · CIRCLE';

  @override
  String get allActivity => '全部動態';

  @override
  String boardCount(int count) {
    return '$count 看板';
  }

  @override
  String get manageSubscriptions => '管理訂閱';

  @override
  String get newPost => '新貼文';

  @override
  String get addBoardTooltip => '新增看板';

  @override
  String get newDiscussion => '新板上討論';

  @override
  String get createNewDiscussion => '建立板上討論';

  @override
  String get boardsShort => '看板';

  @override
  String get manageBoardsShort => '管理看板';

  @override
  String get aiAssistant => 'AI 助手';

  @override
  String get aiSummary => 'AI 摘要';

  @override
  String get noPostsYet => '目前沒有動態';

  @override
  String get subscribe => '訂閱';

  @override
  String get discussionAreaTitle => '動態';

  @override
  String get feedSocialIdentitySubtitle =>
      'Note 與 構想 是個人版發文類型；追蹤你的人會在他們的 feed 上看到，訂閱的看板則帶入公共討論。';

  @override
  String get publicOpen => '追蹤 + 看板';

  @override
  String get noContentYet => '（尚無內容）';

  @override
  String commentsCount(int count) {
    return '$count 則留言';
  }

  @override
  String get manageBoards => '管理看板';

  @override
  String get noBoardsYet => '目前沒有看板';

  @override
  String get deleteBoard => '刪除看板';

  @override
  String deleteBoardConfirm(String title) {
    return '確定刪除「$title」？此動作不可恢復。';
  }

  @override
  String get delete => '刪除';

  @override
  String get close => '關閉';

  @override
  String get addBoard => '新增看板';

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
      'On by default. Drafts are end-to-end encrypted on this device before syncing. You can turn sync off at any time.';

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
}

/// The translations for Chinese, using the Han script (`zh_Hant`).
class AppLocalizationsZhHant extends AppLocalizationsZh {
  AppLocalizationsZhHant() : super('zh_Hant');

  @override
  String get appTitle => 'Elix';

  @override
  String get settingsTitle => 'SETTINGS';

  @override
  String get done => '完成';

  @override
  String get localIdentity => '本機身分';

  @override
  String get localDid => '本機 DID';

  @override
  String get edit => '編輯';

  @override
  String get identityAndDevice => '身分與裝置 · IDENTITY';

  @override
  String get wallet => '皮夾';

  @override
  String get walletSubtitleEmpty => '尚無憑證';

  @override
  String walletSubtitleCount(int count) {
    return '$count 個憑證';
  }

  @override
  String get empty => '空';

  @override
  String get sync => '同步';

  @override
  String get syncSubtitle => 'Elix Relay 設定';

  @override
  String get configured => '設定';

  @override
  String get accessAudit => '存取與審計';

  @override
  String get accessAuditSubtitle => '誰看見了哪一個我';

  @override
  String get noSuspiciousAccess => '0 可疑';

  @override
  String get language => '語言';

  @override
  String get languageSubtitle => '選擇 app 介面語言';

  @override
  String get systemDefault => '跟隨系統';

  @override
  String get daily => '日常 · DAILY';

  @override
  String get inbox => '收信';

  @override
  String get inboxSubtitle => '圈內回覆、新成員、同步';

  @override
  String get notifications => '通知';

  @override
  String get notificationsSubtitle => '決定哪些事會打擾你';

  @override
  String get light => '輕';

  @override
  String get readingPreferences => '閱讀偏好';

  @override
  String get readingPreferencesSubtitle => '字級、行距、主題';

  @override
  String get defaultValue => '預設';

  @override
  String get boundaries => '邊界 · BOUNDARIES';

  @override
  String get lock => '鎖定';

  @override
  String get lockSubtitle => '把 app 變成空白封面';

  @override
  String get off => '關閉';

  @override
  String get backupRestore => '備份與還原';

  @override
  String get backupRestoreSubtitle => 'passphrase、新裝置遷移';

  @override
  String get notSet => '未設';

  @override
  String get blockedList => '封鎖名單';

  @override
  String get blockedListSubtitle => '你看不到，他們也看不到你';

  @override
  String get about => '關於 Elix';

  @override
  String get aboutSubtitle => '信號越過星際的距離';

  @override
  String get manual => '使用手冊';

  @override
  String get signOutDevice => '登出此裝置';

  @override
  String get signOutSubtitle => '保留資料；下次需要 passkey';

  @override
  String get languagePickerTitle => '語言';

  @override
  String get languageSystemDescription => '使用裝置的語言設定';

  @override
  String get feedAll => '動態';

  @override
  String get feedFollowing => '追蹤';

  @override
  String get feedBoards => '看板';

  @override
  String get searchBack => '← 草地';

  @override
  String get clear => '清除';

  @override
  String get searchHint => '搜尋 murmur、筆記、討論';

  @override
  String get searchScopeAll => '全部';

  @override
  String get searchScopeMy => '我的';

  @override
  String get searchScopeCircle => '圈內';

  @override
  String get searchScopePublic => '公開';

  @override
  String searchResultCount(int count) {
    return '找到 $count 處提及';
  }

  @override
  String get searchSortRelevant => '↓ 相關';

  @override
  String notesSectionCount(int count) {
    return '筆記 · NOTES · $count';
  }

  @override
  String murmursSectionCount(int count) {
    return '碎念 · MURMURS · $count';
  }

  @override
  String threadsSectionCount(int count) {
    return '討論串 · FORUM · $count';
  }

  @override
  String get noNotesYet => '目前沒有筆記';

  @override
  String get noMatchingNotes => '沒有符合的筆記';

  @override
  String get noMurmursYet => '目前沒有碎念';

  @override
  String get noMatchingMurmurs => '沒有符合的碎念';

  @override
  String get noThreadsYet => '目前沒有討論串';

  @override
  String get noMatchingThreads => '沒有符合的討論串';

  @override
  String get murmurTitle => 'MURMUR · 碎念';

  @override
  String get local => '本地';

  @override
  String get send => '送出';

  @override
  String get murmurPrompt => '現在腦子裡\n有什麼半成形的東西嗎？';

  @override
  String get murmurPrivateHint => '一句話、一個直覺、一個還沒理順的問題都可以。沒人會看到。';

  @override
  String get murmurSyncHint => '一句話、一個直覺、一個還沒理順的問題都可以。這則會標記為可同步。';

  @override
  String get murmurInputHint => '這幾個月一直在想的事情是';

  @override
  String get murmurPrivateVisibilityHint => '只給自己';

  @override
  String get murmurUnlistedVisibilityHint => '不列出但可同步';

  @override
  String get murmurPublicVisibilityHint => '公開發布';

  @override
  String get looseMurmurs => '散落';

  @override
  String get looseMurmursEmpty => '送出的碎念會先留在這裡。';

  @override
  String get sent => '已送出';

  @override
  String get deletedMurmur => '已刪除碎念';

  @override
  String get unused => '未使用';

  @override
  String referenceCount(int count) {
    return '$count 篇引用';
  }

  @override
  String get search => '搜尋';

  @override
  String get settingsNav => '設定';

  @override
  String get publicIdentity => '公開身分';

  @override
  String get murmurTab => '碎念';

  @override
  String get notesTab => '筆記';

  @override
  String get discussionsTab => '看板';

  @override
  String get discussionsTabCompact => '看板';

  @override
  String get networkOnline => '已連線';

  @override
  String get networkOffline => '離線';

  @override
  String get networkChecking => '檢查中';

  @override
  String get workingNotes => '草地';

  @override
  String get newest => '最近';

  @override
  String get oldest => '最舊';

  @override
  String get newNote => '新增筆記';

  @override
  String get drawInAction => '↗ 編入';

  @override
  String get noLooseMurmursYet => '還沒有散落的碎念。';

  @override
  String get lineage => '來源 · LINEAGE';

  @override
  String get noteCreated => '已建立筆記';

  @override
  String get cancel => '取消';

  @override
  String get draftLocal => '草稿保留 · 本機';

  @override
  String get editing => '編輯中 · EDITING';

  @override
  String get noteTitleHint => '筆記標題';

  @override
  String get noteTitleRequired => '請輸入標題';

  @override
  String get noteBodyHint => '繼續寫下去，或從下方拖一個 murmur 進來……';

  @override
  String get noteBodyRequired => '請輸入內文';

  @override
  String get noteSubjectLabel => '這篇 note';

  @override
  String get drawIn => '編入 · DRAW IN';

  @override
  String get noMurmursToDraw => '還沒有可以編入的 murmur。';

  @override
  String get noNotesDescription => '碎念會先散落在本地；等它們慢慢靠近，再編成一篇筆記。';

  @override
  String get noteUpdated => '已更新筆記';

  @override
  String get visibilityUpdated => '可見性已更新';

  @override
  String get lineageDescription => '由 murmur 編成的筆記會在這裡保留來源。';

  @override
  String get notePrivateSummary => '還沒讓任何人看見';

  @override
  String get noteNostrSummary => '公開後會送到 Nostr Relay';

  @override
  String get noteActivityPubSummary => '公開後會送到 ActivityPub relay';

  @override
  String get noteBothSummary => '公開後會送到 Nostr Relay 與 ActivityPub Relay';

  @override
  String get noteLocalPublicSummary => '公開狀態，但暫不送出';

  @override
  String get createDiscussion => '建立討論';

  @override
  String get chooseHostedBoard => '選擇看板';

  @override
  String get hostedBoardMissing => '請先加入或建立 Elix Relay 的看板';

  @override
  String get hostedBoardRequired => '請選擇看板';

  @override
  String get titleLabel => '標題';

  @override
  String get discussionTitleHint => '輸入討論標題';

  @override
  String get titleRequired => '標題為必填';

  @override
  String get contentLabel => '內容';

  @override
  String get discussionContentHint => '輸入討論內容';

  @override
  String get contentRequired => '內容為必填';

  @override
  String get create => '建立';

  @override
  String get uncategorized => '未分類';

  @override
  String get addForumHostFirst => '請先在同步設定新增 Elix Relay。討論看板由 Elix Relay 建立。';

  @override
  String syncedPublicCount(int count) {
    return '已同步 $count 篇公開內容';
  }

  @override
  String get publicQueuedRelayFailed => '公開內容已排入同步，但 Relay 發佈失敗';

  @override
  String get noWritableNostrRelay => '尚未設定可寫入的 Nostr Relay';

  @override
  String syncFailedMessage(String error) {
    return '同步失敗：$error';
  }

  @override
  String get justNow => '剛剛';

  @override
  String minutesAgo(int count) {
    return '$count 分鐘前';
  }

  @override
  String hoursAgo(int count) {
    return '$count 小時前';
  }

  @override
  String daysAgo(int count) {
    return '$count 天前';
  }

  @override
  String get circleSection => '圈 · CIRCLE';

  @override
  String get allActivity => '全部動態';

  @override
  String boardCount(int count) {
    return '$count 看板';
  }

  @override
  String get manageSubscriptions => '管理訂閱';

  @override
  String get newPost => '新貼文';

  @override
  String get addBoardTooltip => '新增看板';

  @override
  String get newDiscussion => '新板上討論';

  @override
  String get createNewDiscussion => '建立板上討論';

  @override
  String get boardsShort => '看板';

  @override
  String get manageBoardsShort => '管理看板';

  @override
  String get aiAssistant => 'AI 助手';

  @override
  String get aiSummary => 'AI 摘要';

  @override
  String get noPostsYet => '目前沒有動態';

  @override
  String get subscribe => '訂閱';

  @override
  String get discussionAreaTitle => '動態';

  @override
  String get feedSocialIdentitySubtitle =>
      'Note 與 Murmur 是個人版發文類型；追蹤你的人會在他們的 feed 上看到，訂閱的看板則帶入公共討論。';

  @override
  String get publicOpen => '追蹤 + 看板';

  @override
  String get noContentYet => '（尚無內容）';

  @override
  String commentsCount(int count) {
    return '$count 則留言';
  }

  @override
  String get manageBoards => '管理看板';

  @override
  String get noBoardsYet => '目前沒有看板';

  @override
  String get deleteBoard => '刪除看板';

  @override
  String deleteBoardConfirm(String title) {
    return '確定刪除「$title」？此動作不可恢復。';
  }

  @override
  String get delete => '刪除';

  @override
  String get close => '關閉';

  @override
  String get addBoard => '新增看板';

  @override
  String get draftStatusSaving => '草稿儲存中…';

  @override
  String get draftStatusSaved => '草稿已儲存';

  @override
  String get draftStatusLocalOnly => '僅儲存在這台裝置';

  @override
  String get draftStatusOffline => '離線 · 已保存在這台裝置';

  @override
  String get draftStatusSaveFailed => '草稿同步失敗';

  @override
  String get draftStatusLocked => '草稿已鎖定 · 解鎖後同步';

  @override
  String get draftStatusUndecryptable => '無法解密此草稿';

  @override
  String get draftStatusPublished => '這份草稿已發布';

  @override
  String get draftStatusNearLimit => '草稿接近大小上限';

  @override
  String get draftRetryAction => '重試';

  @override
  String get draftSaveAsNew => '另存為新草稿';

  @override
  String get draftKeepAndClose => '保留草稿並關閉';

  @override
  String get draftConflictTitle => '另一台裝置上有較新的草稿';

  @override
  String get draftConflictBody => '這份草稿在另一台裝置上有更新。請選擇要保留的版本。';

  @override
  String get draftConflictKeepBoth => '兩份都保留';

  @override
  String get draftConflictUseServer => '使用伺服器版本';

  @override
  String get draftConflictKeepLocal => '保留這台裝置的版本';

  @override
  String get draftPublishUnknown => '無法確認是否已發布。要以同一次請求重試嗎？';

  @override
  String get draftRetryPublish => '重試發布';

  @override
  String get draftSyncSettingTitle => '同步加密草稿';

  @override
  String get draftSyncSettingSubtitle => '預設開啟。草稿會先在這台裝置進行端對端加密再同步，可隨時關閉。';

  @override
  String get draftResetKeyTitle => '重設草稿金鑰';

  @override
  String get draftLogoutUnsyncedTitle => '這台裝置上有尚未同步的草稿';

  @override
  String get draftLogoutUnsyncedBody => '部分草稿尚未同步完成。請選擇登出前的處理方式。';

  @override
  String get draftLogoutKeepEncrypted => '保留加密副本後登出';

  @override
  String get draftLogoutDiscard => '捨棄並登出';
}
