// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for German (`de`).
class AppLocalizationsDe extends AppLocalizations {
  AppLocalizationsDe([String locale = 'de']) : super(locale);

  @override
  String get appTitle => 'Elix';

  @override
  String get settingsTitle => 'EINSTELLUNGEN';

  @override
  String get done => 'Fertig';

  @override
  String get localIdentity => 'Lokale Identität';

  @override
  String get localDid => 'Lokale DID';

  @override
  String get edit => 'Bearbeiten';

  @override
  String get identityAndDevice => 'Identität und Gerät';

  @override
  String get wallet => 'Wallet';

  @override
  String get walletSubtitleEmpty => 'Keine Nachweise';

  @override
  String walletSubtitleCount(int count) {
    return '$count Nachweise';
  }

  @override
  String get empty => 'Leer';

  @override
  String get sync => 'Synchronisieren';

  @override
  String get syncSubtitle => 'Elix Relay-Einstellungen';

  @override
  String get configured => 'Einstellungen';

  @override
  String get accessAudit => 'Zugriff und Audit';

  @override
  String get accessAuditSubtitle => 'Wer welche Identität sehen kann';

  @override
  String get noSuspiciousAccess => '0 verdächtige Zugriffe';

  @override
  String get language => 'Sprache';

  @override
  String get languageSubtitle => 'Sprache der App-Oberfläche wählen';

  @override
  String get systemDefault => 'Systemsprache';

  @override
  String get daily => 'Alltag';

  @override
  String get inbox => 'Posteingang';

  @override
  String get inboxSubtitle => 'Antworten, neue Mitglieder, Synchronisierung';

  @override
  String get notifications => 'Benachrichtigungen';

  @override
  String get notificationsSubtitle => 'Festlegen, was dich unterbrechen darf';

  @override
  String get light => 'Licht';

  @override
  String get readingPreferences => 'Leseeinstellungen';

  @override
  String get readingPreferencesSubtitle => 'Textgröße, Zeilenhöhe, Thema';

  @override
  String get defaultValue => 'Standard';

  @override
  String get boundaries => 'Grenzen';

  @override
  String get lock => 'Sperren';

  @override
  String get lockSubtitle => 'Verwandeln Sie die App in ein leeres Cover';

  @override
  String get off => 'Aus';

  @override
  String get backupRestore => 'Sichern und Wiederherstellen';

  @override
  String get backupRestoreSubtitle => 'Passphrase, Umzug auf ein neues Gerät';

  @override
  String get notSet => 'Nicht eingerichtet';

  @override
  String get blockedList => 'Blockierliste';

  @override
  String get blockedListSubtitle => 'Ihr könnt euch gegenseitig nicht sehen';

  @override
  String get about => 'Über Elix';

  @override
  String get aboutSubtitle => 'Ein Signal über interstellare Distanz';

  @override
  String get manual => 'Handbuch';

  @override
  String get signOutDevice => 'Von diesem Gerät abmelden';

  @override
  String get signOutSubtitle =>
      'Daten behalten; beim nächsten Mal ist ein Passkey nötig';

  @override
  String get languagePickerTitle => 'Sprache';

  @override
  String get languageSystemDescription =>
      'Spracheinstellung dieses Geräts verwenden';

  @override
  String get feedAll => 'Füttern';

  @override
  String get feedFollowing => 'Nachfolgend';

  @override
  String get feedBoards => 'Bretter';

  @override
  String get searchBack => '← Wiese';

  @override
  String get clear => 'Klar';

  @override
  String get searchHint => 'Suchen Sie nach Gemurmel, Notizen und Diskussionen';

  @override
  String get searchScopeAll => 'Alle';

  @override
  String get searchScopeMy => 'Mein';

  @override
  String get searchScopeCircle => 'Kreis';

  @override
  String get searchScopePublic => 'Öffentlich';

  @override
  String searchResultCount(int count) {
    return '$count-Erwähnungen gefunden';
  }

