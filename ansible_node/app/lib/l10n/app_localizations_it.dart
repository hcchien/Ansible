// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Italian (`it`).
class AppLocalizationsIt extends AppLocalizations {
  AppLocalizationsIt([String locale = 'it']) : super(locale);

  @override
  String get appTitle => 'Elise';

  @override
  String get settingsTitle => 'IMPOSTAZIONI';

  @override
  String get done => 'Fine';

  @override
  String get localIdentity => 'Identità locale';

  @override
  String get localDid => 'DID locale';

  @override
  String get edit => 'Modifica';

  @override
  String get identityAndDevice => 'Identità e dispositivo';

  @override
  String get wallet => 'Portafoglio';

  @override
  String get walletSubtitleEmpty => 'Nessuna credenziale';

  @override
  String walletSubtitleCount(int count) {
    return '$count credenziali';
  }

  @override
  String get empty => 'Vuoto';

  @override
  String get sync => 'Sincronizza';

  @override
  String get syncSubtitle => 'Impostazioni Elix Relay';

  @override
  String get configured => 'Impostazioni';

  @override
  String get accessAudit => 'Accesso e audit';

  @override
  String get accessAuditSubtitle => 'Chi può vedere quale identità';

  @override
  String get noSuspiciousAccess => '0 accessi sospetti';

  @override
  String get language => 'Lingua';

  @override
  String get languageSubtitle => 'Scegli la lingua dell’interfaccia';

  @override
  String get systemDefault => 'Lingua di sistema';

  @override
  String get daily => 'Quotidiano';

  @override
  String get inbox => 'Posta in arrivo';

  @override
  String get inboxSubtitle => 'Risposte, nuovi membri e sincronizzazione';

  @override
  String get notifications => 'Notifiche';

  @override
  String get notificationsSubtitle => 'Scegli cosa può interromperti';

  @override
  String get light => 'Leggero';

  @override
  String get readingPreferences => 'Preferenze di lettura';

  @override
  String get readingPreferencesSubtitle =>
      'Dimensione testo, interlinea e tema';

  @override
  String get defaultValue => 'Predefinito';

  @override
  String get boundaries => 'Confini';

  @override
  String get lock => 'Serratura';

  @override
  String get lockSubtitle => 'Trasforma l\'app in una copertina vuota';

  @override
  String get off => 'Spento';

  @override
  String get backupRestore => 'Backup e ripristino';

  @override
  String get backupRestoreSubtitle =>
      'Passphrase e migrazione su un nuovo dispositivo';

  @override
  String get notSet => 'Non impostato';

  @override
  String get blockedList => 'Elenco bloccati';

  @override
  String get blockedListSubtitle => 'Non potete vedervi a vicenda';

  @override
  String get about => 'Informazioni su Elix';

  @override
  String get aboutSubtitle => 'Un segnale attraverso la distanza interstellare';

  @override
  String get manual => 'Manuale';

  @override
  String get signOutDevice => 'Disconnetti da questo dispositivo';

  @override
  String get signOutSubtitle =>
      'Conserva i dati; la prossima volta servirà una passkey';

  @override
  String get languagePickerTitle => 'Lingua';

  @override
  String get languageSystemDescription => 'Usa la lingua di questo dispositivo';

  @override
  String get feedAll => 'Foraggio';

  @override
  String get feedFollowing => 'Seguente';

  @override
  String get feedBoards => 'Tavole';

  @override
  String get searchBack => '← Prato';

  @override
  String get clear => 'Chiaro';

  @override
  String get searchHint => 'Cerca mormorii, appunti, discussioni';

  @override
  String get searchScopeAll => 'Tutto';

  @override
  String get searchScopeMy => 'Mio';

  @override
  String get searchScopeCircle => 'Cerchio';

  @override
  String get searchScopePublic => 'Pubblico';

  @override
  String searchResultCount(int count) {
    return 'Trovate menzioni $count';
  }

  @override
  String get searchSortRelevant => '↓ Rilevante';

  @override
  String notesSectionCount(int count) {
    return 'Note · $count';
  }

  @override
  String murmursSectionCount(int count) {
    return 'Mormorii · $count';
  }

  @override
  String threadsSectionCount(int count) {
    return 'Discussioni · $count';
  }

