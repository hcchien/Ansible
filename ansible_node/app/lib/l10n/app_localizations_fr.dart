// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for French (`fr`).
class AppLocalizationsFr extends AppLocalizations {
  AppLocalizationsFr([String locale = 'fr']) : super(locale);

  @override
  String get appTitle => 'Élix';

  @override
  String get settingsTitle => 'RÉGLAGES';

  @override
  String get done => 'Terminé';

  @override
  String get localIdentity => 'Identité locale';

  @override
  String get localDid => 'DID local';

  @override
  String get edit => 'Modifier';

  @override
  String get identityAndDevice => 'Identité et appareil';

  @override
  String get wallet => 'Portefeuille';

  @override
  String get walletSubtitleEmpty => 'Aucun justificatif';

  @override
  String walletSubtitleCount(int count) {
    return '$count justificatifs';
  }

  @override
  String get empty => 'Vide';

  @override
  String get sync => 'Synchronisation';

  @override
  String get syncSubtitle => 'Réglages Elix Relay';

  @override
  String get configured => 'Réglages';

  @override
  String get accessAudit => 'Accès et audit';

  @override
  String get accessAuditSubtitle => 'Qui peut voir quelle identité';

  @override
  String get noSuspiciousAccess => '0 accès suspect';

  @override
  String get language => 'Langue';

  @override
  String get languageSubtitle => 'Choisir la langue de l’interface';

  @override
  String get systemDefault => 'Langue du système';

  @override
  String get daily => 'Quotidien';

  @override
  String get inbox => 'Boîte de réception';

  @override
  String get inboxSubtitle => 'Réponses, nouveaux membres, synchronisation';

  @override
  String get notifications => 'Notifications';

  @override
  String get notificationsSubtitle => 'Choisir ce qui peut vous interrompre';

  @override
  String get light => 'Lumière';

  @override
  String get readingPreferences => 'Préférences de lecture';

  @override
  String get readingPreferencesSubtitle => 'Taille du texte, interligne, thème';

  @override
  String get defaultValue => 'Par défaut';

  @override
  String get boundaries => 'Limites';

  @override
  String get lock => 'Verrouillage';

  @override
  String get lockSubtitle =>
      'Transformez l\'application en une couverture vierge';

  @override
  String get off => 'Désactivé';

  @override
  String get backupRestore => 'Sauvegarde et restauration';

  @override
  String get backupRestoreSubtitle =>
      'Phrase secrète, migration vers un nouvel appareil';

  @override
  String get notSet => 'Non défini';

  @override
  String get blockedList => 'Liste de blocage';

  @override
  String get blockedListSubtitle => 'Vous ne pouvez pas vous voir mutuellement';

  @override
  String get about => 'À propos d’Elix';

  @override
  String get aboutSubtitle => 'Un signal à travers la distance interstellaire';

  @override
  String get manual => 'Manuel';

  @override
  String get signOutDevice => 'Se déconnecter de cet appareil';

  @override
  String get signOutSubtitle =>
      'Conserver les données ; passkey requise la prochaine fois';

  @override
  String get languagePickerTitle => 'Langue';

  @override
  String get languageSystemDescription => 'Utiliser la langue de cet appareil';

  @override
  String get feedAll => 'Alimentation';

  @override
  String get feedFollowing => 'Suivant';

  @override
  String get feedBoards => 'Planches';

  @override
  String get searchBack => '← Prairie';

  @override
  String get clear => 'Clair';

  @override
  String get searchHint =>
      'Rechercher des murmures, des notes, des discussions';

  @override
  String get searchScopeAll => 'Tous';

  @override
  String get searchScopeMy => 'Mon';

  @override
  String get searchScopeCircle => 'Cercle';

  @override
  String get searchScopePublic => 'Publique';

  @override
  String searchResultCount(int count) {
    return 'Mentions $count trouvées';
  }

  @override
  String get searchSortRelevant => '↓ Pertinent';

  @override
  String notesSectionCount(int count) {
    return 'Remarques · $count';
  }

  @override
  String murmursSectionCount(int count) {
    return 'Murmures · $count';
  }

  @override
  String threadsSectionCount(int count) {
    return 'Sujets · $count';
  }

  @override
  String get noNotesYet => 'Aucune note pour l\'instant';

