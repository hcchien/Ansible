// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Korean (`ko`).
class AppLocalizationsKo extends AppLocalizations {
  AppLocalizationsKo([String locale = 'ko']) : super(locale);

  @override
  String get appTitle => '엘릭스';

  @override
  String get settingsTitle => '설정';

  @override
  String get done => '완료';

  @override
  String get localIdentity => '로컬 신원';

  @override
  String get localDid => '로컬 DID';

  @override
  String get edit => '편집';

  @override
  String get identityAndDevice => '신원 및 기기';

  @override
  String get wallet => '지갑';

  @override
  String get walletSubtitleEmpty => '자격 증명 없음';

  @override
  String walletSubtitleCount(int count) {
    return '자격 증명 $count개';
  }

  @override
  String get empty => '비어 있음';

  @override
  String get sync => '동기화';

  @override
  String get syncSubtitle => 'Elix Relay 설정';

  @override
  String get configured => '설정';

  @override
  String get accessAudit => '접근 및 감사';

  @override
  String get accessAuditSubtitle => '누가 어떤 신원을 확인했는지';

  @override
  String get noSuspiciousAccess => '의심스러운 접근 0건';

  @override
  String get language => '언어';

  @override
  String get languageSubtitle => '앱 인터페이스 언어 선택';

  @override
  String get systemDefault => '시스템 기본값';

  @override
  String get daily => '일상';

  @override
  String get inbox => '받은 편지함';

  @override
  String get inboxSubtitle => '답글, 새 멤버, 동기화';

  @override
  String get notifications => '알림';

  @override
  String get notificationsSubtitle => '알림을 받을 항목 선택';

  @override
  String get light => '빛';

  @override
  String get readingPreferences => '읽기 환경설정';

  @override
  String get readingPreferencesSubtitle => '글자 크기, 줄 간격, 테마';

  @override
  String get defaultValue => '기본값';

  @override
  String get boundaries => '경계';

  @override
  String get lock => '잠그다';

  @override
  String get lockSubtitle => '앱을 빈 표지로 바꿔보세요';

  @override
  String get off => '끄다';

  @override
  String get backupRestore => '백업 및 복원';

  @override
  String get backupRestoreSubtitle => '암호 문구, 새 기기로 이전';

  @override
  String get notSet => '설정 안 됨';

  @override
  String get blockedList => '차단 목록';

  @override
  String get blockedListSubtitle => '서로를 볼 수 없습니다';

  @override
  String get about => 'Elix 정보';

  @override
  String get aboutSubtitle => '별 사이의 거리를 건너는 신호';

  @override
  String get manual => '사용 설명서';

  @override
  String get signOutDevice => '이 기기에서 로그아웃';

  @override
  String get signOutSubtitle => '데이터 유지; 다음에 패스키 필요';

  @override
  String get languagePickerTitle => '언어';

  @override
  String get languageSystemDescription => '이 기기의 언어 설정 사용';

  @override
  String get feedAll => '밥을 먹이다';

  @override
  String get feedFollowing => '수행원';

  @override
  String get feedBoards => '무대';

  @override
  String get searchBack => '← 초원';

  @override
  String get clear => '분명한';

  @override
  String get searchHint => '중얼거림, 메모, 토론 검색';

  @override
  String get searchScopeAll => '모두';

  @override
  String get searchScopeMy => '나의';

  @override
  String get searchScopeCircle => '원';

  @override
  String get searchScopePublic => '공공의';

  @override
  String searchResultCount(int count) {
    return '$count이 언급된 것을 발견했습니다.';
  }

  @override
  String get searchSortRelevant => '↓ 관련';

  @override
  String notesSectionCount(int count) {
    return '참고 사항 · $count';
  }

  @override
  String murmursSectionCount(int count) {
    return '중얼거림 · $count';
  }

  @override
  String threadsSectionCount(int count) {
    return '스레드 · $count';
  }

  @override
  String get noNotesYet => '아직 메모가 없습니다.';

  @override
  String get noMatchingNotes => '일치하는 메모 없음';

  @override
  String get noMurmursYet => '아직 잡음은 없습니다';

  @override
  String get noMatchingMurmurs => '어울리는 중얼거림 없음';