  @override
  String get noNotesYet => 'Nessuna nota ancora';

  @override
  String get noMatchingNotes => 'Nessuna nota corrispondente';

  @override
  String get noMurmursYet => 'Ancora nessun mormorio';

  @override
  String get noMatchingMurmurs => 'Nessun mormorio corrispondente';

  @override
  String get noThreadsYet => 'Nessun thread ancora';

  @override
  String get noMatchingThreads => 'Nessun thread corrispondente';

  @override
  String get murmurTitle => 'MORMORIO';

  @override
  String get local => 'Locale';

  @override
  String get send => 'Inviare';

  @override
  String get murmurPrompt => 'Che cosa formata a metà\nhai in mente?';

  @override
  String get murmurPrivateHint =>
      'Qui c\'entra una frase, un istinto, una questione irrisolta. Nessun altro lo vedrà.';

  @override
  String get murmurSyncHint =>
      'Qui c\'entra una frase, un istinto, una questione irrisolta. Questo sarà contrassegnato come sincronizzabile.';

  @override
  String get murmurInputHint => 'Quello a cui ho pensato ultimamente è';

  @override
  String get murmurPrivateVisibilityHint => 'Solo per me';

  @override
  String get murmurUnlistedVisibilityHint => 'Sincronizzabile ma non in elenco';

  @override
  String get murmurPublicVisibilityHint => 'Pubblica pubblicamente';

  @override
  String get looseMurmurs => 'Sciolto';

  @override
  String get looseMurmursEmpty => 'I mormorii inviati restano qui per primi.';

  @override
  String get sent => 'Inviato';

  @override
  String get deletedMurmur => 'Mormorio cancellato';

  @override
  String get unused => 'Inutilizzato';

  @override
  String referenceCount(int count) {
    return 'Riferimenti $count';
  }

  @override
  String get search => 'Cerca';

  @override
  String get settingsNav => 'Impostazioni';

  @override
  String get publicIdentity => 'Identità pubblica';

  @override
  String get murmurTab => 'Mormorio';

  @override
  String get notesTab => 'Note';

  @override
  String get discussionsTab => 'Tavole';

  @override
  String get discussionsTabCompact => 'Tavole';

  @override
  String get networkOnline => 'Online';

  @override
  String get networkOffline => 'Offline';

  @override
  String get networkChecking => 'Verifica';

  @override
  String get workingNotes => 'Note di lavoro';

  @override
  String get newest => 'Più recente';

  @override
  String get oldest => 'Il più antico';

  @override
  String get newNote => 'Nuova nota';

  @override
  String get drawInAction => '↗ Attrai';

  @override
  String get noLooseMurmursYet => 'Nessun mormorio sciolto ancora.';

  @override
  String get lineage => 'Lignaggio';

  @override
  String get noteCreated => 'Nota creata';

  @override
  String get cancel => 'Annulla';

  @override
  String get draftLocal => 'Il tiraggio rimane locale';

  @override
  String get editing => 'Modifica';

  @override
  String get noteTitleHint => 'Titolo della nota';

  @override
  String get noteTitleRequired => 'Inserisci un titolo';

  @override
  String get noteBodyHint =>
      'Continua a scrivere, o trascina un mormorio dal basso...';

  @override
  String get noteBodyRequired => 'Inserisci il corpo della nota';

  @override
  String get noteSubjectLabel => 'questa nota';

  @override
  String get drawIn => 'Attira';

  @override
  String get noMurmursToDraw => 'Nessun mormorio da attirare ancora.';

  @override
  String get noNotesDescription =>
      'I soffi rimangono inizialmente liberi a livello locale; quando iniziano a connettersi, modellali in una nota.';

  @override
  String get noteUpdated => 'Nota aggiornata';

  @override
  String get visibilityUpdated => 'Visibilità aggiornata';

  @override
  String get lineageDescription =>
      'Le note formate dai soffi mantengono qui la loro origine.';

  @override
  String get notePrivateSummary => 'Nessun altro può ancora vederlo';

  @override
  String get noteNostrSummary => 'La pubblicazione lo invia ai relè Nostr';

  @override
  String get noteActivityPubSummary =>
      'La pubblicazione lo invia al relè ActivityPub';