  @override
  String get noMatchingNotes => 'Aucune note correspondante';

  @override
  String get noMurmursYet => 'Pas encore de murmures';

  @override
  String get noMatchingMurmurs => 'Aucun murmure correspondant';

  @override
  String get noThreadsYet => 'Pas encore de sujets';

  @override
  String get noMatchingThreads => 'Aucun fil correspondant';

  @override
  String get murmurTitle => 'MURMURE';

  @override
  String get local => 'Locale';

  @override
  String get send => 'Envoyer';

  @override
  String get murmurPrompt =>
      'Quelle chose à moitié formée\nest dans votre esprit ?';

  @override
  String get murmurPrivateHint =>
      'Une phrase, un instinct, une question non résolue ont leur place ici. Personne d\'autre ne le verra.';

  @override
  String get murmurSyncHint =>
      'Une phrase, un instinct, une question non résolue ont leur place ici. Celui-ci sera marqué synchronisable.';

  @override
  String get murmurInputHint =>
      'Ce à quoi j\'ai pensé ces derniers temps, c\'est';

  @override
  String get murmurPrivateVisibilityHint => 'Seulement pour moi';

  @override
  String get murmurUnlistedVisibilityHint =>
      'Synchronisable mais non répertorié';

  @override
  String get murmurPublicVisibilityHint => 'Publier publiquement';

  @override
  String get looseMurmurs => 'Lâche';

  @override
  String get looseMurmursEmpty =>
      'Les murmures envoyés restent ici en premier.';

  @override
  String get sent => 'Envoyé';

  @override
  String get deletedMurmur => 'Murmure supprimé';

  @override
  String get unused => 'Inutilisé';

  @override
  String referenceCount(int count) {
    return 'Références $count';
  }

  @override
  String get search => 'Rechercher';

  @override
  String get settingsNav => 'Réglages';

  @override
  String get publicIdentity => 'Identité publique';

  @override
  String get murmurTab => 'Murmure';

  @override
  String get notesTab => 'Remarques';

  @override
  String get discussionsTab => 'Planches';

  @override
  String get discussionsTabCompact => 'Planches';

  @override
  String get networkOnline => 'En ligne';

  @override
  String get networkOffline => 'Hors ligne';

  @override
  String get networkChecking => 'Vérification';

  @override
  String get workingNotes => 'Notes de travail';

  @override
  String get newest => 'Le plus récent';

  @override
  String get oldest => 'Le plus ancien';

  @override
  String get newNote => 'Nouvelle remarque';

  @override
  String get drawInAction => '↗ Attirer';

  @override
  String get noLooseMurmursYet => 'Pas encore de murmures lâches.';

  @override
  String get lineage => 'Lignée';

  @override
  String get noteCreated => 'Note créée';

  @override
  String get cancel => 'Annuler';

  @override
  String get draftLocal => 'Le tirage reste local';

  @override
  String get editing => 'Édition';

  @override
  String get noteTitleHint => 'Titre de la note';

  @override
  String get noteTitleRequired => 'Entrez un titre';

  @override
  String get noteBodyHint =>
      'Continuez à écrire, ou faites glisser un murmure d\'en bas...';

  @override
  String get noteBodyRequired => 'Saisir le corps de la note';

  @override
  String get noteSubjectLabel => 'cette note';

  @override
  String get drawIn => 'Dessiner';

  @override
  String get noMurmursToDraw => 'Aucun murmure à capter pour l’instant.';

  @override
  String get noNotesDescription =>
      'Les murmures restent d\'abord lâches localement ; quand ils commencent à se connecter, façonnez-les en une note.';

  @override
  String get noteUpdated => 'Remarque mise à jour';

  @override
  String get visibilityUpdated => 'Visibilité mise à jour';

  @override
  String get lineageDescription =>
      'Les notes façonnées à partir de murmures conservent ici leur lignée source.';

  @override
  String get notePrivateSummary => 'Personne d\'autre ne peut encore voir ça';

  @override
  String get noteNostrSummary => 'La publication envoie ceci aux relais Nostr';

  @override
  String get noteActivityPubSummary =>
      'La publication envoie ceci au relais ActivityPub';