  @override
  String get searchSortRelevant => '↓ Relevant';

  @override
  String notesSectionCount(int count) {
    return 'Notizen · $count';
  }

  @override
  String murmursSectionCount(int count) {
    return 'Murmelt · $count';
  }

  @override
  String threadsSectionCount(int count) {
    return 'Themen · $count';
  }

  @override
  String get noNotesYet => 'Noch keine Notizen';

  @override
  String get noMatchingNotes => 'Keine passenden Notizen';

  @override
  String get noMurmursYet => 'Noch kein Murren';

  @override
  String get noMatchingMurmurs => 'Kein passendes Gemurmel';

  @override
  String get noThreadsYet => 'Noch keine Threads';

  @override
  String get noMatchingThreads => 'Keine passenden Threads';

  @override
  String get murmurTitle => 'MURMELN';

  @override
  String get local => 'Lokal';

  @override
  String get send => 'Schicken';

  @override
  String get murmurPrompt =>
      'Was für ein halbfertiges Ding\ngeht dir durch den Kopf?';

  @override
  String get murmurPrivateHint =>
      'Hier passt ein Satz, ein Instinkt, eine ungelöste Frage. Niemand sonst wird es sehen.';

  @override
  String get murmurSyncHint =>
      'Hier passt ein Satz, ein Instinkt, eine ungelöste Frage. Dieser wird als synchronisierbar markiert.';

  @override
  String get murmurInputHint =>
      'Worüber ich in letzter Zeit nachgedacht habe, ist';

  @override
  String get murmurPrivateVisibilityHint => 'Nur für mich';

  @override
  String get murmurUnlistedVisibilityHint =>
      'Synchronisierbar, aber nicht gelistet';

  @override
  String get murmurPublicVisibilityHint => 'Öffentlich veröffentlichen';

  @override
  String get looseMurmurs => 'Lose';

  @override
  String get looseMurmursEmpty => 'Gesendetes Murmeln bleibt zuerst hier.';

  @override
  String get sent => 'Gesendet';

  @override
  String get deletedMurmur => 'Murmeln gelöscht';

  @override
  String get unused => 'Unbenutzt';

  @override
  String referenceCount(int count) {
    return '$count-Referenzen';
  }

  @override
  String get search => 'Suchen';

  @override
  String get settingsNav => 'Einstellungen';

  @override
  String get publicIdentity => 'Öffentliche Identität';

  @override
  String get murmurTab => 'Murmeln';

  @override
  String get notesTab => 'Notizen';

  @override
  String get discussionsTab => 'Bretter';

  @override
  String get discussionsTabCompact => 'Bretter';

  @override
  String get networkOnline => 'Online';

  @override
  String get networkOffline => 'Offline';

  @override
  String get networkChecking => 'Wird geprüft';

  @override
  String get workingNotes => 'Arbeitsnotizen';

  @override
  String get newest => 'Neueste';

  @override
  String get oldest => 'Älteste';

  @override
  String get newNote => 'Neue Notiz';

  @override
  String get drawInAction => '↗ Einzeichnen';

  @override
  String get noLooseMurmursYet => 'Noch kein lockeres Gemurmel.';

  @override
  String get lineage => 'Abstammung';

  @override
  String get noteCreated => 'Notiz erstellt';

  @override
  String get cancel => 'Abbrechen';

  @override
  String get draftLocal => 'Draft bleibt lokal';

  @override
  String get editing => 'Bearbeitung';

  @override
  String get noteTitleHint => 'Titel der Notiz';

  @override
  String get noteTitleRequired => 'Geben Sie einen Titel ein';

  @override
  String get noteBodyHint =>
      'Schreiben Sie weiter oder ziehen Sie ein Murmeln von unten herein ...';

  @override
  String get noteBodyRequired => 'Geben Sie den Notiztext ein';

  @override
  String get noteSubjectLabel => 'dieser Hinweis';

  @override
  String get drawIn => 'Einziehen';