  @override
  String get noteBothSummary =>
      'La pubblicazione lo invia ai relè Nostr e al relè ActivityPub';

  @override
  String get noteLocalPublicSummary => 'Stato pubblico, ma non ancora inviato';

  @override
  String get createDiscussion => 'Crea discussione';

  @override
  String get chooseHostedBoard => 'Scegli la tavola';

  @override
  String get hostedBoardMissing =>
      'Unisciti o crea prima una scheda Elix Relay';

  @override
  String get hostedBoardRequired => 'Scegli una tavola';

  @override
  String get titleLabel => 'Titolo';

  @override
  String get discussionTitleHint => 'Inserisci il titolo della discussione';

  @override
  String get titleRequired => 'Il titolo è obbligatorio';

  @override
  String get contentLabel => 'Contenuto';

  @override
  String get discussionContentHint =>
      'Inserisci il contenuto della discussione';

  @override
  String get contentRequired => 'Il contenuto è obbligatorio';

  @override
  String get create => 'Creare';

  @override
  String get uncategorized => 'Senza categoria';

  @override
  String get addForumHostFirst =>
      'Aggiungi prima un relè Elix nelle impostazioni di sincronizzazione. I forum di discussione sono creati da Elix Relays.';

  @override
  String syncedPublicCount(int count) {
    return 'Elementi pubblici $count sincronizzati';
  }

  @override
  String get publicQueuedRelayFailed =>
      'Il contenuto pubblico è stato messo in coda, ma la pubblicazione tramite inoltro non è riuscita';

  @override
  String get noWritableNostrRelay =>
      'Nessun relè Nostr scrivibile è configurato';

  @override
  String syncFailedMessage(String error) {
    return 'Sincronizzazione non riuscita: $error';
  }

  @override
  String get justNow => 'Adesso';

  @override
  String minutesAgo(int count) {
    return '$count min fa';
  }

  @override
  String hoursAgo(int count) {
    return '$count h fa';
  }

  @override
  String daysAgo(int count) {
    return '$count g fa';
  }

  @override
  String get circleSection => 'Cerchio';

  @override
  String get allActivity => 'Tutte le attività';

  @override
  String boardCount(int count) {
    return 'Tavole $count';
  }

  @override
  String get manageSubscriptions => 'Gestisci abbonamenti';

  @override
  String get newPost => 'Nuovo messaggio';

  @override
  String get addBoardTooltip => 'Aggiungi tavola';

  @override
  String get newDiscussion => 'Nuovo thread della scheda';

  @override
  String get createNewDiscussion => 'Crea discussione sulla scheda';

  @override
  String get boardsShort => 'Tavole';

  @override
  String get manageBoardsShort => 'Gestisci bacheche';

  @override
  String get aiAssistant => 'Assistente AI';

  @override
  String get aiSummary => 'Riepilogo dell\'IA';

  @override
  String get noPostsYet => 'Nessun post nel feed ancora';

  @override
  String get subscribe => 'Iscriviti';

  @override
  String get discussionAreaTitle => 'Foraggio';

  @override
  String get feedSocialIdentitySubtitle =>
      'Note e Mormorii sono post personali. Le persone che ti seguono le vedono nel loro feed; le bacheche aggiungono discussioni condivise.';

  @override
  String get publicOpen => 'Persone + Tabelloni';

  @override
  String get noContentYet => '(Nessun contenuto ancora)';

  @override
  String commentsCount(int count) {
    return 'Commenti di $count';
  }

  @override
  String get manageBoards => 'Gestisci bacheche';

  @override
  String get noBoardsYet => 'Nessuna bacheca ancora';

  @override
  String get deleteBoard => 'Elimina bacheca';

  @override
  String deleteBoardConfirm(String title) {
    return 'Eliminare \"$title\"? Questa operazione non può essere annullata.';
  }

  @override
  String get delete => 'Eliminare';

  @override
  String get close => 'Vicino';

  @override
  String get addBoard => 'Aggiungi tavola';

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
  String get v3rEntryPost => 'Segnala questo post';

  @override
  String get v3rEntryReply => 'Segnala questa risposta';

  @override
  String get v3rEntryAccount => 'Segnala questo account';