  @override
  String get noteBothSummary =>
      'La publication envoie cela aux relais Nostr et au relais ActivityPub';

  @override
  String get noteLocalPublicSummary => 'État public, mais pas encore envoyé';

  @override
  String get createDiscussion => 'Créer une discussion';

  @override
  String get chooseHostedBoard => 'Choisir le tableau';

  @override
  String get hostedBoardMissing =>
      'Rejoignez ou créez d\'abord un forum Elix Relay';

  @override
  String get hostedBoardRequired => 'Choisissez une planche';

  @override
  String get titleLabel => 'Titre';

  @override
  String get discussionTitleHint => 'Entrez le titre de la discussion';

  @override
  String get titleRequired => 'Le titre est requis';

  @override
  String get contentLabel => 'Contenu';

  @override
  String get discussionContentHint => 'Entrez le contenu de la discussion';

  @override
  String get contentRequired => 'Le contenu est requis';

  @override
  String get create => 'Créer';

  @override
  String get uncategorized => 'Non classé';

  @override
  String get addForumHostFirst =>
      'Ajoutez d’abord un relais Elix dans les paramètres de synchronisation. Les forums de discussion sont créés par Elix Relays.';

  @override
  String syncedPublicCount(int count) {
    return 'Éléments publics $count synchronisés';
  }

  @override
  String get publicQueuedRelayFailed =>
      'Le contenu public a été mis en file d\'attente, mais la publication relais a échoué';

  @override
  String get noWritableNostrRelay =>
      'Aucun relais Nostr inscriptible n\'est configuré';

  @override
  String syncFailedMessage(String error) {
    return 'Échec de la synchronisation : $error';
  }

  @override
  String get justNow => 'À l’instant';

  @override
  String minutesAgo(int count) {
    return 'Il y a $count min';
  }

  @override
  String hoursAgo(int count) {
    return 'Il y a $count h';
  }

  @override
  String daysAgo(int count) {
    return 'Il y a $count j';
  }

  @override
  String get circleSection => 'Cercle';

  @override
  String get allActivity => 'Toutes les activités';

  @override
  String boardCount(int count) {
    return 'Cartes $count';
  }

  @override
  String get manageSubscriptions => 'Gérer les abonnements';

  @override
  String get newPost => 'Nouveau message';

  @override
  String get addBoardTooltip => 'Ajouter un tableau';

  @override
  String get newDiscussion => 'Nouveau fil de discussion';

  @override
  String get createNewDiscussion => 'Créer un fil de discussion sur le forum';

  @override
  String get boardsShort => 'Planches';

  @override
  String get manageBoardsShort => 'Gérer les tableaux';

  @override
  String get aiAssistant => 'Assistant IA';

  @override
  String get aiSummary => 'Résumé de l\'IA';

  @override
  String get noPostsYet => 'Aucune publication dans le fil pour l\'instant';

  @override
  String get subscribe => 'S\'abonner';

  @override
  String get discussionAreaTitle => 'Alimentation';

  @override
  String get feedSocialIdentitySubtitle =>
      'Les notes et les murmures sont des messages personnels. Les personnes qui vous suivent les voient dans leur flux ; les tableaux ajoutent des discussions partagées.';

  @override
  String get publicOpen => 'Personnes + tableaux';

  @override
  String get noContentYet => '(Pas encore de contenu)';

  @override
  String commentsCount(int count) {
    return 'Commentaires sur $count';
  }

  @override
  String get manageBoards => 'Gérer les tableaux';

  @override
  String get noBoardsYet => 'Pas encore de tableaux';

  @override
  String get deleteBoard => 'Supprimer le tableau';

  @override
  String deleteBoardConfirm(String title) {
    return 'Supprimer \"$title\" ? Cela ne peut pas être annulé.';
  }

  @override
  String get delete => 'Supprimer';

  @override
  String get close => 'Fermer';

  @override
  String get addBoard => 'Ajouter un tableau';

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
  String get v3rEntryPost => 'Signaler cette publication';

  @override
  String get v3rEntryReply => 'Signaler cette réponse';

  @override
  String get v3rEntryAccount => 'Signaler ce compte';

  @override
  String get v3rEntryBlock => 'Bloquer et signaler cet utilisateur';

  @override
  String get v3rEntryBlockHint =>
      'Masque cet utilisateur uniquement sur votre appareil';

