// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Japanese (`ja`).
class AppLocalizationsJa extends AppLocalizations {
  AppLocalizationsJa([String locale = 'ja']) : super(locale);

  @override
  String get appTitle => 'Elix';

  @override
  String get settingsTitle => '設定';

  @override
  String get done => '完了';

  @override
  String get localIdentity => 'ローカル ID';

  @override
  String get localDid => 'ローカル DID';

  @override
  String get edit => '編集';

  @override
  String get identityAndDevice => 'ID とデバイス';

  @override
  String get wallet => 'ウォレット';

  @override
  String get walletSubtitleEmpty => '認証情報はありません';

  @override
  String walletSubtitleCount(int count) {
    return '$count 件の認証情報';
  }

  @override
  String get empty => '空';

  @override
  String get sync => '同期';

  @override
  String get syncSubtitle => 'Elix Relay の設定';

  @override
  String get configured => '設定';

  @override
  String get accessAudit => 'アクセスと監査';

  @override
  String get accessAuditSubtitle => 'どの ID が誰に表示されたか';

  @override
  String get noSuspiciousAccess => '不審なアクセス 0 件';

  @override
  String get language => '言語';

  @override
  String get languageSubtitle => 'アプリの表示言語を選択';

  @override
  String get systemDefault => 'システムのデフォルト';

  @override
  String get daily => '日常';

  @override
  String get inbox => '受信箱';

  @override
  String get inboxSubtitle => '返信、新しいメンバー、同期';

  @override
  String get notifications => '通知';

  @override
  String get notificationsSubtitle => '通知する項目を選択';

  @override
  String get light => 'ライト';

  @override
  String get readingPreferences => '表示設定';

  @override
  String get readingPreferencesSubtitle => '文字サイズ、行間、テーマ';

  @override
  String get defaultValue => '標準';

  @override
  String get boundaries => '境界';

  @override
  String get lock => 'ロック';

  @override
  String get lockSubtitle => 'アプリを空白のカバーに切り替えます';

  @override
  String get off => 'オフ';

  @override
  String get backupRestore => 'バックアップと復元';

  @override
  String get backupRestoreSubtitle => 'パスフレーズ、新しいデバイスへの移行';

  @override
  String get notSet => '未設定';

  @override
  String get blockedList => 'ブロックリスト';

  @override
  String get blockedListSubtitle => 'お互いに表示されません';

  @override
  String get about => 'Elix について';

  @override
  String get aboutSubtitle => '星間距離を越えるシグナル';

  @override
  String get manual => 'マニュアル';

  @override
  String get signOutDevice => 'このデバイスからログアウト';

  @override
  String get signOutSubtitle => 'データを保持し、次回はパスキーを使用';

  @override
  String get languagePickerTitle => '言語';

  @override
  String get languageSystemDescription => 'このデバイスの言語設定を使用';

  @override
  String get feedAll => 'フィード';

  @override
  String get feedFollowing => 'フォロー中';

  @override
  String get feedBoards => 'ボード';

  @override
  String get searchBack => '← 戻る';

  @override
  String get clear => 'クリア';

  @override
  String get searchHint => 'つぶやき、ノート、議論を検索';

  @override
  String get searchScopeAll => 'すべて';

  @override
  String get searchScopeMy => '自分';

  @override
  String get searchScopeCircle => 'サークル';

  @override
  String get searchScopePublic => '公開';

  @override
  String searchResultCount(int count) {
    return '$count 件見つかりました';
  }

  @override
  String get searchSortRelevant => '↓ 関連度順';

  @override
  String notesSectionCount(int count) {
    return 'ノート · $count';
  }

  @override
  String murmursSectionCount(int count) {
    return 'つぶやき · $count';
  }

  @override
  String threadsSectionCount(int count) {
    return 'スレッド · $count';
  }

  @override
  String get noNotesYet => 'ノートはまだありません';

  @override
  String get noMatchingNotes => '一致するノートはありません';

  @override
  String get noMurmursYet => 'つぶやきはまだありません';

  @override
  String get noMatchingMurmurs => '一致するつぶやきはありません';

  @override
  String get noThreadsYet => 'スレッドはまだありません';

  @override
  String get noMatchingThreads => '一致するスレッドはありません';

  @override
  String get murmurTitle => 'つぶやき';

  @override
  String get local => 'ローカル';

  @override
  String get send => '送信';

  @override
  String get murmurPrompt => 'まだ形になっていない考えはありますか？';

  @override
  String get murmurPrivateHint => '一文、直感、答えのない問いでも構いません。ほかの人には表示されません。';

