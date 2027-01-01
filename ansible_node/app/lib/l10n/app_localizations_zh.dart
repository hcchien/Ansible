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
  String get v3rEntryPost => '檢舉這則貼文';

  @override
  String get v3rEntryReply => '檢舉這則回覆';

  @override
  String get v3rEntryAccount => '檢舉這個帳號';

  @override
  String get v3rEntryBlock => '封鎖並檢舉使用者';

  @override
  String get v3rEntryBlockHint => '只在你的這台裝置隱藏';

  @override
  String get v3rLogin => '登入後即可檢舉，不需要額外驗證。';

  @override
  String get v3rPickerPrompt => '選擇一個檢舉原因';

  @override
  String get v3rGroupInfo => '資訊與帳號可信度';

  @override
  String get v3rGroupAccount => '帳號相關';

  @override
  String get v3rGroupBehavior => '行為與社群規範';

  @override
  String get v3rGroupOther => '其他情況';

  @override
  String get v3rCatMisinfo => '疑似假資訊';

  @override
  String get v3rCatMisinfoDesc => '內容和事實不符，或缺少重要背景、容易誤導';

  @override
  String get v3rCatAi => '疑似自動化或 AI 帳號';

  @override
  String get v3rCatAiDesc => '檢舉這則內容的作者';

  @override
  String get v3rCatHarassment => '騷擾或攻擊';

  @override
  String get v3rCatImpersonation => '冒充他人';

  @override
  String get v3rCatSpam => '垃圾訊息';

  @override
  String get v3rCatIllegal => '違法內容';

  @override
  String get v3rCatOfftopic => '離題';

  @override
  String get v3rCatOther => '其他';

  @override
  String get v3rProfileMisinfoHint => '要檢舉假資訊，請到特定貼文或回覆檢舉。';

  @override
  String get v3rMisinfoOpinion => '單純意見不同不需要檢舉。';

  @override
  String get v3rNote => '簡短說明（選填）';

  @override
  String get v3rMisinfoNotePlaceholder => '哪一部分有疑問？';

  @override
  String get v3rNoteError => '說明最多 300 字，請刪減後再送出。';

  @override
  String get v3rOtherNote => '說明（必填）';

  @override
  String get v3rOtherError => '選擇「其他」時請填寫說明。';

  @override
  String get v3rPrivacyInput => '請勿填寫證件、密碼或其他個人資料。';

  @override
  String v3rAiTarget(String name) {
    return '檢舉這個帳號：$name';
  }

  @override
  String get v3rAiFromPost => '從這則貼文開始';

  @override
  String get v3rAiFromReply => '從這則回覆開始';

  @override
  String get v3rAiHint => '不用提供證明。使用 AI 輔助寫作本身不代表違規。';

  @override
  String get v3rAiSwitch => '冒充特定的人？改選冒充他人';

  @override
  String get v3rReviewerPlatform => 'Elix 平台管理員';

  @override
  String get v3rReviewerBoard => '這個看板的板主';

  @override
  String get v3rBeforePrivate => '僅審查者可見';

  @override
  String v3rBeforeManual(String reviewer) {
    return '$reviewer人工審查';
  }

  @override
  String get v3rBeforeNoaction => '不會自動下架或處置';

  @override
  String get v3rBeforePlatform => '檢舉會交由 Elix 平台管理員人工審查，不會自動下架或處置。';

  @override
  String get v3rBeforeBoard => '檢舉會交由這個看板的板主人工審查，不會自動下架或處置。';

  @override
  String get v3rSubmit => '送出檢舉';

  @override
  String get v3rSubmitBlock => '封鎖並送出檢舉';

  @override
  String get v3rSending => '送出中…';

  @override
  String get v3rBack => '返回';

  @override
  String get v3rCancel => '取消';

  @override
  String get v3rClose => '關閉';

  @override
  String get v3rDone => '完成';

  @override
  String get v3rSuccessTitle => '已收到檢舉';

  @override
  String get v3rSuccessPlatform => '檢舉不會自動下架或處置，會由 Elix 平台管理員人工審查。';

  @override
  String get v3rSuccessBoard => '檢舉不會自動下架或處置，會由這個看板的板主人工審查。';

  @override
  String get v3rSuccessAnonymous => '被檢舉者不會知道是誰檢舉。';

  @override
  String get v3rSuccessRecorded => '審查者能看到你的帳號，僅用於處理檢舉。';

  @override
  String get v3rSuccessPublic => '這筆檢舉不會公開給對方或其他使用者。';

  @override
  String get v3rSuccessFeedback => '為了保護相關使用者的隱私，我們不會個別回覆審查結果。感謝你協助維護社群。';

  @override
  String v3rSuccessId(String id) {
    return '案件編號 #$id';
  }

  @override
  String get v3rBlockDone => '已封鎖：這台裝置不會再顯示這位使用者的內容。';

  @override
  String get v3rDuplicateTitle => '你已檢舉過';

  @override
  String v3rDuplicatePlatform(String category) {
    return '你已用「$category」檢舉過，Elix 平台管理員已收到這筆檢舉。這次不會重複送出。';
  }

  @override
  String v3rDuplicateBoard(String category) {
    return '你已用「$category」檢舉過，這個看板的板主已收到這筆檢舉。這次不會重複送出。';
  }

  @override
  String get v3rDuplicateExtra => '這次填寫的補充內容沒有送出。';

  @override
  String get v3rDuplicateOther => '返回選擇其他類別';

  @override
  String get v3rErrorUnknown => '無法確認是否送出。你填寫的內容還在。';

  @override
  String get v3rErrorSave => '無法送出，也無法保存待送。內容仍留在這一頁。';

  @override
  String get v3rRetry => '重試';

  @override
  String get v3rPendingTitle => '尚未送達';

  @override
  String get v3rPendingBody => '已存為待送，連線後會重試。送達前，審查者看不到這筆檢舉。';

  @override
  String get v3rPendingView => '查看待送檢舉';

  @override
  String get v3rPendingCancel => '取消待送';

  @override
  String get v3rPendingFailed => '未能送出';

  @override
  String get v3rErrorAuth => '登入已過期，請重新登入後送出。';

  @override
  String get v3rErrorGone => '這則內容目前無法查看，不能送出檢舉。';

  @override
  String get v3rErrorCategory => '這個檢舉類別暫時無法使用。請選擇其他類別，或稍後再試。';

  @override
  String get v3rErrorNoaccount => '目前無法檢舉這個帳號。';

  @override
  String v3rLimitBody(int minutes) {
    return '為了避免大量或不當檢舉，短時間內可送出的次數有限。請在 $minutes 分鐘後再試。你填寫的內容還在。';
  }

  @override
  String get v3rLimitBodyUnknown => '為了避免大量或不當檢舉，短時間內可送出的次數有限。請稍後再試。你填寫的內容還在。';

  @override
  String get v3rSupport => '聯絡客服';

  @override
  String get v3rDiscardTitle => '捨棄這次檢舉？';

  @override
  String get v3rDiscardKeep => '繼續編輯';

  @override
  String get v3rDiscardConfirm => '捨棄';

  @override
  String get v3rModerationUnknown => '其他原因';

  @override
  String get v3rMenu => '內容安全操作';

  @override
  String get v3rMember => 'Elix 使用者';

  @override
  String get v3rAnonymous => '匿名使用者';

  @override
  String get v3rProfile => '個人檔案';

  @override
  String get v3rPost => '貼文';

  @override
  String get v3rReply => '回覆';

  @override
  String get v3rAiProfile => '疑似由自動化程式操作，或使用 AI 但未揭露';

  @override
  String get v3rConflict => '這個對象已有另一筆待送檢舉。你這次填寫的內容仍在，但尚未儲存。你可以查看待送檢舉並重試或取消。';

  @override
  String get v3rAccountChanged => '帳號已變更，請關閉此畫面後重新操作。';

  @override
  String get v3rQueuedSaved => '你填寫的內容已保存在這台裝置上的私人待送檢舉中。';

  @override
  String get v3rEdit => '取消待送並編輯';

  @override
  String get v3rCancelFailed => '無法取消待送檢舉。你填寫的內容仍在。';

  @override
  String get v3rRejected => '伺服器未接受這筆檢舉的內容。請確認後再試。';

  @override
  String v3rMismatch(String category) {
    return '這個對象已有一筆不同類別的檢舉：$category。這次的檢舉沒有新增。';
  }

  @override
  String get v3rInvalid => '請確認檢舉原因與說明字數。';

  @override
  String get v3rDeleteConfirm => '刪除這筆待送檢舉？';

  @override
  String get v3rOffline => '你的帳號、內容參照、理由與說明會以非公開方式送交審查。';

  @override
  String get v3rMisinfoQuestion => '你覺得哪裡有問題？（選填，可複選）';

  @override
  String get v3rAiQuestion => '你注意到哪些狀況？（選填，可複選）';

  @override
  String get v3rMisinfoUrl => '參考連結（選填）';

  @override
  String get v3rMisinfoUrlError => '請輸入 http:// 或 https:// 開頭的有效連結，或清除這一欄。';

  @override
  String get v3rCombinedError => '所選狀況、參考連結與說明合計最多 2,000 字，請刪減後再送出。你填寫的內容還在。';

  @override
  String get v3rSigInaccurate => '與事實不符';

  @override
  String get v3rSigOutdated => '過時資訊';

  @override
  String get v3rSigMisleading => '斷章取義或誤導';

  @override
  String get v3rSigUnsourced => '缺少來源依據';

  @override
  String get v3rSigHighFrequency => '短時間大量發文';

  @override
  String get v3rSigRepeated => '內容重複';

  @override
  String get v3rSigIrrelevant => '回覆不相關';

  @override
  String get v3rSigSimilar => '多個帳號發相似內容';

  @override
  String get v3rSigExternal => '大量導向外部連結';

  @override
  String get v3rSigAutomated => '自稱真人但行為像自動發文';

  @override
  String get v3rProfileMisinfoError =>
      '無法將個人資料頁檢舉為疑似假資訊。請檢舉特定貼文或回覆，或選擇其他原因。你填寫的內容還在。';

  @override
  String get v3rSuccessTimeline => '檢舉通常會在一週內審查。';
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
  String get draftSyncSettingSubtitle => '草稿在此裝置加密後才同步至其他裝置。';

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

  @override
  String get v3rEntryPost => '檢舉這則貼文';

  @override
  String get v3rEntryReply => '檢舉這則回覆';

  @override
  String get v3rEntryAccount => '檢舉這個帳號';

  @override
  String get v3rEntryBlock => '封鎖並檢舉使用者';

  @override
  String get v3rEntryBlockHint => '只在你的這台裝置隱藏';

  @override
  String get v3rLogin => '登入後即可檢舉，不需要額外驗證。';

  @override
  String get v3rPickerPrompt => '選擇一個檢舉原因';

  @override
  String get v3rGroupInfo => '資訊與帳號可信度';

  @override
  String get v3rGroupAccount => '帳號相關';

  @override
  String get v3rGroupBehavior => '行為與社群規範';

  @override
  String get v3rGroupOther => '其他情況';

  @override
  String get v3rCatMisinfo => '疑似假資訊';

  @override
  String get v3rCatMisinfoDesc => '內容和事實不符，或缺少重要背景、容易誤導';

  @override
  String get v3rCatAi => '疑似自動化或 AI 帳號';

  @override
  String get v3rCatAiDesc => '檢舉這則內容的作者';

  @override
  String get v3rCatHarassment => '騷擾或攻擊';

  @override
  String get v3rCatImpersonation => '冒充他人';

  @override
  String get v3rCatSpam => '垃圾訊息';

  @override
  String get v3rCatIllegal => '違法內容';

  @override
  String get v3rCatOfftopic => '離題';

  @override
  String get v3rCatOther => '其他';

  @override
  String get v3rProfileMisinfoHint => '要檢舉假資訊，請到特定貼文或回覆檢舉。';

  @override
  String get v3rMisinfoOpinion => '單純意見不同不需要檢舉。';

  @override
  String get v3rNote => '簡短說明（選填）';

  @override
  String get v3rMisinfoNotePlaceholder => '哪一部分有疑問？';

  @override
  String get v3rNoteError => '說明最多 300 字，請刪減後再送出。';

  @override
  String get v3rOtherNote => '說明（必填）';

  @override
  String get v3rOtherError => '選擇「其他」時請填寫說明。';

  @override
  String get v3rPrivacyInput => '請勿填寫證件、密碼或其他個人資料。';

  @override
  String v3rAiTarget(String name) {
    return '檢舉這個帳號：$name';
  }

  @override
  String get v3rAiFromPost => '從這則貼文開始';

  @override
  String get v3rAiFromReply => '從這則回覆開始';

  @override
  String get v3rAiHint => '不用提供證明。使用 AI 輔助寫作本身不代表違規。';

  @override
  String get v3rAiSwitch => '冒充特定的人？改選冒充他人';

  @override
  String get v3rReviewerPlatform => 'Elix 平台管理員';

  @override
  String get v3rReviewerBoard => '這個看板的板主';

  @override
  String get v3rBeforePrivate => '僅審查者可見';

  @override
  String v3rBeforeManual(String reviewer) {
    return '$reviewer人工審查';
  }

  @override
  String get v3rBeforeNoaction => '不會自動下架或處置';

  @override
  String get v3rBeforePlatform => '檢舉會交由 Elix 平台管理員人工審查，不會自動下架或處置。';

  @override
  String get v3rBeforeBoard => '檢舉會交由這個看板的板主人工審查，不會自動下架或處置。';

  @override
  String get v3rSubmit => '送出檢舉';

  @override
  String get v3rSubmitBlock => '封鎖並送出檢舉';

  @override
  String get v3rSending => '送出中…';

  @override
  String get v3rBack => '返回';

  @override
  String get v3rCancel => '取消';

  @override
  String get v3rClose => '關閉';

  @override
  String get v3rDone => '完成';

  @override
  String get v3rSuccessTitle => '已收到檢舉';

  @override
  String get v3rSuccessPlatform => '檢舉不會自動下架或處置，會由 Elix 平台管理員人工審查。';

  @override
  String get v3rSuccessBoard => '檢舉不會自動下架或處置，會由這個看板的板主人工審查。';

  @override
  String get v3rSuccessAnonymous => '被檢舉者不會知道是誰檢舉。';

  @override
  String get v3rSuccessRecorded => '審查者能看到你的帳號，僅用於處理檢舉。';

  @override
  String get v3rSuccessPublic => '這筆檢舉不會公開給對方或其他使用者。';

  @override
  String get v3rSuccessFeedback => '為了保護相關使用者的隱私，我們不會個別回覆審查結果。感謝你協助維護社群。';

  @override
  String v3rSuccessId(String id) {
    return '案件編號 #$id';
  }

  @override
  String get v3rBlockDone => '已封鎖：這台裝置不會再顯示這位使用者的內容。';

  @override
  String get v3rDuplicateTitle => '你已檢舉過';

  @override
  String v3rDuplicatePlatform(String category) {
    return '你已用「$category」檢舉過，Elix 平台管理員已收到這筆檢舉。這次不會重複送出。';
  }

  @override
  String v3rDuplicateBoard(String category) {
    return '你已用「$category」檢舉過，這個看板的板主已收到這筆檢舉。這次不會重複送出。';
  }

  @override
  String get v3rDuplicateExtra => '這次填寫的補充內容沒有送出。';

  @override
  String get v3rDuplicateOther => '返回選擇其他類別';

  @override
  String get v3rErrorUnknown => '無法確認是否送出。你填寫的內容還在。';

  @override
  String get v3rErrorSave => '無法送出，也無法保存待送。內容仍留在這一頁。';

  @override
  String get v3rRetry => '重試';

  @override
  String get v3rPendingTitle => '尚未送達';

  @override
  String get v3rPendingBody => '已存為待送，連線後會重試。送達前，審查者看不到這筆檢舉。';

  @override
  String get v3rPendingView => '查看待送檢舉';

  @override
  String get v3rPendingCancel => '取消待送';

  @override
  String get v3rPendingFailed => '未能送出';

  @override
  String get v3rErrorAuth => '登入已過期，請重新登入後送出。';

  @override
  String get v3rErrorGone => '這則內容目前無法查看，不能送出檢舉。';

  @override
  String get v3rErrorCategory => '這個檢舉類別暫時無法使用。請選擇其他類別，或稍後再試。';

  @override
  String get v3rErrorNoaccount => '目前無法檢舉這個帳號。';

  @override
  String v3rLimitBody(int minutes) {
    return '為了避免大量或不當檢舉，短時間內可送出的次數有限。請在 $minutes 分鐘後再試。你填寫的內容還在。';
  }

  @override
  String get v3rLimitBodyUnknown => '為了避免大量或不當檢舉，短時間內可送出的次數有限。請稍後再試。你填寫的內容還在。';

  @override
  String get v3rSupport => '聯絡客服';

  @override
  String get v3rDiscardTitle => '捨棄這次檢舉？';

  @override
  String get v3rDiscardKeep => '繼續編輯';

  @override
  String get v3rDiscardConfirm => '捨棄';

  @override
  String get v3rModerationUnknown => '其他原因';

  @override
  String get v3rMenu => '內容安全操作';

  @override
  String get v3rMember => 'Elix 使用者';

  @override
  String get v3rAnonymous => '匿名使用者';

  @override
  String get v3rProfile => '個人檔案';

  @override
  String get v3rPost => '貼文';

  @override
  String get v3rReply => '回覆';

  @override
  String get v3rAiProfile => '疑似由自動化程式操作，或使用 AI 但未揭露';

  @override
  String get v3rConflict => '這個對象已有另一筆待送檢舉。你這次填寫的內容仍在，但尚未儲存。你可以查看待送檢舉並重試或取消。';

  @override
  String get v3rAccountChanged => '帳號已變更，請關閉此畫面後重新操作。';

  @override
  String get v3rQueuedSaved => '你填寫的內容已保存在這台裝置上的私人待送檢舉中。';

  @override
  String get v3rEdit => '取消待送並編輯';

  @override
  String get v3rCancelFailed => '無法取消待送檢舉。你填寫的內容仍在。';

  @override
  String get v3rRejected => '伺服器未接受這筆檢舉的內容。請確認後再試。';

  @override
  String v3rMismatch(String category) {
    return '這個對象已有一筆不同類別的檢舉：$category。這次的檢舉沒有新增。';
  }

  @override
  String get v3rInvalid => '請確認檢舉原因與說明字數。';

  @override
  String get v3rDeleteConfirm => '刪除這筆待送檢舉？';

  @override
  String get v3rOffline => '你的帳號、內容參照、理由與說明會以非公開方式送交審查。';

  @override
  String get v3rMisinfoQuestion => '你覺得哪裡有問題？（選填，可複選）';

  @override
  String get v3rAiQuestion => '你注意到哪些狀況？（選填，可複選）';

  @override
  String get v3rMisinfoUrl => '參考連結（選填）';

  @override
  String get v3rMisinfoUrlError => '請輸入 http:// 或 https:// 開頭的有效連結，或清除這一欄。';

  @override
  String get v3rCombinedError => '所選狀況、參考連結與說明合計最多 2,000 字，請刪減後再送出。你填寫的內容還在。';

  @override
  String get v3rSigInaccurate => '與事實不符';

  @override
  String get v3rSigOutdated => '過時資訊';

  @override
  String get v3rSigMisleading => '斷章取義或誤導';

  @override
  String get v3rSigUnsourced => '缺少來源依據';

  @override
  String get v3rSigHighFrequency => '短時間大量發文';

  @override
  String get v3rSigRepeated => '內容重複';

  @override
  String get v3rSigIrrelevant => '回覆不相關';

  @override
  String get v3rSigSimilar => '多個帳號發相似內容';

  @override
  String get v3rSigExternal => '大量導向外部連結';

  @override
  String get v3rSigAutomated => '自稱真人但行為像自動發文';

  @override
  String get v3rProfileMisinfoError =>
      '無法將個人資料頁檢舉為疑似假資訊。請檢舉特定貼文或回覆，或選擇其他原因。你填寫的內容還在。';

  @override
  String get v3rSuccessTimeline => '檢舉通常會在一週內審查。';
}