  @override
  String get noMurmursToDraw => 'Noch ist kein Murmeln zu hören.';

  @override
  String get noNotesDescription =>
      'Murmeltiere bleiben zunächst lokal locker; Wenn sie beginnen, sich zu verbinden, formen Sie sie zu einer Notiz.';

  @override
  String get noteUpdated => 'Hinweis aktualisiert';

  @override
  String get visibilityUpdated => 'Sichtbarkeit aktualisiert';

  @override
  String get lineageDescription =>
      'Aus Murmeln geformte Notizen behalten hier ihre ursprüngliche Abstammungslinie.';

  @override
  String get notePrivateSummary => 'Das kann noch niemand sonst sehen';

  @override
  String get noteNostrSummary => 'Publishing sendet dies an Nostr-Relays';

  @override
  String get noteActivityPubSummary =>
      'Publishing sendet dies an das ActivityPub-Relay';

  @override
  String get noteBothSummary =>
      'Die Veröffentlichung sendet dies an Nostr-Relays und das ActivityPub-Relay';

  @override
  String get noteLocalPublicSummary =>
      'Öffentlicher Status, aber noch nicht gesendet';

  @override
  String get createDiscussion => 'Diskussion erstellen';

  @override
  String get chooseHostedBoard => 'Wählen Sie ein Board';

  @override
  String get hostedBoardMissing =>
      'Treten Sie zunächst einem Elix-Relay-Board bei oder erstellen Sie ein solches';

  @override
  String get hostedBoardRequired => 'Wähle ein Board';

  @override
  String get titleLabel => 'Titel';

  @override
  String get discussionTitleHint => 'Geben Sie den Diskussionstitel ein';

  @override
  String get titleRequired => 'Titel ist erforderlich';

  @override
  String get contentLabel => 'Inhalt';

  @override
  String get discussionContentHint => 'Geben Sie Diskussionsinhalte ein';

  @override
  String get contentRequired => 'Inhalte sind erforderlich';

  @override
  String get create => 'Erstellen';

  @override
  String get uncategorized => 'Nicht kategorisiert';

  @override
  String get addForumHostFirst =>
      'Fügen Sie zunächst in den Synchronisierungseinstellungen ein Elix-Relay hinzu. Diskussionsforen werden von Elix Relays erstellt.';

  @override
  String syncedPublicCount(int count) {
    return 'Öffentliche $count-Elemente synchronisiert';
  }

  @override
  String get publicQueuedRelayFailed =>
      'Öffentliche Inhalte wurden in die Warteschlange gestellt, die Weiterleitungsveröffentlichung ist jedoch fehlgeschlagen';

  @override
  String get noWritableNostrRelay =>
      'Es ist kein beschreibbares Nostr-Relay konfiguriert';

  @override
  String syncFailedMessage(String error) {
    return 'Synchronisierung fehlgeschlagen: $error';
  }

  @override
  String get justNow => 'Gerade eben';

  @override
  String minutesAgo(int count) {
    return 'Vor $count Min.';
  }

  @override
  String hoursAgo(int count) {
    return 'Vor $count Std.';
  }

  @override
  String daysAgo(int count) {
    return 'Vor $count Tagen';
  }

  @override
  String get circleSection => 'Kreis';

  @override
  String get allActivity => 'Alle Aktivitäten';

  @override
  String boardCount(int count) {
    return '$count-Boards';
  }

  @override
  String get manageSubscriptions => 'Abonnements verwalten';

  @override
  String get newPost => 'Neuer Beitrag';

  @override
  String get addBoardTooltip => 'Board hinzufügen';

  @override
  String get newDiscussion => 'Neuer Board-Thread';

  @override
  String get createNewDiscussion => 'Erstellen Sie einen Board-Thread';

  @override
  String get boardsShort => 'Bretter';

  @override
  String get manageBoardsShort => 'Boards verwalten';

  @override
  String get aiAssistant => 'KI-Assistent';