  @override
  String get murmurSyncHint => '一文、直感、答えのない問いでも構いません。同期可能として保存されます。';

  @override
  String get murmurInputHint => '最近考えていることは';

  @override
  String get murmurPrivateVisibilityHint => '自分だけ';

  @override
  String get murmurUnlistedVisibilityHint => '同期可能・一覧には非表示';

  @override
  String get murmurPublicVisibilityHint => '公開する';

  @override
  String get looseMurmurs => '未整理';

  @override
  String get looseMurmursEmpty => '送信したつぶやきは最初にここへ保存されます。';

  @override
  String get sent => '送信済み';

  @override
  String get deletedMurmur => 'つぶやきを削除しました';

  @override
  String get unused => '未使用';

  @override
  String referenceCount(int count) {
    return '$count 件の参照';
  }

  @override
  String get search => '検索';

  @override
  String get settingsNav => '設定';

  @override
  String get publicIdentity => '公開 ID';

  @override
  String get murmurTab => 'つぶやき';

  @override
  String get notesTab => 'ノート';

  @override
  String get discussionsTab => 'ボード';

  @override
  String get discussionsTabCompact => 'ボード';

  @override
  String get networkOnline => 'オンライン';

  @override
  String get networkOffline => 'オフライン';

  @override
  String get networkChecking => '確認中';

  @override
  String get workingNotes => '作業中のノート';

  @override
  String get newest => '新しい順';

  @override
  String get oldest => '古い順';

  @override
  String get newNote => '新しいノート';

  @override
  String get drawInAction => '↗ 取り込む';

  @override
  String get noLooseMurmursYet => '取り込めるつぶやきはまだありません。';

  @override
  String get lineage => '出典';

  @override
  String get noteCreated => 'ノートを作成しました';

  @override
  String get cancel => 'キャンセル';

  @override
  String get draftLocal => '下書きはローカルに保存されます';

  @override
  String get editing => '編集中';

  @override
  String get noteTitleHint => 'ノートのタイトル';

  @override
  String get noteTitleRequired => 'タイトルを入力してください';

  @override
  String get noteBodyHint => '続きを書くか、下のつぶやきを取り込んでください…';

  @override
  String get noteBodyRequired => '本文を入力してください';

  @override
  String get noteSubjectLabel => 'このノート';

  @override
  String get drawIn => '取り込む';

  @override
  String get noMurmursToDraw => '取り込めるつぶやきはまだありません。';

  @override
  String get noNotesDescription => 'つぶやきはまずローカルに残ります。考えがつながり始めたらノートにまとめましょう。';

  @override
  String get noteUpdated => 'ノートを更新しました';

  @override
  String get visibilityUpdated => '公開範囲を更新しました';

  @override
  String get lineageDescription => 'つぶやきから作成したノートの出典をここに残します。';

  @override
  String get notePrivateSummary => 'まだほかの人には表示されません';

  @override
  String get noteNostrSummary => '公開すると Nostr Relay に送信されます';

  @override
  String get noteActivityPubSummary => '公開すると ActivityPub Relay に送信されます';

  @override
  String get noteBothSummary => '公開すると Nostr と ActivityPub の Relay に送信されます';

  @override
  String get noteLocalPublicSummary => '公開状態ですが、まだ送信されていません';

  @override
  String get createDiscussion => '議論を作成';

  @override
  String get chooseHostedBoard => 'ボードを選択';

  @override
  String get hostedBoardMissing => '先に Elix Relay のボードへ参加するか作成してください';

  @override
  String get hostedBoardRequired => 'ボードを選択してください';

  @override
  String get titleLabel => 'タイトル';

  @override
  String get discussionTitleHint => '議論のタイトルを入力';

  @override
  String get titleRequired => 'タイトルは必須です';

  @override
  String get contentLabel => '内容';

  @override
  String get discussionContentHint => '議論の内容を入力';

  @override
  String get contentRequired => '内容は必須です';

  @override
  String get create => '作成';

  @override
  String get uncategorized => '未分類';

  @override
  String get addForumHostFirst =>
      '先に同期設定で Elix Relay を追加してください。議論ボードは Elix Relay 上に作成されます。';

  @override
  String syncedPublicCount(int count) {
    return '公開項目 $count 件を同期しました';
  }

  @override
  String get publicQueuedRelayFailed => '公開内容をキューに追加しましたが、Relay への公開に失敗しました';

  @override
  String get noWritableNostrRelay => '書き込み可能な Nostr Relay が設定されていません';