  @override
  String get noThreadsYet => '아직 스레드가 없습니다.';

  @override
  String get noMatchingThreads => '일치하는 스레드 없음';

  @override
  String get murmurTitle => '어렴풋한 말소리';

  @override
  String get local => '현지의';

  @override
  String get send => '보내다';

  @override
  String get murmurPrompt => '무슨 반쯤 형성된 것\n당신의 마음에 있습니까?';

  @override
  String get murmurPrivateHint =>
      '문장, 본능, 해결되지 않은 질문 모두 여기에 적합합니다. 다른 사람은 그것을 볼 수 없습니다.';

  @override
  String get murmurSyncHint =>
      '문장, 본능, 해결되지 않은 질문 모두 여기에 적합합니다. 이것은 동기화 가능으로 표시됩니다.';

  @override
  String get murmurInputHint => '제가 최근에 생각하고 있는 것은';

  @override
  String get murmurPrivateVisibilityHint => '나에게만';

  @override
  String get murmurUnlistedVisibilityHint => '동기화 가능하지만 목록에 없음';

  @override
  String get murmurPublicVisibilityHint => '공개적으로 게시';

  @override
  String get looseMurmurs => '헐렁한';

  @override
  String get looseMurmursEmpty => '보낸 중얼거림은 먼저 여기에 머물러라.';

  @override
  String get sent => '전송된';

  @override
  String get deletedMurmur => '중얼거림이 삭제되었습니다.';

  @override
  String get unused => '미사용';

  @override
  String referenceCount(int count) {
    return '$count 참조';
  }

  @override
  String get search => '검색';

  @override
  String get settingsNav => '설정';

  @override
  String get publicIdentity => '공공의 정체성';

  @override
  String get murmurTab => '어렴풋한 말소리';

  @override
  String get notesTab => '메모';

  @override
  String get discussionsTab => '무대';

  @override
  String get discussionsTabCompact => '무대';

  @override
  String get networkOnline => '온라인';

  @override
  String get networkOffline => '오프라인';

  @override
  String get networkChecking => '확인 중';

  @override
  String get workingNotes => '작업 노트';

  @override
  String get newest => '최신';

  @override
  String get oldest => '가장 오래된';

  @override
  String get newNote => '새 메모';

  @override
  String get drawInAction => '↗ 그리기';

  @override
  String get noLooseMurmursYet => '아직은 느슨한 중얼거림이 없습니다.';

  @override
  String get lineage => '혈통';

  @override
  String get noteCreated => '메모가 생성되었습니다.';

  @override
  String get cancel => '취소';

  @override
  String get draftLocal => '초안은 로컬에 유지됩니다.';

  @override
  String get editing => '편집';

  @override
  String get noteTitleHint => '메모 제목';

  @override
  String get noteTitleRequired => '제목을 입력하세요';

  @override
  String get noteBodyHint => '계속 쓰거나 아래에서 중얼거리는 소리를 끌어오세요...';

  @override
  String get noteBodyRequired => '메모 본문 입력';

  @override
  String get noteSubjectLabel => '이 메모';

  @override
  String get drawIn => '끌어들이다';

  @override
  String get noMurmursToDraw => '아직 끌어낼 수 있는 중얼거림이 없습니다.';

  @override
  String get noNotesDescription =>
      '중얼거림은 먼저 국부적으로 느슨해집니다. 연결되기 시작하면 메모 모양으로 만듭니다.';

  @override
  String get noteUpdated => '메모가 업데이트되었습니다.';

  @override
  String get visibilityUpdated => '공개 상태가 업데이트되었습니다.';

  @override
  String get lineageDescription => '중얼거림으로 형성된 음표는 여기에 소스 계보를 유지합니다.';

  @override
  String get notePrivateSummary => '아직은 다른 사람이 볼 수 없습니다.';

  @override
  String get noteNostrSummary => '게시는 이를 Nostr 릴레이로 보냅니다.';

  @override
  String get noteActivityPubSummary => '게시하면 이를 ActivityPub 릴레이로 보냅니다.';

  @override
  String get noteBothSummary => '게시하면 이를 Nostr 릴레이 및 ActivityPub 릴레이로 보냅니다.';