  @override
  String get v3rEntryBlock => 'Blocca e segnala utente';

  @override
  String get v3rEntryBlockHint =>
      'Nasconde questo utente solo sul tuo dispositivo';

  @override
  String get v3rLogin =>
      'Accedi per segnalare. Non è richiesta alcuna verifica aggiuntiva.';

  @override
  String get v3rPickerPrompt => 'Scegli un motivo per la segnalazione';

  @override
  String get v3rGroupInfo => 'Credibilità delle informazioni e degli account';

  @override
  String get v3rGroupAccount => 'Account';

  @override
  String get v3rGroupBehavior => 'Comportamento e regole della community';

  @override
  String get v3rGroupOther => 'Altre situazioni';

  @override
  String get v3rCatMisinfo => 'Possibile disinformazione';

  @override
  String get v3rCatMisinfoDesc =>
      'Inesatto, fuorviante o privo di contesto importante';

  @override
  String get v3rCatAi => 'Possibile account automatizzato o gestito da IA';

  @override
  String get v3rCatAiDesc => 'Segnala l’autore di questo contenuto';

  @override
  String get v3rCatHarassment => 'Molestie o aggressioni';

  @override
  String get v3rCatImpersonation => 'Furto d’identità';

  @override
  String get v3rCatSpam => 'Spam';

  @override
  String get v3rCatIllegal => 'Contenuti illegali';

  @override
  String get v3rCatOfftopic => 'Fuori tema';

  @override
  String get v3rCatOther => 'Altro';

  @override
  String get v3rProfileMisinfoHint =>
      'Per segnalare una disinformazione, segnala un post o una risposta specifici.';

  @override
  String get v3rMisinfoOpinion =>
      'Una semplice divergenza di opinioni non richiede una segnalazione.';

  @override
  String get v3rNote => 'Brevi dettagli (facoltativo)';

  @override
  String get v3rMisinfoNotePlaceholder => 'Quale parte metti in dubbio?';

  @override
  String get v3rNoteError =>
      'I dettagli possono contenere fino a 300 caratteri. Accorcia il testo per inviare la segnalazione.';

  @override
  String get v3rOtherNote => 'Dettagli (obbligatorio)';

  @override
  String get v3rOtherError => 'Aggiungi dei dettagli quando scegli Altro.';

  @override
  String get v3rPrivacyInput =>
      'Non includere documenti d’identità, password o altre informazioni personali.';

  @override
  String v3rAiTarget(String name) {
    return 'Segnalazione di questo account: $name';
  }

  @override
  String get v3rAiFromPost => 'A partire da questo post';

  @override
  String get v3rAiFromReply => 'A partire da questa risposta';

  @override
  String get v3rAiHint =>
      'Non è necessario fornire prove. Usare l’IA come supporto alla scrittura non costituisce di per sé una violazione.';

  @override
  String get v3rAiSwitch =>
      'Si spaccia per una persona specifica? Scegli furto d’identità';

  @override
  String get v3rReviewerPlatform => 'gli amministratori della piattaforma Elix';

  @override
  String get v3rReviewerBoard => 'i moderatori di questo forum';

  @override
  String get v3rBeforePrivate => 'Visibile solo ai revisori';

  @override
  String v3rBeforeManual(String reviewer) {
    return 'Verifica a cura di: $reviewer';
  }

  @override
  String get v3rBeforeNoaction => 'Nessuna rimozione o sanzione automatica';

  @override
  String get v3rBeforePlatform =>
      'Gli amministratori della piattaforma Elix esamineranno manualmente la tua segnalazione. La segnalazione non comporta la rimozione automatica di contenuti né sanzioni automatiche.';

  @override
  String get v3rBeforeBoard =>
      'I moderatori di questo forum esamineranno manualmente la tua segnalazione. La segnalazione non comporta la rimozione automatica di contenuti né sanzioni automatiche.';

  @override
  String get v3rSubmit => 'Invia segnalazione';

  @override
  String get v3rSubmitBlock => 'Blocca e invia segnalazione';

  @override
  String get v3rSending => 'Invio in corso…';

  @override
  String get v3rBack => 'Indietro';

  @override
  String get v3rCancel => 'Annulla';