  @override
  String syncFailedMessage(String error) {
    return '同期に失敗しました：$error';
  }

  @override
  String get justNow => 'たった今';

  @override
  String minutesAgo(int count) {
    return '$count分前';
  }

  @override
  String hoursAgo(int count) {
    return '$count時間前';
  }

  @override
  String daysAgo(int count) {
    return '$count日前';
  }

  @override
  String get circleSection => 'サークル';

  @override
  String get allActivity => 'すべてのアクティビティ';

  @override
  String boardCount(int count) {
    return '$count ボード';
  }

  @override
  String get manageSubscriptions => '購読を管理';

  @override
  String get newPost => '新しい投稿';

  @override
  String get addBoardTooltip => 'ボードを追加';

  @override
  String get newDiscussion => '新しいボードスレッド';

  @override
  String get createNewDiscussion => 'ボードスレッドを作成';

  @override
  String get boardsShort => 'ボード';

  @override
  String get manageBoardsShort => 'ボードを管理';

  @override
  String get aiAssistant => 'AI アシスタント';

  @override
  String get aiSummary => 'AI 要約';

  @override
  String get noPostsYet => 'フィード投稿はまだありません';

  @override
  String get subscribe => '購読';

  @override
  String get discussionAreaTitle => 'フィード';

  @override
  String get feedSocialIdentitySubtitle =>
      'ノートとつぶやきは個人投稿です。フォロワーのフィードに表示され、ボードでは共有の議論に参加できます。';

  @override
  String get publicOpen => 'ユーザー + ボード';

  @override
  String get noContentYet => '（内容はまだありません）';

  @override
  String commentsCount(int count) {
    return '$count 件のコメント';
  }

  @override
  String get manageBoards => 'ボードを管理';

  @override
  String get noBoardsYet => 'ボードはまだありません';

  @override
  String get deleteBoard => 'ボードを削除';

  @override
  String deleteBoardConfirm(String title) {
    return '「$title」を削除しますか？この操作は取り消せません。';
  }

  @override
  String get delete => '削除';

  @override
  String get close => '閉じる';

  @override
  String get addBoard => 'ボードを追加';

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
  String get v3rEntryPost => 'この投稿を通報';

  @override
  String get v3rEntryReply => 'この返信を通報';

  @override
  String get v3rEntryAccount => 'このアカウントを通報';

  @override
  String get v3rEntryBlock => 'ユーザーをブロックして通報';

  @override
  String get v3rEntryBlockHint => 'このユーザーを自分の端末でのみ非表示にします';

  @override
  String get v3rLogin => '通報するにはログインしてください。追加の認証は不要です。';

  @override
  String get v3rPickerPrompt => '通報する理由を選択してください';

  @override
  String get v3rGroupInfo => '情報とアカウントの信頼性';

  @override
  String get v3rGroupAccount => 'アカウント';

  @override
  String get v3rGroupBehavior => '行動とコミュニティのルール';

  @override
  String get v3rGroupOther => 'その他の状況';

  @override
  String get v3rCatMisinfo => '誤った情報の疑い';

  @override
  String get v3rCatMisinfoDesc => '不正確、誤解を招く、または重要な背景情報が欠けている';

  @override
  String get v3rCatAi => '自動化されたアカウントまたは AI アカウントの疑い';

  @override
  String get v3rCatAiDesc => 'このコンテンツの投稿者を通報';

  @override
  String get v3rCatHarassment => '嫌がらせまたは攻撃';

  @override
  String get v3rCatImpersonation => 'なりすまし';

  @override
  String get v3rCatSpam => 'スパム';

  @override
  String get v3rCatIllegal => '違法なコンテンツ';

  @override
  String get v3rCatOfftopic => 'オフトピック';

  @override
  String get v3rCatOther => 'その他';

  @override
  String get v3rProfileMisinfoHint => '誤った情報を通報するには、特定の投稿または返信を通報してください。';

  @override
  String get v3rMisinfoOpinion => '単に意見が異なるだけの場合、通報する必要はありません。';

  @override
  String get v3rNote => '簡単な説明（任意）';

  @override
  String get v3rMisinfoNotePlaceholder => 'どの部分に疑問がありますか？';

  @override
  String get v3rNoteError => '説明は300文字までです。短くしてから送信してください。';

  @override
  String get v3rOtherNote => '説明（必須）';

  @override
  String get v3rOtherError => '「その他」を選択した場合は説明を入力してください。';

  @override
  String get v3rPrivacyInput => '身分証明書、パスワード、その他の個人情報は入力しないでください。';

  @override
  String v3rAiTarget(String name) {
    return 'このアカウントを通報：$name';
  }

