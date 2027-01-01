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