  @override
  String get v3rClose => 'Chiudi';

  @override
  String get v3rDone => 'Fine';

  @override
  String get v3rSuccessTitle => 'Segnalazione ricevuta';

  @override
  String get v3rSuccessPlatform =>
      'La segnalazione non comporta la rimozione automatica di contenuti né sanzioni automatiche. Gli amministratori della piattaforma Elix esamineranno manualmente la tua segnalazione.';

  @override
  String get v3rSuccessBoard =>
      'La segnalazione non comporta la rimozione automatica di contenuti né sanzioni automatiche. I moderatori di questo forum esamineranno manualmente la tua segnalazione.';

  @override
  String get v3rSuccessAnonymous =>
      'L’utente segnalato non saprà chi lo ha segnalato.';

  @override
  String get v3rSuccessRecorded =>
      'I revisori possono vedere il tuo account e lo usano solo per gestire la segnalazione.';

  @override
  String get v3rSuccessPublic =>
      'Questa segnalazione non sarà resa pubblica all’utente segnalato né ad altri utenti.';

  @override
  String get v3rSuccessFeedback =>
      'Per proteggere la privacy di tutti, non comunichiamo l’esito delle singole segnalazioni. Grazie per il tuo contributo alla cura della community.';

  @override
  String v3rSuccessId(String id) {
    return 'Segnalazione n. $id';
  }

  @override
  String get v3rBlockDone =>
      'Bloccato: i contenuti di questo utente non appariranno su questo dispositivo.';

  @override
  String get v3rDuplicateTitle => 'Hai già effettuato questa segnalazione';

  @override
  String v3rDuplicatePlatform(String category) {
    return 'Hai già segnalato questo come «$category». Gli amministratori della piattaforma Elix hanno ricevuto questa segnalazione. Non verrà inviata di nuovo.';
  }

  @override
  String v3rDuplicateBoard(String category) {
    return 'Hai già segnalato questo come «$category». I moderatori di questo forum hanno ricevuto questa segnalazione. Non verrà inviata di nuovo.';
  }

  @override
  String get v3rDuplicateExtra =>
      'I dettagli aggiuntivi inseriti questa volta non sono stati inviati.';

  @override
  String get v3rDuplicateOther => 'Scegli un altro motivo';

  @override
  String get v3rErrorUnknown =>
      'Non è stato possibile confermare l’invio della segnalazione. I tuoi dati sono ancora qui.';

  @override
  String get v3rErrorSave =>
      'Impossibile inviare la segnalazione o salvarla per un invio successivo. I tuoi dati sono ancora in questa schermata.';

  @override
  String get v3rRetry => 'Riprova';

  @override
  String get v3rPendingTitle => 'Non ancora consegnata';

  @override
  String get v3rPendingBody =>
      'Salvata per l’invio successivo; riproveremo quando sarai online. I revisori non possono vedere questa segnalazione finché non viene consegnata.';

  @override
  String get v3rPendingView => 'Visualizza segnalazioni in sospeso';

  @override
  String get v3rPendingCancel => 'Annulla segnalazione in sospeso';

  @override
  String get v3rPendingFailed => 'Invio non riuscito';

  @override
  String get v3rErrorAuth =>
      'La sessione è scaduta. Accedi di nuovo per inviare.';

  @override
  String get v3rErrorGone =>
      'Questo contenuto al momento non è disponibile e non può essere segnalato.';

  @override
  String get v3rErrorCategory =>
      'Questo motivo di segnalazione non è disponibile per questo elemento. Scegli un altro motivo o riprova più tardi. I tuoi dati sono ancora qui.';

  @override
  String get v3rErrorNoaccount =>
      'Al momento non è possibile segnalare questo account.';

  @override
  String v3rLimitBody(int minutes) {
    return 'Per prevenire segnalazioni massive o abusive, il numero di segnalazioni inviabili in un breve periodo è limitato. Riprova tra $minutes min. I tuoi dati sono ancora qui.';
  }

  @override
  String get v3rLimitBodyUnknown =>
      'Per prevenire segnalazioni massive o abusive, il numero di segnalazioni inviabili in un breve periodo è limitato. Riprova più tardi. I tuoi dati sono ancora qui.';

  @override
  String get v3rSupport => 'Contatta l’assistenza';