  @override
  String get v3rAiFromPost => 'この投稿から開始';

  @override
  String get v3rAiFromReply => 'この返信から開始';

  @override
  String get v3rAiHint => '証拠を提示する必要はありません。執筆の補助にAIを使うこと自体は違反ではありません。';

  @override
  String get v3rAiSwitch => '特定の人になりすましていますか？「なりすまし」を選択';

  @override
  String get v3rReviewerPlatform => 'Elixプラットフォーム管理者';

  @override
  String get v3rReviewerBoard => 'この掲示板のモデレーター';

  @override
  String get v3rBeforePrivate => '審査担当者のみ閲覧可能';

  @override
  String v3rBeforeManual(String reviewer) {
    return '$reviewerが審査';
  }

  @override
  String get v3rBeforeNoaction => '自動的な削除や処分はありません';

  @override
  String get v3rBeforePlatform =>
      'Elixプラットフォーム管理者が通報を手動で審査します。通報によってコンテンツが自動的に削除されたり、誰かが処分されたりすることはありません。';

  @override
  String get v3rBeforeBoard =>
      'この掲示板のモデレーターが通報を手動で審査します。通報によってコンテンツが自動的に削除されたり、誰かが処分されたりすることはありません。';

  @override
  String get v3rSubmit => '通報を送信';

  @override
  String get v3rSubmitBlock => 'ブロックして通報を送信';

  @override
  String get v3rSending => '送信中…';

  @override
  String get v3rBack => '戻る';

  @override
  String get v3rCancel => 'キャンセル';

  @override
  String get v3rClose => '閉じる';

  @override
  String get v3rDone => '完了';

  @override
  String get v3rSuccessTitle => '通報を受け付けました';

  @override
  String get v3rSuccessPlatform =>
      '通報によってコンテンツが自動的に削除されたり、誰かが処分されたりすることはありません。Elixプラットフォーム管理者が通報を手動で審査します。';

  @override
  String get v3rSuccessBoard =>
      '通報によってコンテンツが自動的に削除されたり、誰かが処分されたりすることはありません。この掲示板のモデレーターが通報を手動で審査します。';

  @override
  String get v3rSuccessAnonymous => '通報されたユーザーに通報者が知られることはありません。';

  @override
  String get v3rSuccessRecorded => '審査担当者はあなたのアカウントを確認でき、通報の対応にのみ使用します。';

  @override
  String get v3rSuccessPublic => 'この通報は、通報されたユーザーや他のユーザーには公開されません。';

  @override
  String get v3rSuccessFeedback =>
      '関係者のプライバシーを保護するため、個別の通報の審査結果はお伝えしていません。コミュニティの維持にご協力いただきありがとうございます。';

  @override
  String v3rSuccessId(String id) {
    return '通報番号 $id';
  }

  @override
  String get v3rBlockDone => 'ブロックしました：このユーザーのコンテンツはこの端末に表示されません。';

  @override
  String get v3rDuplicateTitle => 'すでに通報済みです';

  @override
  String v3rDuplicatePlatform(String category) {
    return '「$category」としてすでに通報済みです。Elixプラットフォーム管理者はこの通報を受け付けています。今回は再送信されません。';
  }

  @override
  String v3rDuplicateBoard(String category) {
    return '「$category」としてすでに通報済みです。この掲示板のモデレーターはこの通報を受け付けています。今回は再送信されません。';
  }

  @override
  String get v3rDuplicateExtra => '今回入力した補足情報は送信されませんでした。';

  @override
  String get v3rDuplicateOther => '別の理由を選択';

  @override
  String get v3rErrorUnknown => '通報が送信されたか確認できませんでした。入力内容はここに残っています。';

  @override
  String get v3rErrorSave =>
      '通報を送信できず、送信待ちとして保存することもできませんでした。入力内容はこの画面に残っています。';

  @override
  String get v3rRetry => '再試行';

  @override
  String get v3rPendingTitle => '未送信';

  @override
  String get v3rPendingBody =>
      '後で送信するために保存しました。オンラインになると再試行します。送信されるまで、審査担当者はこの通報を見ることができません。';

  @override
  String get v3rPendingView => '送信待ちの通報を表示';

  @override
  String get v3rPendingCancel => '送信待ちの通報をキャンセル';

  @override
  String get v3rPendingFailed => '送信できませんでした';

  @override
  String get v3rErrorAuth => 'セッションの有効期限が切れました。再度ログインして送信してください。';

  @override
  String get v3rErrorGone => 'このコンテンツは現在表示できないため、通報できません。';