  @override
  String get aiSummary => 'KI-Zusammenfassung';

  @override
  String get noPostsYet => 'Noch keine Feed-Beiträge';

  @override
  String get subscribe => 'Abonnieren';

  @override
  String get discussionAreaTitle => 'Füttern';

  @override
  String get feedSocialIdentitySubtitle =>
      'Notizen und Gemurmel sind persönliche Beiträge. Personen, die Ihnen folgen, sehen sie in ihrem Feed. Foren fügen gemeinsame Diskussionen hinzu.';

  @override
  String get publicOpen => 'Menschen + Boards';

  @override
  String get noContentYet => '(Noch kein Inhalt)';

  @override
  String commentsCount(int count) {
    return '$count-Kommentare';
  }

  @override
  String get manageBoards => 'Boards verwalten';

  @override
  String get noBoardsYet => 'Noch keine Boards';

  @override
  String get deleteBoard => 'Board löschen';

  @override
  String deleteBoardConfirm(String title) {
    return '„$title“ löschen? Dies kann nicht rückgängig gemacht werden.';
  }

  @override
  String get delete => 'Löschen';

  @override
  String get close => 'Schließen';

  @override
  String get addBoard => 'Board hinzufügen';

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
  String get v3rEntryPost => 'Diesen Beitrag melden';

  @override
  String get v3rEntryReply => 'Diese Antwort melden';

  @override
  String get v3rEntryAccount => 'Dieses Konto melden';

  @override
  String get v3rEntryBlock => 'Nutzer blockieren und melden';

  @override
  String get v3rEntryBlockHint =>
      'Blendet diesen Nutzer nur auf Ihrem Gerät aus';

  @override
  String get v3rLogin =>
      'Melden Sie sich an, um etwas zu melden. Eine zusätzliche Verifizierung ist nicht erforderlich.';

  @override
  String get v3rPickerPrompt => 'Wählen Sie einen Grund für die Meldung';

  @override
  String get v3rGroupInfo => 'Glaubwürdigkeit von Informationen und Konten';

  @override
  String get v3rGroupAccount => 'Konto';

  @override
  String get v3rGroupBehavior => 'Verhalten und Community-Regeln';

  @override
  String get v3rGroupOther => 'Andere Situationen';

  @override
  String get v3rCatMisinfo => 'Verdacht auf Falschinformation';

  @override
  String get v3rCatMisinfoDesc =>
      'Unrichtig, irreführend oder ohne wichtigen Kontext';

  @override
  String get v3rCatAi => 'Verdacht auf automatisiertes Konto oder KI-Konto';

  @override
  String get v3rCatAiDesc => 'Den Autor dieses Inhalts melden';

  @override
  String get v3rCatHarassment => 'Belästigung oder Angriffe';

  @override
  String get v3rCatImpersonation => 'Identitätsvortäuschung';

  @override
  String get v3rCatSpam => 'Spam';

  @override
  String get v3rCatIllegal => 'Illegale Inhalte';

  @override
  String get v3rCatOfftopic => 'Off-Topic';

  @override
  String get v3rCatOther => 'Sonstiges';

  @override
  String get v3rProfileMisinfoHint =>
      'Um Falschinformationen zu melden, melden Sie einen bestimmten Beitrag oder eine Antwort.';

  @override
  String get v3rMisinfoOpinion =>
      'Eine abweichende Meinung allein muss nicht gemeldet werden.';

  @override
  String get v3rNote => 'Kurze Erläuterung (optional)';

  @override
  String get v3rMisinfoNotePlaceholder => 'Welchen Teil stellen Sie infrage?';

  @override
  String get v3rNoteError =>
      'Die Erläuterung darf höchstens 300 Zeichen lang sein. Kürzen Sie Ihren Text, um die Meldung zu senden.';

  @override
  String get v3rOtherNote => 'Erläuterung (erforderlich)';