  @override
  String get noteLocalPublicSummary => '공개 상태이지만 아직 전송되지 않았습니다.';

  @override
  String get createDiscussion => '토론 만들기';

  @override
  String get chooseHostedBoard => '보드 선택';

  @override
  String get hostedBoardMissing => '먼저 Elix Relay 보드에 가입하거나 생성하세요.';

  @override
  String get hostedBoardRequired => '보드를 선택하세요';

  @override
  String get titleLabel => '제목';

  @override
  String get discussionTitleHint => '토론 제목 입력';

  @override
  String get titleRequired => '제목은 필수 항목입니다.';

  @override
  String get contentLabel => '콘텐츠';

  @override
  String get discussionContentHint => '토론 내용 입력';

  @override
  String get contentRequired => '콘텐츠가 필요합니다';

  @override
  String get create => '만들다';

  @override
  String get uncategorized => '분류되지 않음';

  @override
  String get addForumHostFirst =>
      '먼저 동기화 설정에서 Elix Relay를 추가하세요. 토론 게시판은 Elix Relays에 의해 만들어졌습니다.';

  @override
  String syncedPublicCount(int count) {
    return '동기화된 $count 공개 항목';
  }

  @override
  String get publicQueuedRelayFailed => '공개 콘텐츠가 대기열에 추가되었지만 릴레이 게시에 실패했습니다.';

  @override
  String get noWritableNostrRelay => '쓰기 가능한 Nostr 릴레이가 구성되지 않았습니다.';

  @override
  String syncFailedMessage(String error) {
    return '동기화 실패: $error';
  }

  @override
  String get justNow => '방금';

  @override
  String minutesAgo(int count) {
    return '$count분 전';
  }

  @override
  String hoursAgo(int count) {
    return '$count시간 전';
  }

  @override
  String daysAgo(int count) {
    return '$count일 전';
  }

  @override
  String get circleSection => '원';

  @override
  String get allActivity => '모든 활동';

  @override
  String boardCount(int count) {
    return '$count 보드';
  }

  @override
  String get manageSubscriptions => '구독 관리';

  @override
  String get newPost => '새 게시물';

  @override
  String get addBoardTooltip => '보드 추가';

  @override
  String get newDiscussion => '새로운 보드 스레드';

  @override
  String get createNewDiscussion => '보드 스레드 생성';

  @override
  String get boardsShort => '무대';

  @override
  String get manageBoardsShort => '보드 관리';

  @override
  String get aiAssistant => 'AI 어시스턴트';

  @override
  String get aiSummary => 'AI 요약';

  @override
  String get noPostsYet => '아직 피드 게시물이 없습니다.';

  @override
  String get subscribe => '구독하다';

  @override
  String get discussionAreaTitle => '밥을 먹이다';

  @override
  String get feedSocialIdentitySubtitle =>
      '메모와 중얼거림은 개인 게시물입니다. 당신을 팔로우하는 사람들은 자신의 피드에서 해당 내용을 볼 수 있습니다. 보드에는 공유 토론이 추가됩니다.';

  @override
  String get publicOpen => '사람 + 보드';

  @override
  String get noContentYet => '(아직 내용이 없습니다)';

  @override
  String commentsCount(int count) {
    return '$count 댓글';
  }

  @override
  String get manageBoards => '보드 관리';

  @override
  String get noBoardsYet => '아직 보드가 없습니다.';

  @override
  String get deleteBoard => '보드 삭제';

  @override
  String deleteBoardConfirm(String title) {
    return '\'$title\'을 삭제하시겠습니까? 이 작업은 취소할 수 없습니다.';
  }

  @override
  String get delete => '삭제';

  @override
  String get close => '닫다';

  @override
  String get addBoard => '보드 추가';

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
  String get v3rEntryPost => '이 게시물 신고';

  @override
  String get v3rEntryReply => '이 답글 신고';

  @override
  String get v3rEntryAccount => '이 계정 신고';

  @override
  String get v3rEntryBlock => '사용자 차단 및 신고';

  @override
  String get v3rEntryBlockHint => '내 기기에서만 이 사용자를 숨깁니다';

  @override
  String get v3rLogin => '신고하려면 로그인하세요. 추가 인증은 필요하지 않습니다.';