  @override
  String get v3rErrorCategory =>
      'この対象にはこの通報理由を使用できません。別の理由を選択するか、後でもう一度お試しください。入力内容はここに残っています。';

  @override
  String get v3rErrorNoaccount => '現在、このアカウントは通報できません。';

  @override
  String v3rLimitBody(int minutes) {
    return '大量または不正な通報を防ぐため、短時間に送信できる通報の数には制限があります。$minutes分後にもう一度お試しください。入力内容はここに残っています。';
  }

  @override
  String get v3rLimitBodyUnknown =>
      '大量または不正な通報を防ぐため、短時間に送信できる通報の数には制限があります。後でもう一度お試しください。入力内容はここに残っています。';

  @override
  String get v3rSupport => 'サポートに連絡';

  @override
  String get v3rDiscardTitle => 'この通報を破棄しますか？';

  @override
  String get v3rDiscardKeep => '編集を続ける';

  @override
  String get v3rDiscardConfirm => '破棄';

  @override
  String get v3rModerationUnknown => 'その他の理由';

  @override
  String get v3rMenu => 'コンテンツの安全操作';

  @override
  String get v3rMember => 'Elixメンバー';

  @override
  String get v3rAnonymous => '匿名';

  @override
  String get v3rProfile => 'プロフィール';

  @override
  String get v3rPost => '投稿';

  @override
  String get v3rReply => '返信';

  @override
  String get v3rAiProfile => '自動化されたアカウント、または開示されていないAI利用の疑い';

  @override
  String get v3rConflict =>
      'この対象には別の通報が送信待ちとして保存されています。今回の入力内容はここに残っていますが、保存されていません。送信待ちの通報を表示して、再試行またはキャンセルしてください。';

  @override
  String get v3rAccountChanged => 'アカウントが変更されました。この画面を閉じて、最初からやり直してください。';

  @override
  String get v3rQueuedSaved => '入力内容は、この端末の非公開の通報送信待ちリストに保存されています。';

  @override
  String get v3rEdit => 'キャンセルして編集';

  @override
  String get v3rCancelFailed => '送信待ちの通報をキャンセルできませんでした。入力内容はここに残っています。';

  @override
  String get v3rRejected => 'サーバーはこの通報内容を受け付けませんでした。確認してもう一度お試しください。';

  @override
  String v3rMismatch(String category) {
    return 'この対象には別の理由による通報がすでにあります：$category。今回の通報は追加されませんでした。';
  }

  @override
  String get v3rInvalid => '選択した理由と説明の長さを確認してください。';

  @override
  String get v3rDeleteConfirm => 'この送信待ちの通報を削除しますか？';

  @override
  String get v3rOffline => 'あなたのアカウント、コンテンツへの参照情報、理由、説明が非公開で審査に送信されます。';

  @override
  String get v3rMisinfoQuestion => 'どのような問題があると思いますか？（任意、複数選択可）';

  @override
  String get v3rAiQuestion => 'どのようなことに気づきましたか？（任意、複数選択可）';

  @override
  String get v3rMisinfoUrl => '参考リンク（任意）';

  @override
  String get v3rMisinfoUrlError =>
      'http://またはhttps://で始まる有効なリンクを入力するか、この欄を空にしてください。';

  @override
  String get v3rCombinedError =>
      '選択肢、参考リンク、説明は合計2,000文字までです。短くしてから送信してください。入力内容はここに残っています。';

  @override
  String get v3rSigInaccurate => '事実と異なる';

  @override
  String get v3rSigOutdated => '古い情報';

  @override
  String get v3rSigMisleading => '文脈の切り取りまたは誤解を招く内容';

  @override
  String get v3rSigUnsourced => '根拠となる情報源がない';

  @override
  String get v3rSigHighFrequency => '短時間に大量の投稿';

  @override
  String get v3rSigRepeated => '同じ内容の繰り返し';

  @override
  String get v3rSigIrrelevant => '無関係な返信';

  @override
  String get v3rSigSimilar => '複数のアカウントで類似した内容';

  @override
  String get v3rSigExternal => '外部サイトへの頻繁なリンク';

  @override
  String get v3rSigAutomated => '人間を名乗っているが自動投稿のように見える';

  @override
  String get v3rProfileMisinfoError =>
      'プロフィールを誤った情報の疑いとして通報することはできません。特定の投稿または返信を通報するか、別の理由を選択してください。入力内容はここに残っています。';

  @override
  String get v3rSuccessTimeline => '通報は通常1週間以内に審査されます。';
}