  @override
  String get v3rDiscardTitle => 'Eliminare questa segnalazione?';

  @override
  String get v3rDiscardKeep => 'Continua a modificare';

  @override
  String get v3rDiscardConfirm => 'Elimina';

  @override
  String get v3rModerationUnknown => 'Altro motivo';

  @override
  String get v3rMenu => 'Azioni di sicurezza per i contenuti';

  @override
  String get v3rMember => 'Membro di Elix';

  @override
  String get v3rAnonymous => 'Anonimo';

  @override
  String get v3rProfile => 'Profilo';

  @override
  String get v3rPost => 'Post';

  @override
  String get v3rReply => 'Risposta';

  @override
  String get v3rAiProfile =>
      'Possibile account automatizzato o uso non dichiarato dell’IA';

  @override
  String get v3rConflict =>
      'Per questo elemento è già in sospeso un’altra segnalazione. I tuoi dati attuali sono ancora qui, ma non sono stati salvati. Visualizza la segnalazione in sospeso per riprovare o annullarla.';

  @override
  String get v3rAccountChanged =>
      'L’account è cambiato. Chiudi questo pannello e ricomincia.';

  @override
  String get v3rQueuedSaved =>
      'I tuoi dati sono salvati nella tua coda privata di segnalazioni su questo dispositivo.';

  @override
  String get v3rEdit => 'Annulla e modifica';

  @override
  String get v3rCancelFailed =>
      'Impossibile annullare la segnalazione in sospeso. I tuoi dati sono ancora qui.';

  @override
  String get v3rRejected =>
      'Il server non ha accettato i dettagli di questa segnalazione. Controllali e riprova.';

  @override
  String v3rMismatch(String category) {
    return 'Una segnalazione esistente per questo elemento usa un motivo diverso: $category. Questa segnalazione non è stata aggiunta.';
  }

  @override
  String get v3rInvalid =>
      'Controlla il motivo selezionato e la lunghezza dei dettagli.';

  @override
  String get v3rDeleteConfirm => 'Eliminare questa segnalazione in sospeso?';

  @override
  String get v3rOffline =>
      'Il tuo account, il riferimento al contenuto, il motivo e i tuoi dettagli verranno inviati privatamente per la verifica.';

  @override
  String get v3rMisinfoQuestion =>
      'Cosa non ti sembra corretto? (Facoltativo, scelta multipla)';

  @override
  String get v3rAiQuestion =>
      'Che cosa hai notato? (Facoltativo, scelta multipla)';

  @override
  String get v3rMisinfoUrl => 'Link alla fonte (facoltativo)';

  @override
  String get v3rMisinfoUrlError =>
      'Inserisci un link valido che inizi con http:// o https://, oppure svuota questo campo.';

  @override
  String get v3rCombinedError =>
      'Le selezioni, il link alla fonte e i dettagli possono contenere complessivamente fino a 2.000 caratteri. Accorciali per inviare. I tuoi dati sono ancora qui.';

  @override
  String get v3rSigInaccurate => 'Non corrisponde ai fatti';

  @override
  String get v3rSigOutdated => 'Informazioni obsolete';

  @override
  String get v3rSigMisleading => 'Fuori contesto o fuorviante';

  @override
  String get v3rSigUnsourced => 'Mancano fonti a supporto';

  @override
  String get v3rSigHighFrequency => 'Molti post in poco tempo';

  @override
  String get v3rSigRepeated => 'Contenuti ripetuti';

  @override
  String get v3rSigIrrelevant => 'Risposte non pertinenti';

  @override
  String get v3rSigSimilar => 'Contenuti simili su più account';

  @override
  String get v3rSigExternal => 'Link frequenti a siti esterni';

  @override
  String get v3rSigAutomated =>
      'Dichiara di essere una persona ma sembra pubblicare automaticamente';

  @override
  String get v3rProfileMisinfoError =>
      'Non è possibile segnalare un profilo come possibile disinformazione. Segnala un post o una risposta specifici, oppure scegli un altro motivo. I tuoi dati sono ancora qui.';

  @override
  String get v3rSuccessTimeline =>
      'Le segnalazioni vengono solitamente esaminate entro una settimana.';
}