  @override
  String get v3rOtherError =>
      'Fügen Sie eine Erläuterung hinzu, wenn Sie „Sonstiges“ wählen.';

  @override
  String get v3rPrivacyInput =>
      'Geben Sie keine Ausweisdokumente, Passwörter oder anderen persönlichen Daten an.';

  @override
  String v3rAiTarget(String name) {
    return 'Dieses Konto wird gemeldet: $name';
  }

  @override
  String get v3rAiFromPost => 'Ausgehend von diesem Beitrag';

  @override
  String get v3rAiFromReply => 'Ausgehend von dieser Antwort';

  @override
  String get v3rAiHint =>
      'Sie müssen keinen Nachweis erbringen. KI als Schreibhilfe zu nutzen, ist für sich genommen kein Verstoß.';

  @override
  String get v3rAiSwitch =>
      'Gibt sich die Person als jemand Bestimmtes aus? Identitätsvortäuschung wählen';

  @override
  String get v3rReviewerPlatform => 'Elix-Plattformadministratoren';

  @override
  String get v3rReviewerBoard => 'die Moderatoren dieses Forums';

  @override
  String get v3rBeforePrivate => 'Nur für Prüfende sichtbar';

  @override
  String v3rBeforeManual(String reviewer) {
    return 'Geprüft durch $reviewer';
  }

  @override
  String get v3rBeforeNoaction => 'Keine automatische Entfernung oder Sanktion';

  @override
  String get v3rBeforePlatform =>
      'Elix-Plattformadministratoren prüfen Ihre Meldung manuell. Durch eine Meldung werden keine Inhalte automatisch entfernt und keine Personen sanktioniert.';

  @override
  String get v3rBeforeBoard =>
      'Die Moderatoren dieses Forums prüfen Ihre Meldung manuell. Durch eine Meldung werden keine Inhalte automatisch entfernt und keine Personen sanktioniert.';

  @override
  String get v3rSubmit => 'Meldung senden';

  @override
  String get v3rSubmitBlock => 'Blockieren und Meldung senden';

  @override
  String get v3rSending => 'Wird gesendet…';

  @override
  String get v3rBack => 'Zurück';

  @override
  String get v3rCancel => 'Abbrechen';

  @override
  String get v3rClose => 'Schließen';

  @override
  String get v3rDone => 'Fertig';

  @override
  String get v3rSuccessTitle => 'Meldung eingegangen';

  @override
  String get v3rSuccessPlatform =>
      'Durch eine Meldung werden keine Inhalte automatisch entfernt und keine Personen sanktioniert. Elix-Plattformadministratoren prüfen Ihre Meldung manuell.';

  @override
  String get v3rSuccessBoard =>
      'Durch eine Meldung werden keine Inhalte automatisch entfernt und keine Personen sanktioniert. Die Moderatoren dieses Forums prüfen Ihre Meldung manuell.';

  @override
  String get v3rSuccessAnonymous =>
      'Der gemeldete Nutzer erfährt nicht, wer ihn gemeldet hat.';

  @override
  String get v3rSuccessRecorded =>
      'Prüfende können Ihr Konto sehen und nutzen es ausschließlich zur Bearbeitung der Meldung.';

  @override
  String get v3rSuccessPublic =>
      'Diese Meldung wird weder dem gemeldeten Nutzer noch anderen Nutzern offengelegt.';

  @override
  String get v3rSuccessFeedback =>
      'Zum Schutz der Privatsphäre aller Beteiligten teilen wir keine Ergebnisse einzelner Meldungen mit. Danke, dass Sie die Community mitgestalten.';

  @override
  String v3rSuccessId(String id) {
    return 'Meldung Nr. $id';
  }

  @override
  String get v3rBlockDone =>
      'Blockiert: Die Inhalte dieses Nutzers werden auf diesem Gerät nicht mehr angezeigt.';

  @override
  String get v3rDuplicateTitle => 'Sie haben dies bereits gemeldet';