  @override
  String get v3rLogin =>
      'Connectez-vous pour signaler. Aucune vérification supplémentaire n’est requise.';

  @override
  String get v3rPickerPrompt => 'Choisissez un motif de signalement';

  @override
  String get v3rGroupInfo => 'Crédibilité des informations et des comptes';

  @override
  String get v3rGroupAccount => 'Compte';

  @override
  String get v3rGroupBehavior => 'Comportement et règles de la communauté';

  @override
  String get v3rGroupOther => 'Autres situations';

  @override
  String get v3rCatMisinfo => 'Désinformation suspectée';

  @override
  String get v3rCatMisinfoDesc =>
      'Inexact, trompeur ou dépourvu de contexte important';

  @override
  String get v3rCatAi => 'Compte suspecté d’être automatisé ou géré par IA';

  @override
  String get v3rCatAiDesc => 'Signaler l’auteur de ce contenu';

  @override
  String get v3rCatHarassment => 'Harcèlement ou agression';

  @override
  String get v3rCatImpersonation => 'Usurpation d’identité';

  @override
  String get v3rCatSpam => 'Courrier indésirable';

  @override
  String get v3rCatIllegal => 'Contenu illégal';

  @override
  String get v3rCatOfftopic => 'Hors sujet';

  @override
  String get v3rCatOther => 'Autre';

  @override
  String get v3rProfileMisinfoHint =>
      'Pour signaler une désinformation, signalez une publication ou une réponse précise.';

  @override
  String get v3rMisinfoOpinion =>
      'Une simple divergence d’opinion n’a pas besoin d’être signalée.';

  @override
  String get v3rNote => 'Brèves précisions (facultatif)';

  @override
  String get v3rMisinfoNotePlaceholder =>
      'Quelle partie vous semble douteuse ?';

  @override
  String get v3rNoteError =>
      'Les précisions peuvent contenir jusqu’à 300 caractères. Raccourcissez votre texte pour envoyer le signalement.';

  @override
  String get v3rOtherNote => 'Précisions (obligatoire)';

  @override
  String get v3rOtherError =>
      'Ajoutez des précisions lorsque vous choisissez Autre.';

  @override
  String get v3rPrivacyInput =>
      'N’incluez pas de pièces d’identité, de mots de passe ni d’autres données personnelles.';

  @override
  String v3rAiTarget(String name) {
    return 'Signalement de ce compte : $name';
  }

  @override
  String get v3rAiFromPost => 'À partir de cette publication';

  @override
  String get v3rAiFromReply => 'À partir de cette réponse';

  @override
  String get v3rAiHint =>
      'Vous n’avez pas besoin de fournir de preuve. L’utilisation de l’IA comme aide à la rédaction ne constitue pas en soi une infraction.';

  @override
  String get v3rAiSwitch =>
      'Usurpe l’identité d’une personne précise ? Choisir l’usurpation d’identité';

  @override
  String get v3rReviewerPlatform => 'les administrateurs de la plateforme Elix';

  @override
  String get v3rReviewerBoard => 'les modérateurs de ce forum';

  @override
  String get v3rBeforePrivate =>
      'Visible uniquement par les personnes chargées de l’examen';

  @override
  String v3rBeforeManual(String reviewer) {
    return 'Examen par $reviewer';
  }

  @override
  String get v3rBeforeNoaction => 'Aucune suppression ni sanction automatique';

  @override
  String get v3rBeforePlatform =>
      'Les administrateurs de la plateforme Elix examineront manuellement votre signalement. Le signalement n’entraîne ni suppression automatique de contenu ni sanction automatique.';

  @override
  String get v3rBeforeBoard =>
      'Les modérateurs de ce forum examineront manuellement votre signalement. Le signalement n’entraîne ni suppression automatique de contenu ni sanction automatique.';

  @override
  String get v3rSubmit => 'Envoyer le signalement';

  @override
  String get v3rSubmitBlock => 'Bloquer et envoyer le signalement';

  @override
  String get v3rSending => 'Envoi en cours…';

  @override
  String get v3rBack => 'Retour';

  @override
  String get v3rCancel => 'Annuler';

  @override
  String get v3rClose => 'Fermer';