  @override
  String get v3rPickerPrompt => '신고 사유를 선택하세요';

  @override
  String get v3rGroupInfo => '정보 및 계정 신뢰성';

  @override
  String get v3rGroupAccount => '계정';

  @override
  String get v3rGroupBehavior => '행동 및 커뮤니티 규칙';

  @override
  String get v3rGroupOther => '기타 상황';

  @override
  String get v3rCatMisinfo => '허위 정보 의심';

  @override
  String get v3rCatMisinfoDesc => '부정확하거나 오해를 불러일으키거나 중요한 맥락이 누락됨';

  @override
  String get v3rCatAi => '자동화 또는 AI 계정 의심';

  @override
  String get v3rCatAiDesc => '이 콘텐츠의 작성자 신고';

  @override
  String get v3rCatHarassment => '괴롭힘 또는 공격';

  @override
  String get v3rCatImpersonation => '사칭';

  @override
  String get v3rCatSpam => '스팸';

  @override
  String get v3rCatIllegal => '불법 콘텐츠';

  @override
  String get v3rCatOfftopic => '주제에서 벗어남';

  @override
  String get v3rCatOther => '기타';

  @override
  String get v3rProfileMisinfoHint => '허위 정보를 신고하려면 특정 게시물이나 답글을 신고하세요.';

  @override
  String get v3rMisinfoOpinion => '단순히 의견이 다른 것만으로는 신고할 필요가 없습니다.';

  @override
  String get v3rNote => '간단한 설명 (선택 사항)';

  @override
  String get v3rMisinfoNotePlaceholder => '어느 부분이 의심스럽나요?';

  @override
  String get v3rNoteError => '설명은 최대 300자까지 입력할 수 있습니다. 내용을 줄인 후 제출하세요.';

  @override
  String get v3rOtherNote => '설명 (필수)';

  @override
  String get v3rOtherError => '기타를 선택한 경우 설명을 입력하세요.';

  @override
  String get v3rPrivacyInput => '신분증, 비밀번호 또는 기타 개인 정보를 입력하지 마세요.';

  @override
  String v3rAiTarget(String name) {
    return '이 계정 신고: $name';
  }

  @override
  String get v3rAiFromPost => '이 게시물에서 시작함';

  @override
  String get v3rAiFromReply => '이 답글에서 시작함';

  @override
  String get v3rAiHint => '증거를 제시할 필요는 없습니다. 글쓰기에 AI의 도움을 받는 것 자체는 위반이 아닙니다.';

  @override
  String get v3rAiSwitch => '특정인을 사칭하나요? 사칭 선택';

  @override
  String get v3rReviewerPlatform => 'Elix 플랫폼 관리자';

  @override
  String get v3rReviewerBoard => '이 게시판의 운영자';

  @override
  String get v3rBeforePrivate => '검토자만 볼 수 있음';

  @override
  String v3rBeforeManual(String reviewer) {
    return '$reviewer의 검토';
  }

  @override
  String get v3rBeforeNoaction => '자동 삭제나 제재 없음';

  @override
  String get v3rBeforePlatform =>
      'Elix 플랫폼 관리자가 신고를 직접 검토합니다. 신고로 인해 콘텐츠가 자동으로 삭제되거나 누군가 제재를 받지는 않습니다.';

  @override
  String get v3rBeforeBoard =>
      '이 게시판의 운영자가 신고를 직접 검토합니다. 신고로 인해 콘텐츠가 자동으로 삭제되거나 누군가 제재를 받지는 않습니다.';

  @override
  String get v3rSubmit => '신고 제출';

  @override
  String get v3rSubmitBlock => '차단하고 신고 제출';

  @override
  String get v3rSending => '전송 중…';

  @override
  String get v3rBack => '뒤로';

  @override
  String get v3rCancel => '취소';

  @override
  String get v3rClose => '닫기';

  @override
  String get v3rDone => '완료';

  @override
  String get v3rSuccessTitle => '신고가 접수되었습니다';

  @override
  String get v3rSuccessPlatform =>
      '신고로 인해 콘텐츠가 자동으로 삭제되거나 누군가 제재를 받지는 않습니다. Elix 플랫폼 관리자가 신고를 직접 검토합니다.';

