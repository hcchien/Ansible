import '../services/v3_report_categories.dart';
import '../services/v3_safety_state.dart';
import 'app_localizations.dart';

String v3ReportReasonLabel(AppLocalizations l, String code) => switch (code) {
  V3ReportCategories.spam => l.v3rCatSpam,
  V3ReportCategories.harassment => l.v3rCatHarassment,
  V3ReportCategories.illegalContent => l.v3rCatIllegal,
  V3ReportCategories.offTopic => l.v3rCatOfftopic,
  V3ReportCategories.impersonation => l.v3rCatImpersonation,
  V3ReportCategories.suspectedMisinformation => l.v3rCatMisinfo,
  V3ReportCategories.suspectedAutomatedAccount => l.v3rCatAi,
  V3ReportCategories.other => l.v3rCatOther,
  _ => l.v3rModerationUnknown,
};

/// All reviewer and completion copy is isolated here for future UX updates.
/// The app does not notify reporters about individual review outcomes.
abstract final class V3ReportReviewerCopy {
  static String _name(AppLocalizations l, V3ReportReviewer? reviewer) =>
      switch (reviewer) {
        V3ReportReviewer.board => l.v3rReviewerBoard,
        V3ReportReviewer.platform || null => l.v3rReviewerPlatform,
      };

  static String manual(AppLocalizations l, [V3ReportReviewer? reviewer]) =>
      l.v3rBeforeManual(_name(l, reviewer));

  static String before(AppLocalizations l, [V3ReportReviewer? reviewer]) =>
      switch (reviewer) {
        V3ReportReviewer.board => l.v3rBeforeBoard,
        V3ReportReviewer.platform || null => l.v3rBeforePlatform,
      };

  static String success(AppLocalizations l, [V3ReportReviewer? reviewer]) =>
      switch (reviewer) {
        V3ReportReviewer.board => l.v3rSuccessBoard,
        V3ReportReviewer.platform || null => l.v3rSuccessPlatform,
      };

  static String duplicate(
    AppLocalizations l,
    String category, [
    V3ReportReviewer? reviewer,
  ]) => switch (reviewer) {
    V3ReportReviewer.board => l.v3rDuplicateBoard(category),
    V3ReportReviewer.platform || null => l.v3rDuplicatePlatform(category),
  };

  static String feedback(AppLocalizations l) => l.v3rSuccessFeedback;

  static List<String> completion(
    AppLocalizations l,
    String reason, [
    V3ReportReviewer? reviewer,
  ]) => [
    if (reviewer != V3ReportReviewer.board &&
        (reviewer == V3ReportReviewer.platform ||
            V3ReportCategories.isNew(reason)))
      l.v3rSuccessTimeline,
    feedback(l),
  ];

  static String detached(AppLocalizations l, {required bool duplicate}) =>
      [duplicate ? l.v3rDuplicateTitle : l.v3rSuccessTitle, feedback(l)]
          .join(' · ');
}

String v3ReportSignalLabel(AppLocalizations l, String signal) =>
    switch (signal) {
      'inaccurate' => l.v3rSigInaccurate,
      'outdated' => l.v3rSigOutdated,
      'misleading' => l.v3rSigMisleading,
      'unsourced' => l.v3rSigUnsourced,
      'high_frequency' => l.v3rSigHighFrequency,
      'repeated_content' => l.v3rSigRepeated,
      'irrelevant_replies' => l.v3rSigIrrelevant,
      'similar_across_accounts' => l.v3rSigSimilar,
      'external_link_flood' => l.v3rSigExternal,
      'appears_automated' => l.v3rSigAutomated,
      _ => l.v3rModerationUnknown,
    };

String v3ReportInvalidCategory(
  AppLocalizations l,
  String reason,
  String entityType,
) {
  if ((entityType == 'profile' || entityType == 'user') &&
      reason == V3ReportCategories.suspectedMisinformation) {
    return l.v3rProfileMisinfoError;
  }
  if (reason == V3ReportCategories.other) return l.v3rOtherError;
  return l.v3rErrorCategory;
}