  @override
  String get v3rDone => 'Terminé';

  @override
  String get v3rSuccessTitle => 'Signalement reçu';

  @override
  String get v3rSuccessPlatform =>
      'Le signalement n’entraîne ni suppression automatique de contenu ni sanction automatique. Les administrateurs de la plateforme Elix examineront manuellement votre signalement.';

  @override
  String get v3rSuccessBoard =>
      'Le signalement n’entraîne ni suppression automatique de contenu ni sanction automatique. Les modérateurs de ce forum examineront manuellement votre signalement.';

  @override
  String get v3rSuccessAnonymous =>
      'L’utilisateur signalé ne saura pas qui l’a signalé.';

  @override
  String get v3rSuccessRecorded =>
      'Les personnes chargées de l’examen peuvent voir votre compte et l’utilisent uniquement pour traiter le signalement.';

  @override
  String get v3rSuccessPublic =>
      'Ce signalement ne sera divulgué ni à l’utilisateur signalé ni aux autres utilisateurs.';

  @override
  String get v3rSuccessFeedback =>
      'Pour protéger la vie privée de chacun, nous ne communiquons pas le résultat des signalements individuels. Merci de contribuer à préserver la communauté.';

  @override
  String v3rSuccessId(String id) {
    return 'Signalement n° $id';
  }

  @override
  String get v3rBlockDone =>
      'Bloqué : le contenu de cet utilisateur n’apparaîtra plus sur cet appareil.';

  @override
  String get v3rDuplicateTitle => 'Vous avez déjà effectué ce signalement';

  @override
  String v3rDuplicatePlatform(String category) {
    return 'Vous avez déjà effectué ce signalement pour le motif « $category ». Les administrateurs de la plateforme Elix ont reçu ce signalement. Il ne sera pas envoyé à nouveau.';
  }

  @override
  String v3rDuplicateBoard(String category) {
    return 'Vous avez déjà effectué ce signalement pour le motif « $category ». Les modérateurs de ce forum ont reçu ce signalement. Il ne sera pas envoyé à nouveau.';
  }

  @override
  String get v3rDuplicateExtra =>
      'Les précisions saisies cette fois n’ont pas été envoyées.';

  @override
  String get v3rDuplicateOther => 'Choisir un autre motif';

  @override
  String get v3rErrorUnknown =>
      'Nous n’avons pas pu confirmer l’envoi de votre signalement. Vos informations sont toujours là.';

  @override
  String get v3rErrorSave =>
      'Impossible d’envoyer votre signalement ou de le mettre en attente. Vos informations sont toujours affichées sur cet écran.';

  @override
  String get v3rRetry => 'Réessayer';

  @override
  String get v3rPendingTitle => 'Pas encore transmis';

  @override
  String get v3rPendingBody =>
      'Enregistré pour un envoi ultérieur ; une nouvelle tentative aura lieu lorsque vous serez en ligne. Les personnes chargées de l’examen ne voient pas ce signalement avant sa transmission.';

  @override
  String get v3rPendingView => 'Voir les signalements en attente';

  @override
  String get v3rPendingCancel => 'Annuler le signalement en attente';

  @override
  String get v3rPendingFailed => 'Échec de l’envoi';

  @override
  String get v3rErrorAuth =>
      'Votre session a expiré. Reconnectez-vous pour envoyer le signalement.';

  @override
  String get v3rErrorGone =>
      'Ce contenu est actuellement indisponible et ne peut pas être signalé.';

  @override
  String get v3rErrorCategory =>
      'Ce motif de signalement n’est pas disponible pour cet élément. Choisissez un autre motif ou réessayez plus tard. Vos informations sont toujours là.';

  @override
  String get v3rErrorNoaccount =>
      'Ce compte ne peut pas être signalé pour le moment.';

  @override
  String v3rLimitBody(int minutes) {
    return 'Afin d’éviter les signalements en masse ou abusifs, le nombre de signalements sur une courte période est limité. Réessayez dans $minutes min. Vos informations sont toujours là.';
  }

  @override
  String get v3rLimitBodyUnknown =>
      'Afin d’éviter les signalements en masse ou abusifs, le nombre de signalements sur une courte période est limité. Réessayez plus tard. Vos informations sont toujours là.';