  @override
  String get v3rSuccessBoard =>
      '신고로 인해 콘텐츠가 자동으로 삭제되거나 누군가 제재를 받지는 않습니다. 이 게시판의 운영자가 신고를 직접 검토합니다.';

  @override
  String get v3rSuccessAnonymous => '신고된 사용자는 누가 신고했는지 알 수 없습니다.';

  @override
  String get v3rSuccessRecorded => '검토자는 내 계정을 볼 수 있으며 신고 처리에만 사용합니다.';

  @override
  String get v3rSuccessPublic => '이 신고는 신고된 사용자나 다른 사용자에게 공개되지 않습니다.';

  @override
  String get v3rSuccessFeedback =>
      '관련 사용자의 개인정보를 보호하기 위해 개별 신고의 검토 결과는 알려드리지 않습니다. 커뮤니티를 지키는 데 도움을 주셔서 감사합니다.';

  @override
  String v3rSuccessId(String id) {
    return '신고 번호 $id';
  }

  @override
  String get v3rBlockDone => '차단됨: 이 사용자의 콘텐츠가 이 기기에 표시되지 않습니다.';

  @override
  String get v3rDuplicateTitle => '이미 신고했습니다';

  @override
  String v3rDuplicatePlatform(String category) {
    return '\"$category\" 사유로 이미 신고했습니다. Elix 플랫폼 관리자가 이 신고를 접수했습니다. 이번에는 다시 제출되지 않습니다.';
  }

  @override
  String v3rDuplicateBoard(String category) {
    return '\"$category\" 사유로 이미 신고했습니다. 이 게시판의 운영자가 이 신고를 접수했습니다. 이번에는 다시 제출되지 않습니다.';
  }

  @override
  String get v3rDuplicateExtra => '이번에 입력한 추가 내용은 전송되지 않았습니다.';

  @override
  String get v3rDuplicateOther => '다른 사유 선택';

  @override
  String get v3rErrorUnknown => '신고가 전송되었는지 확인할 수 없습니다. 입력한 내용은 여기에 남아 있습니다.';

  @override
  String get v3rErrorSave =>
      '신고를 전송하거나 전송 대기로 저장할 수 없습니다. 입력한 내용은 이 화면에 남아 있습니다.';

  @override
  String get v3rRetry => '다시 시도';

  @override
  String get v3rPendingTitle => '아직 전송되지 않음';

  @override
  String get v3rPendingBody =>
      '나중에 전송하도록 저장했으며 온라인 상태가 되면 다시 시도합니다. 전송되기 전까지 검토자는 이 신고를 볼 수 없습니다.';

  @override
  String get v3rPendingView => '전송 대기 중인 신고 보기';

  @override
  String get v3rPendingCancel => '전송 대기 중인 신고 취소';

  @override
  String get v3rPendingFailed => '전송하지 못함';

  @override
  String get v3rErrorAuth => '세션이 만료되었습니다. 다시 로그인한 후 제출하세요.';

  @override
  String get v3rErrorGone => '현재 이 콘텐츠를 볼 수 없어 신고할 수 없습니다.';

  @override
  String get v3rErrorCategory =>
      '이 대상에는 이 신고 사유를 사용할 수 없습니다. 다른 사유를 선택하거나 나중에 다시 시도하세요. 입력한 내용은 여기에 남아 있습니다.';

  @override
  String get v3rErrorNoaccount => '지금은 이 계정을 신고할 수 없습니다.';

  @override
  String v3rLimitBody(int minutes) {
    return '대량 신고나 신고 남용을 방지하기 위해 짧은 시간 동안 제출할 수 있는 신고 수가 제한됩니다. $minutes분 후 다시 시도하세요. 입력한 내용은 여기에 남아 있습니다.';
  }

  @override
  String get v3rLimitBodyUnknown =>
      '대량 신고나 신고 남용을 방지하기 위해 짧은 시간 동안 제출할 수 있는 신고 수가 제한됩니다. 나중에 다시 시도하세요. 입력한 내용은 여기에 남아 있습니다.';

  @override
  String get v3rSupport => '고객 지원에 문의';

  @override
  String get v3rDiscardTitle => '이 신고를 삭제할까요?';