  @override
  String v3rDuplicatePlatform(String category) {
    return 'Sie haben dies bereits als „$category“ gemeldet. Die Elix-Plattformadministratoren haben diese Meldung erhalten. Sie wird nicht erneut gesendet.';
  }

  @override
  String v3rDuplicateBoard(String category) {
    return 'Sie haben dies bereits als „$category“ gemeldet. Die Moderatoren dieses Forums haben diese Meldung erhalten. Sie wird nicht erneut gesendet.';
  }

  @override
  String get v3rDuplicateExtra =>
      'Die diesmal eingegebenen zusätzlichen Angaben wurden nicht gesendet.';

  @override
  String get v3rDuplicateOther => 'Anderen Grund wählen';

  @override
  String get v3rErrorUnknown =>
      'Wir konnten nicht bestätigen, ob Ihre Meldung gesendet wurde. Ihre Angaben sind weiterhin hier.';

  @override
  String get v3rErrorSave =>
      'Ihre Meldung konnte weder gesendet noch zum späteren Senden gespeichert werden. Ihre Angaben befinden sich weiterhin auf diesem Bildschirm.';

  @override
  String get v3rRetry => 'Erneut versuchen';

  @override
  String get v3rPendingTitle => 'Noch nicht zugestellt';

  @override
  String get v3rPendingBody =>
      'Zum späteren Senden gespeichert. Wenn Sie online sind, versuchen wir es erneut. Prüfende sehen diese Meldung erst nach der Zustellung.';

  @override
  String get v3rPendingView => 'Ausstehende Meldungen anzeigen';

  @override
  String get v3rPendingCancel => 'Ausstehende Meldung abbrechen';

  @override
  String get v3rPendingFailed => 'Senden fehlgeschlagen';

  @override
  String get v3rErrorAuth =>
      'Ihre Sitzung ist abgelaufen. Melden Sie sich erneut an, um die Meldung zu senden.';

  @override
  String get v3rErrorGone =>
      'Dieser Inhalt ist derzeit nicht verfügbar und kann nicht gemeldet werden.';

  @override
  String get v3rErrorCategory =>
      'Dieser Meldegrund ist für dieses Ziel nicht verfügbar. Wählen Sie einen anderen Grund oder versuchen Sie es später erneut. Ihre Angaben sind weiterhin hier.';

  @override
  String get v3rErrorNoaccount =>
      'Dieses Konto kann derzeit nicht gemeldet werden.';

  @override
  String v3rLimitBody(int minutes) {
    return 'Um massenhafte oder missbräuchliche Meldungen zu verhindern, ist die Anzahl der Meldungen innerhalb kurzer Zeit begrenzt. Versuchen Sie es in $minutes Min. erneut. Ihre Angaben sind weiterhin hier.';
  }

  @override
  String get v3rLimitBodyUnknown =>
      'Um massenhafte oder missbräuchliche Meldungen zu verhindern, ist die Anzahl der Meldungen innerhalb kurzer Zeit begrenzt. Versuchen Sie es später erneut. Ihre Angaben sind weiterhin hier.';

  @override
  String get v3rSupport => 'Support kontaktieren';

  @override
  String get v3rDiscardTitle => 'Diese Meldung verwerfen?';

  @override
  String get v3rDiscardKeep => 'Weiter bearbeiten';

  @override
  String get v3rDiscardConfirm => 'Verwerfen';

  @override
  String get v3rModerationUnknown => 'Anderer Grund';

  @override
  String get v3rMenu => 'Sicherheitsaktionen für Inhalte';

  @override
  String get v3rMember => 'Elix-Mitglied';

  @override
  String get v3rAnonymous => 'Anonym';

  @override
  String get v3rProfile => 'Profil';

  @override
  String get v3rPost => 'Beitrag';

  @override
  String get v3rReply => 'Antwort';

  @override
  String get v3rAiProfile =>
      'Vermutlich automatisiertes Konto oder nicht offengelegte Nutzung von KI';