String v3ReportPendingMessage(AppLocalizations l, V3PendingReport p) {
  switch (p.failure) {
    case V3ReportFailure.unsupportedCategory:
      return v3ReportInvalidCategory(l, p.reasonCode, p.entityType);
    case V3ReportFailure.rejected:
      return l.v3rRejected;
    case V3ReportFailure.invalidSourceUrl:
      return v3ReportSourceError(l, server: true);
    case V3ReportFailure.invalidSignals:
      return v3ReportSignalsError(l);
    case V3ReportFailure.unauthorized:
      return l.v3rErrorAuth;
    case V3ReportFailure.rateLimited:
      if (p.retryAt != null) {
        final ms = p.retryAt!.difference(DateTime.now()).inMilliseconds;
        final minutes = ms <= 0 ? 0 : (ms / 60000).ceil();
        return l.v3rLimitBody(minutes);
      }
      return l.v3rLimitBodyUnknown;
    case V3ReportFailure.contentUnavailable:
      return p.entityType == 'profile' ? l.v3rErrorNoaccount : l.v3rErrorGone;
    case V3ReportFailure.categoryMismatch:
      return l.v3rMismatch(v3ReportReasonLabel(l, p.existingReason ?? ''));
    case V3ReportFailure.network:
    case null:
      return l.v3rPendingBody;
  }
}

String _v3DetailError(AppLocalizations l, int index) {
  final language = l.localeName.split(RegExp('[-_]')).first;
  return (_v3DetailErrors[language] ?? _v3DetailErrors['en']!)[index];
}

String v3ReportSourceError(AppLocalizations l, {bool server = false}) =>
    _v3DetailError(l, server ? 1 : 0);
String v3ReportSignalsError(AppLocalizations l) => _v3DetailError(l, 2);

const _v3DetailErrors = <String, List<String>>{
  'en': [
    'Enter a valid http:// or https:// link with no more than 2,048 characters, or clear this field.',
    'The server did not accept this source link. Check or remove it, then try again.',
    'The server did not accept the selected signals. Change your selection or clear it, then try again.',
  ],
  'zh': [
    '請輸入有效的 http:// 或 https:// 連結，最多 2,048 字，或清除這一欄。',
    '伺服器未接受這個參考連結。請修改或清除後再試。',
    '伺服器未接受所選的狀況。請調整或清除選項後再試。',
  ],
  'de': [
    'Geben Sie einen gültigen http://- oder https://-Link mit höchstens 2.048 Zeichen ein oder leeren Sie dieses Feld.',
    'Der Server hat diesen Quellenlink nicht akzeptiert. Korrigieren oder entfernen Sie ihn und versuchen Sie es erneut.',
    'Der Server hat die ausgewählten Hinweise nicht akzeptiert. Ändern oder entfernen Sie die Auswahl und versuchen Sie es erneut.',
  ],
  'es': [
    'Introduce un enlace http:// o https:// válido de hasta 2048 caracteres, o borra este campo.',
    'El servidor no aceptó este enlace de fuente. Corrígelo o elimínalo e inténtalo de nuevo.',
    'El servidor no aceptó las señales seleccionadas. Cambia o borra tu selección e inténtalo de nuevo.',
  ],
  'fr': [
    'Saisissez un lien http:// ou https:// valide de 2 048 caractères maximum, ou effacez ce champ.',
    'Le serveur n’a pas accepté ce lien source. Corrigez-le ou supprimez-le, puis réessayez.',
    'Le serveur n’a pas accepté les indices sélectionnés. Modifiez ou effacez votre sélection, puis réessayez.',
  ],
  'it': [
    'Inserisci un link http:// o https:// valido di massimo 2.048 caratteri, oppure svuota questo campo.',
    'Il server non ha accettato questo link alla fonte. Correggilo o rimuovilo e riprova.',
    'Il server non ha accettato i segnali selezionati. Modifica o cancella la selezione e riprova.',
  ],
  'ja': [
    'http:// または https:// で始まる有効なリンクを2,048文字以内で入力するか、この欄を空にしてください。',
    'サーバーはこの参考リンクを受け付けませんでした。修正または削除して、もう一度お試しください。',
    'サーバーは選択された項目を受け付けませんでした。選択を変更または解除して、もう一度お試しください。',
  ],
  'ko': [
    'http:// 또는 https://로 시작하는 유효한 링크를 2,048자 이내로 입력하거나 이 항목을 비워 두세요.',
    '서버가 이 출처 링크를 허용하지 않았습니다. 수정하거나 삭제한 후 다시 시도하세요.',
    '서버가 선택한 항목을 허용하지 않았습니다. 선택을 변경하거나 해제한 후 다시 시도하세요.',
  ],
};