  @override
  String get v3rDiscardKeep => '계속 편집';

  @override
  String get v3rDiscardConfirm => '삭제';

  @override
  String get v3rModerationUnknown => '기타 사유';

  @override
  String get v3rMenu => '콘텐츠 안전 작업';

  @override
  String get v3rMember => 'Elix 사용자';

  @override
  String get v3rAnonymous => '익명';

  @override
  String get v3rProfile => '프로필';

  @override
  String get v3rPost => '게시물';

  @override
  String get v3rReply => '답글';

  @override
  String get v3rAiProfile => '자동화된 계정 또는 공개되지 않은 AI 사용 의심';

  @override
  String get v3rConflict =>
      '이 대상에 대한 다른 신고가 이미 전송 대기 중입니다. 현재 입력한 내용은 여기에 남아 있지만 저장되지 않았습니다. 전송 대기 중인 신고를 확인하여 다시 시도하거나 취소하세요.';

  @override
  String get v3rAccountChanged => '계정이 변경되었습니다. 이 창을 닫고 다시 시작하세요.';

  @override
  String get v3rQueuedSaved => '입력한 내용은 이 기기의 비공개 신고 대기열에 저장되었습니다.';

  @override
  String get v3rEdit => '취소하고 편집';

  @override
  String get v3rCancelFailed => '전송 대기 중인 신고를 취소할 수 없습니다. 입력한 내용은 여기에 남아 있습니다.';

  @override
  String get v3rRejected => '서버가 이 신고 내용을 받아들이지 않았습니다. 확인 후 다시 시도하세요.';

  @override
  String v3rMismatch(String category) {
    return '이 대상에 다른 사유의 기존 신고가 있습니다: $category. 이번 신고는 추가되지 않았습니다.';
  }

  @override
  String get v3rInvalid => '선택한 사유와 설명의 길이를 확인하세요.';

  @override
  String get v3rDeleteConfirm => '전송 대기 중인 이 신고를 삭제할까요?';

  @override
  String get v3rOffline => '내 계정, 콘텐츠 참조 정보, 사유 및 설명이 비공개로 검토에 전달됩니다.';

  @override
  String get v3rMisinfoQuestion => '어떤 문제가 있다고 생각하나요? (선택 사항, 복수 선택 가능)';

  @override
  String get v3rAiQuestion => '어떤 점을 발견했나요? (선택 사항, 복수 선택 가능)';

  @override
  String get v3rMisinfoUrl => '참고 링크 (선택 사항)';

  @override
  String get v3rMisinfoUrlError =>
      'http:// 또는 https://로 시작하는 유효한 링크를 입력하거나 이 항목을 비워 두세요.';

  @override
  String get v3rCombinedError =>
      '선택한 항목, 참고 링크 및 설명은 합계 최대 2,000자까지 입력할 수 있습니다. 내용을 줄인 후 제출하세요. 입력한 내용은 여기에 남아 있습니다.';

  @override
  String get v3rSigInaccurate => '사실과 다름';

  @override
  String get v3rSigOutdated => '오래된 정보';

  @override
  String get v3rSigMisleading => '맥락에서 벗어났거나 오해를 불러일으킴';

  @override
  String get v3rSigUnsourced => '뒷받침할 출처 부족';

  @override
  String get v3rSigHighFrequency => '짧은 시간에 많은 게시물 작성';

  @override
  String get v3rSigRepeated => '반복되는 콘텐츠';

  @override
  String get v3rSigIrrelevant => '관련 없는 답글';

  @override
  String get v3rSigSimilar => '여러 계정의 유사한 콘텐츠';

  @override
  String get v3rSigExternal => '외부 사이트로 연결되는 잦은 링크';

  @override
  String get v3rSigAutomated => '사람이라고 주장하지만 자동으로 게시하는 것처럼 보임';

  @override
  String get v3rProfileMisinfoError =>
      '프로필은 허위 정보 의심으로 신고할 수 없습니다. 특정 게시물이나 답글을 신고하거나 다른 사유를 선택하세요. 입력한 내용은 여기에 남아 있습니다.';

  @override
  String get v3rSuccessTimeline => '신고는 보통 일주일 이내에 검토됩니다.';
}