  @override
  String get v3rConflict =>
      'Für dieses Ziel ist bereits eine andere Meldung zum Senden gespeichert. Ihre aktuellen Angaben sind weiterhin hier, wurden aber nicht gespeichert. Öffnen Sie die ausstehende Meldung, um sie erneut zu senden oder abzubrechen.';

  @override
  String get v3rAccountChanged =>
      'Ihr Konto hat sich geändert. Schließen Sie diesen Bereich und beginnen Sie erneut.';

  @override
  String get v3rQueuedSaved =>
      'Ihre Angaben sind in Ihrer privaten Warteschlange für Meldungen auf diesem Gerät gespeichert.';

  @override
  String get v3rEdit => 'Abbrechen und bearbeiten';

  @override
  String get v3rCancelFailed =>
      'Die ausstehende Meldung konnte nicht abgebrochen werden. Ihre Angaben sind weiterhin hier.';

  @override
  String get v3rRejected =>
      'Der Server hat diese Angaben nicht akzeptiert. Überprüfen Sie sie und versuchen Sie es erneut.';

  @override
  String v3rMismatch(String category) {
    return 'Eine bestehende Meldung zu diesem Ziel hat einen anderen Grund: $category. Diese Meldung wurde nicht hinzugefügt.';
  }

  @override
  String get v3rInvalid =>
      'Überprüfen Sie den gewählten Grund und die Länge Ihrer Erläuterung.';

  @override
  String get v3rDeleteConfirm => 'Diese ausstehende Meldung löschen?';

  @override
  String get v3rOffline =>
      'Ihr Konto, der Verweis auf den Inhalt, der Grund und Ihre Erläuterung werden vertraulich zur Prüfung übermittelt.';

  @override
  String get v3rMisinfoQuestion =>
      'Was scheint nicht zu stimmen? (Optional, Mehrfachauswahl möglich)';

  @override
  String get v3rAiQuestion =>
      'Was ist Ihnen aufgefallen? (Optional, Mehrfachauswahl möglich)';

  @override
  String get v3rMisinfoUrl => 'Quellenlink (optional)';

  @override
  String get v3rMisinfoUrlError =>
      'Geben Sie einen gültigen Link ein, der mit http:// oder https:// beginnt, oder leeren Sie dieses Feld.';

  @override
  String get v3rCombinedError =>
      'Ihre Auswahl, der Quellenlink und die Erläuterung dürfen zusammen höchstens 2.000 Zeichen umfassen. Kürzen Sie sie, um die Meldung zu senden. Ihre Eingaben sind weiterhin hier.';

  @override
  String get v3rSigInaccurate => 'Entspricht nicht den Tatsachen';

  @override
  String get v3rSigOutdated => 'Veraltete Informationen';

  @override
  String get v3rSigMisleading =>
      'Aus dem Zusammenhang gerissen oder irreführend';

  @override
  String get v3rSigUnsourced => 'Keine belegenden Quellen';

  @override
  String get v3rSigHighFrequency => 'Viele Beiträge in kurzer Zeit';

  @override
  String get v3rSigRepeated => 'Wiederholte Inhalte';

  @override
  String get v3rSigIrrelevant => 'Unpassende Antworten';

  @override
  String get v3rSigSimilar => 'Ähnliche Inhalte über mehrere Konten hinweg';

  @override
  String get v3rSigExternal => 'Häufige Links zu externen Websites';

  @override
  String get v3rSigAutomated =>
      'Gibt sich als Mensch aus, scheint aber automatisch zu posten';

  @override
  String get v3rProfileMisinfoError =>
      'Profile können nicht als vermutete Falschinformation gemeldet werden. Melden Sie einen bestimmten Beitrag oder eine Antwort, oder wählen Sie einen anderen Grund. Ihre Angaben sind weiterhin hier.';

  @override
  String get v3rSuccessTimeline =>
      'Meldungen werden in der Regel innerhalb einer Woche geprüft.';
}