  @override
  String get v3rSupport => 'Contacter l’assistance';

  @override
  String get v3rDiscardTitle => 'Abandonner ce signalement ?';

  @override
  String get v3rDiscardKeep => 'Continuer la modification';

  @override
  String get v3rDiscardConfirm => 'Abandonner';

  @override
  String get v3rModerationUnknown => 'Autre motif';

  @override
  String get v3rMenu => 'Actions de sécurité du contenu';

  @override
  String get v3rMember => 'Membre d’Elix';

  @override
  String get v3rAnonymous => 'Anonyme';

  @override
  String get v3rProfile => 'Profil';

  @override
  String get v3rPost => 'Publication';

  @override
  String get v3rReply => 'Réponse';

  @override
  String get v3rAiProfile =>
      'Compte suspecté d’être automatisé ou utilisation non déclarée de l’IA';

  @override
  String get v3rConflict =>
      'Un autre signalement pour cet élément est déjà en attente. Vos informations actuelles sont toujours là, mais n’ont pas été enregistrées. Consultez le signalement en attente pour le renvoyer ou l’annuler.';

  @override
  String get v3rAccountChanged =>
      'Votre compte a changé. Fermez ce panneau et recommencez.';

  @override
  String get v3rQueuedSaved =>
      'Vos informations sont enregistrées dans votre file privée de signalements sur cet appareil.';

  @override
  String get v3rEdit => 'Annuler et modifier';

  @override
  String get v3rCancelFailed =>
      'Impossible d’annuler le signalement en attente. Vos informations sont toujours là.';

  @override
  String get v3rRejected =>
      'Le serveur n’a pas accepté les informations de ce signalement. Vérifiez-les et réessayez.';

  @override
  String v3rMismatch(String category) {
    return 'Un signalement existant pour cet élément utilise un autre motif : $category. Ce signalement n’a pas été ajouté.';
  }

  @override
  String get v3rInvalid =>
      'Vérifiez le motif sélectionné et la longueur de vos précisions.';

  @override
  String get v3rDeleteConfirm => 'Supprimer ce signalement en attente ?';

  @override
  String get v3rOffline =>
      'Votre compte, la référence du contenu, le motif et vos précisions seront transmis de manière privée pour examen.';

  @override
  String get v3rMisinfoQuestion =>
      'Qu’est-ce qui vous semble anormal ? (Facultatif, plusieurs choix possibles)';

  @override
  String get v3rAiQuestion =>
      'Qu’avez-vous remarqué ? (Facultatif, plusieurs choix possibles)';

  @override
  String get v3rMisinfoUrl => 'Lien vers une source (facultatif)';

  @override
  String get v3rMisinfoUrlError =>
      'Saisissez un lien valide commençant par http:// ou https://, ou effacez ce champ.';

  @override
  String get v3rCombinedError =>
      'Vos sélections, le lien vers la source et vos précisions peuvent contenir jusqu’à 2 000 caractères au total. Raccourcissez-les pour envoyer le signalement. Votre saisie est toujours là.';

  @override
  String get v3rSigInaccurate => 'Ne correspond pas aux faits';

  @override
  String get v3rSigOutdated => 'Information obsolète';

  @override
  String get v3rSigMisleading => 'Sorti de son contexte ou trompeur';

  @override
  String get v3rSigUnsourced => 'Absence de sources à l’appui';

  @override
  String get v3rSigHighFrequency => 'Nombreuses publications en peu de temps';

  @override
  String get v3rSigRepeated => 'Contenu répété';

  @override
  String get v3rSigIrrelevant => 'Réponses hors sujet';

  @override
  String get v3rSigSimilar => 'Contenu similaire sur plusieurs comptes';

  @override
  String get v3rSigExternal => 'Liens fréquents vers des sites externes';

  @override
  String get v3rSigAutomated =>
      'Se présente comme un humain, mais semble publier automatiquement';

  @override
  String get v3rProfileMisinfoError =>
      'Un profil ne peut pas être signalé pour désinformation suspectée. Signalez une publication ou une réponse précise, ou choisissez un autre motif. Vos informations sont toujours là.';

  @override
  String get v3rSuccessTimeline =>
      'Les signalements sont généralement examinés dans un délai d’une semaine.';
}
