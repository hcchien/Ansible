// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class AppLocalizationsEs extends AppLocalizations {
  AppLocalizationsEs([String locale = 'es']) : super(locale);

  @override
  String get appTitle => 'Elix';

  @override
  String get settingsTitle => 'AJUSTES';

  @override
  String get done => 'Listo';

  @override
  String get localIdentity => 'Identidad local';

  @override
  String get localDid => 'DID local';

  @override
  String get edit => 'Editar';

  @override
  String get identityAndDevice => 'Identidad y dispositivo';

  @override
  String get wallet => 'Cartera';

  @override
  String get walletSubtitleEmpty => 'Sin credenciales';

  @override
  String walletSubtitleCount(int count) {
    return '$count credenciales';
  }

  @override
  String get empty => 'Vacío';

  @override
  String get sync => 'Sincronizar';

  @override
  String get syncSubtitle => 'Ajustes de Elix Relay';

  @override
  String get configured => 'Ajustes';

  @override
  String get accessAudit => 'Acceso y auditoría';

  @override
  String get accessAuditSubtitle => 'Quién puede ver cada identidad';

  @override
  String get noSuspiciousAccess => '0 accesos sospechosos';

  @override
  String get language => 'Idioma';

  @override
  String get languageSubtitle => 'Elige el idioma de la interfaz';

  @override
  String get systemDefault => 'Idioma del sistema';

  @override
  String get daily => 'Diario';

  @override
  String get inbox => 'Bandeja de entrada';

  @override
  String get inboxSubtitle => 'Respuestas, nuevos miembros y sincronización';

  @override
  String get notifications => 'Notificaciones';

  @override
  String get notificationsSubtitle => 'Elige qué puede interrumpirte';

  @override
  String get light => 'Luz';

  @override
  String get readingPreferences => 'Preferencias de lectura';

  @override
  String get readingPreferencesSubtitle =>
      'Tamaño de texto, interlineado y tema';

  @override
  String get defaultValue => 'Predeterminado';

  @override
  String get boundaries => 'Límites';

  @override
  String get lock => 'Cerrar';

  @override
  String get lockSubtitle => 'Convierte la aplicación en una portada en blanco';

  @override
  String get off => 'Apagado';

  @override
  String get backupRestore => 'Copia de seguridad y restauración';

  @override
  String get backupRestoreSubtitle =>
      'Frase de acceso y migración a un dispositivo nuevo';

  @override
  String get notSet => 'Sin configurar';

  @override
  String get blockedList => 'Lista de bloqueados';

  @override
  String get blockedListSubtitle => 'No pueden verse mutuamente';

  @override
  String get about => 'Acerca de Elix';

  @override
  String get aboutSubtitle => 'Una señal a través de la distancia interestelar';

  @override
  String get manual => 'Manual';

  @override
  String get signOutDevice => 'Cerrar sesión en este dispositivo';

  @override
  String get signOutSubtitle =>
      'Conservar datos; se requerirá passkey la próxima vez';

  @override
  String get languagePickerTitle => 'Idioma';

  @override
  String get languageSystemDescription => 'Usar el idioma de este dispositivo';

  @override
  String get feedAll => 'Alimentar';

  @override
  String get feedFollowing => 'Siguiente';

  @override
  String get feedBoards => 'tableros';

  @override
  String get searchBack => '← Prado';

  @override
  String get clear => 'Claro';

  @override
  String get searchHint => 'Buscar murmullos, notas, discusiones.';

  @override
  String get searchScopeAll => 'Todo';

  @override
  String get searchScopeMy => 'Mi';

  @override
  String get searchScopeCircle => 'Círculo';

  @override
  String get searchScopePublic => 'Público';

  @override
  String searchResultCount(int count) {
    return 'Se encontraron menciones de $count';
  }

  @override
  String get searchSortRelevant => '↓ Relevante';

  @override
  String notesSectionCount(int count) {
    return 'Notas · $count';
  }

  @override
  String murmursSectionCount(int count) {
    return 'Soplos · $count';
  }

  @override
  String threadsSectionCount(int count) {
    return 'Temas · $count';
  }

  @override
  String get noNotesYet => 'Aún no hay notas';

  @override
  String get noMatchingNotes => 'No hay notas coincidentes';

  @override
  String get noMurmursYet => 'Aún no hay murmullos';

  @override
  String get noMatchingMurmurs => 'No hay murmullos coincidentes';

  @override
  String get noThreadsYet => 'Aún no hay hilos';

  @override
  String get noMatchingThreads => 'No hay hilos coincidentes';

  @override
  String get murmurTitle => 'MURMULLO';

  @override
  String get local => 'Local';

  @override
  String get send => 'Enviar';

  @override
  String get murmurPrompt => '¿Qué cosa a medio formar?\nestá en tu mente?';

  @override
  String get murmurPrivateHint =>
      'Aquí cabe una frase, un instinto, una cuestión no resuelta. Nadie más lo verá.';

  @override
  String get murmurSyncHint =>
      'Aquí cabe una frase, un instinto, una cuestión no resuelta. Este estará marcado como sincronizable.';

  @override
  String get murmurInputHint => 'En lo que he estado pensando últimamente es';

  @override
  String get murmurPrivateVisibilityHint => 'solo para mi';

  @override
  String get murmurUnlistedVisibilityHint => 'Sincronizable pero no listado';

  @override
  String get murmurPublicVisibilityHint => 'Publicar públicamente';

  @override
  String get looseMurmurs => 'Perder';

  @override
  String get looseMurmursEmpty =>
      'Los murmullos enviados se quedan aquí primero.';

  @override
  String get sent => 'Enviado';

  @override
  String get deletedMurmur => 'Murmullo eliminado';

  @override
  String get unused => 'No usado';

  @override
  String referenceCount(int count) {
    return 'Referencias de $count';
  }

  @override
  String get search => 'Buscar';

  @override
  String get settingsNav => 'Ajustes';

  @override
  String get publicIdentity => 'Identidad pública';

  @override
  String get murmurTab => 'Murmullo';

  @override
  String get notesTab => 'Notas';

  @override
  String get discussionsTab => 'tableros';

  @override
  String get discussionsTabCompact => 'tableros';

  @override
  String get networkOnline => 'En línea';

  @override
  String get networkOffline => 'Sin conexión';

  @override
  String get networkChecking => 'Comprobando';

  @override
  String get workingNotes => 'Notas de trabajo';

  @override
  String get newest => 'El más nuevo';

  @override
  String get oldest => 'más antiguo';

  @override
  String get newNote => 'Nueva nota';

  @override
  String get drawInAction => '↗ Dibujar';

  @override
  String get noLooseMurmursYet => 'Aún no hay murmullos sueltos.';

  @override
  String get lineage => 'Linaje';

  @override
  String get noteCreated => 'Nota creada';

  @override
  String get cancel => 'Cancelar';

  @override
  String get draftLocal => 'El borrador se queda local';

  @override
  String get editing => 'Edición';

  @override
  String get noteTitleHint => 'Título de la nota';

  @override
  String get noteTitleRequired => 'Introduce un título';

  @override
  String get noteBodyHint =>
      'Sigue escribiendo o arrastra un murmullo desde abajo...';

  @override
  String get noteBodyRequired => 'Introducir el cuerpo de la nota';

  @override
  String get noteSubjectLabel => 'esta nota';

  @override
  String get drawIn => 'Atraer';

  @override
  String get noMurmursToDraw => 'Aún no hay murmullos que atraer.';

  @override
  String get noNotesDescription =>
      'Los murmullos se mantienen sueltos primero a nivel local; cuando empiecen a conectarse, dales forma de nota.';

  @override
  String get noteUpdated => 'Nota actualizada';

  @override
  String get visibilityUpdated => 'Visibilidad actualizada';

  @override
  String get lineageDescription =>
      'Las notas formadas a partir de murmullos mantienen aquí su linaje original.';

  @override
  String get notePrivateSummary => 'Nadie más puede ver esto todavía.';

  @override
  String get noteNostrSummary =>
      'La editorial envía esto a los retransmisores de Nostr.';

  @override
  String get noteActivityPubSummary =>
      'La publicación envía esto al relé ActivityPub';

  @override
  String get noteBothSummary =>
      'La publicación envía esto a los retransmisiones de Nostr y a la retransmisión de ActivityPub.';

  @override
  String get noteLocalPublicSummary => 'Estado público, pero aún no enviado.';

  @override
  String get createDiscussion => 'Crear discusión';

  @override
  String get chooseHostedBoard => 'Elige tablero';

  @override
  String get hostedBoardMissing =>
      'Únase o cree un tablero de Elix Relay primero';

  @override
  String get hostedBoardRequired => 'Elige una tabla';

  @override
  String get titleLabel => 'Título';

  @override
  String get discussionTitleHint => 'Ingrese el título de la discusión';

  @override
  String get titleRequired => 'Se requiere título';

  @override
  String get contentLabel => 'Contenido';

  @override
  String get discussionContentHint => 'Ingrese el contenido de la discusión';

  @override
  String get contentRequired => 'Se requiere contenido';

  @override
  String get create => 'Crear';

  @override
  String get uncategorized => 'Sin categoría';

  @override
  String get addForumHostFirst =>
      'Primero agregue un Elix Relay en la configuración de sincronización. Los foros de discusión son creados por Elix Relays.';

  @override
  String syncedPublicCount(int count) {
    return 'Elementos públicos $count sincronizados';
  }

  @override
  String get publicQueuedRelayFailed =>
      'El contenido público estaba en cola, pero la publicación de retransmisión falló';

  @override
  String get noWritableNostrRelay =>
      'No se ha configurado ningún relé Nostr grabable';

  @override
  String syncFailedMessage(String error) {
    return 'Error de sincronización: $error';
  }

  @override
  String get justNow => 'Ahora mismo';

  @override
  String minutesAgo(int count) {
    return 'Hace $count min';
  }

  @override
  String hoursAgo(int count) {
    return 'Hace $count h';
  }

  @override
  String daysAgo(int count) {
    return 'Hace $count d';
  }

  @override
  String get circleSection => 'Círculo';

  @override
  String get allActivity => 'Toda la actividad';

  @override
  String boardCount(int count) {
    return 'Tableros $count';
  }

  @override
  String get manageSubscriptions => 'Administrar suscripciones';

  @override
  String get newPost => 'Nueva publicación';

  @override
  String get addBoardTooltip => 'Agregar tablero';

  @override
  String get newDiscussion => 'Nuevo hilo del tablero';

  @override
  String get createNewDiscussion => 'Crear hilo de tablero';

  @override
  String get boardsShort => 'tableros';

  @override
  String get manageBoardsShort => 'Administrar tableros';

  @override
  String get aiAssistant => 'Asistente de IA';

  @override
  String get aiSummary => 'Resumen de IA';

  @override
  String get noPostsYet => 'Aún no hay publicaciones en el feed';

  @override
  String get subscribe => 'Suscribir';

  @override
  String get discussionAreaTitle => 'Alimentar';

  @override
  String get feedSocialIdentitySubtitle =>
      'Las notas y los murmullos son publicaciones personales. Las personas que te siguen los ven en su feed; Los foros agregan discusiones compartidas.';

  @override
  String get publicOpen => 'Personas + Tableros';

  @override
  String get noContentYet => '(Aún no hay contenido)';

  @override
  String commentsCount(int count) {
    return 'Comentarios de $count';
  }

  @override
  String get manageBoards => 'Administrar tableros';

  @override
  String get noBoardsYet => 'Aún no hay tableros';

  @override
  String get deleteBoard => 'Eliminar tablero';

  @override
  String deleteBoardConfirm(String title) {
    return '¿Eliminar \"$title\"? Esto no se puede deshacer.';
  }

  @override
  String get delete => 'Borrar';

  @override
  String get close => 'Cerca';

  @override
  String get addBoard => 'Agregar tablero';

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
  String get v3rEntryPost => 'Denunciar esta publicación';

  @override
  String get v3rEntryReply => 'Denunciar esta respuesta';

  @override
  String get v3rEntryAccount => 'Denunciar esta cuenta';

  @override
  String get v3rEntryBlock => 'Bloquear y denunciar usuario';

  @override
  String get v3rEntryBlockHint =>
      'Oculta a este usuario solo en tu dispositivo';

  @override
  String get v3rLogin =>
      'Inicia sesión para denunciar. No se requiere verificación adicional.';

  @override
  String get v3rPickerPrompt => 'Elige un motivo para la denuncia';

  @override
  String get v3rGroupInfo => 'Credibilidad de la información y las cuentas';

  @override
  String get v3rGroupAccount => 'Cuenta';

  @override
  String get v3rGroupBehavior => 'Comportamiento y normas de la comunidad';

  @override
  String get v3rGroupOther => 'Otras situaciones';

  @override
  String get v3rCatMisinfo => 'Posible información falsa';

  @override
  String get v3rCatMisinfoDesc =>
      'Información inexacta, engañosa o sin contexto importante';

  @override
  String get v3rCatAi => 'Posible cuenta automatizada o de IA';

  @override
  String get v3rCatAiDesc => 'Denunciar al autor de este contenido';

  @override
  String get v3rCatHarassment => 'Acoso o agresión';

  @override
  String get v3rCatImpersonation => 'Suplantación de identidad';

  @override
  String get v3rCatSpam => 'Correo basura';

  @override
  String get v3rCatIllegal => 'Contenido ilegal';

  @override
  String get v3rCatOfftopic => 'Fuera de tema';

  @override
  String get v3rCatOther => 'Otro';

  @override
  String get v3rProfileMisinfoHint =>
      'Para denunciar información falsa, denuncia una publicación o respuesta específica.';

  @override
  String get v3rMisinfoOpinion =>
      'No es necesario denunciar una simple diferencia de opinión.';

  @override
  String get v3rNote => 'Breve explicación (opcional)';

  @override
  String get v3rMisinfoNotePlaceholder => '¿Qué parte cuestionas?';

  @override
  String get v3rNoteError =>
      'La explicación puede tener hasta 300 caracteres. Acorta el texto para enviar la denuncia.';

  @override
  String get v3rOtherNote => 'Explicación (obligatoria)';

  @override
  String get v3rOtherError => 'Añade una explicación si eliges Otro.';

  @override
  String get v3rPrivacyInput =>
      'No incluyas documentos de identidad, contraseñas ni otros datos personales.';

  @override
  String v3rAiTarget(String name) {
    return 'Denunciando esta cuenta: $name';
  }

  @override
  String get v3rAiFromPost => 'Desde esta publicación';

  @override
  String get v3rAiFromReply => 'Desde esta respuesta';

  @override
  String get v3rAiHint =>
      'No necesitas aportar pruebas. Usar IA como ayuda para escribir no constituye por sí solo una infracción.';

  @override
  String get v3rAiSwitch =>
      '¿Se hace pasar por una persona concreta? Elige suplantación de identidad';

  @override
  String get v3rReviewerPlatform => 'los administradores de la plataforma Elix';

  @override
  String get v3rReviewerBoard => 'los moderadores de este foro';

  @override
  String get v3rBeforePrivate => 'Visible solo para los revisores';

  @override
  String v3rBeforeManual(String reviewer) {
    return 'Revisión por $reviewer';
  }

  @override
  String get v3rBeforeNoaction => 'Sin eliminación ni sanción automáticas';

  @override
  String get v3rBeforePlatform =>
      'Los administradores de la plataforma Elix revisarán tu denuncia manualmente. Denunciar no eliminará contenido ni sancionará a nadie automáticamente.';

  @override
  String get v3rBeforeBoard =>
      'Los moderadores de este foro revisarán tu denuncia manualmente. Denunciar no eliminará contenido ni sancionará a nadie automáticamente.';

  @override
  String get v3rSubmit => 'Enviar denuncia';

  @override
  String get v3rSubmitBlock => 'Bloquear y enviar denuncia';

  @override
  String get v3rSending => 'Enviando…';

  @override
  String get v3rBack => 'Atrás';

  @override
  String get v3rCancel => 'Cancelar';

  @override
  String get v3rClose => 'Cerrar';

  @override
  String get v3rDone => 'Listo';

  @override
  String get v3rSuccessTitle => 'Denuncia recibida';

  @override
  String get v3rSuccessPlatform =>
      'Denunciar no eliminará contenido ni sancionará a nadie automáticamente. Los administradores de la plataforma Elix revisarán tu denuncia manualmente.';

  @override
  String get v3rSuccessBoard =>
      'Denunciar no eliminará contenido ni sancionará a nadie automáticamente. Los moderadores de este foro revisarán tu denuncia manualmente.';

  @override
  String get v3rSuccessAnonymous =>
      'El usuario denunciado no sabrá quién lo denunció.';

  @override
  String get v3rSuccessRecorded =>
      'Los revisores pueden ver tu cuenta y la usan solo para gestionar la denuncia.';

  @override
  String get v3rSuccessPublic =>
      'Esta denuncia no se mostrará al usuario denunciado ni a otros usuarios.';

  @override
  String get v3rSuccessFeedback =>
      'Para proteger la privacidad de todos, no compartimos el resultado de denuncias individuales. Gracias por ayudar a cuidar la comunidad.';

  @override
  String v3rSuccessId(String id) {
    return 'Denuncia n.º $id';
  }

  @override
  String get v3rBlockDone =>
      'Bloqueado: el contenido de este usuario no aparecerá en este dispositivo.';

  @override
  String get v3rDuplicateTitle => 'Ya has denunciado esto';

  @override
  String v3rDuplicatePlatform(String category) {
    return 'Ya has denunciado esto como «$category». Los administradores de la plataforma Elix han recibido esta denuncia. No se enviará de nuevo.';
  }

  @override
  String v3rDuplicateBoard(String category) {
    return 'Ya has denunciado esto como «$category». Los moderadores de este foro han recibido esta denuncia. No se enviará de nuevo.';
  }

  @override
  String get v3rDuplicateExtra =>
      'Los datos adicionales que introdujiste esta vez no se enviaron.';

  @override
  String get v3rDuplicateOther => 'Elegir otro motivo';

  @override
  String get v3rErrorUnknown =>
      'No pudimos confirmar si se envió tu denuncia. Tus datos siguen aquí.';

  @override
  String get v3rErrorSave =>
      'No se pudo enviar ni guardar tu denuncia para enviarla más tarde. Tus datos siguen en esta pantalla.';

  @override
  String get v3rRetry => 'Reintentar';

  @override
  String get v3rPendingTitle => 'Aún no entregada';

  @override
  String get v3rPendingBody =>
      'Guardada para enviarla más tarde; lo volveremos a intentar cuando estés en línea. Los revisores no pueden ver esta denuncia hasta que se entregue.';

  @override
  String get v3rPendingView => 'Ver denuncias pendientes';

  @override
  String get v3rPendingCancel => 'Cancelar denuncia pendiente';

  @override
  String get v3rPendingFailed => 'No se pudo enviar';

  @override
  String get v3rErrorAuth =>
      'Tu sesión ha caducado. Vuelve a iniciar sesión para enviarla.';

  @override
  String get v3rErrorGone =>
      'Este contenido no está disponible actualmente y no se puede denunciar.';

  @override
  String get v3rErrorCategory =>
      'Este motivo de denuncia no está disponible para este elemento. Elige otro motivo o inténtalo de nuevo más tarde. Tus datos siguen aquí.';

  @override
  String get v3rErrorNoaccount =>
      'Esta cuenta no se puede denunciar en este momento.';

  @override
  String v3rLimitBody(int minutes) {
    return 'Para evitar denuncias masivas o abusivas, existe un límite de denuncias que puedes enviar en poco tiempo. Inténtalo de nuevo en $minutes min. Tus datos siguen aquí.';
  }

  @override
  String get v3rLimitBodyUnknown =>
      'Para evitar denuncias masivas o abusivas, existe un límite de denuncias que puedes enviar en poco tiempo. Inténtalo de nuevo más tarde. Tus datos siguen aquí.';

  @override
  String get v3rSupport => 'Contactar con soporte';

  @override
  String get v3rDiscardTitle => '¿Descartar esta denuncia?';

  @override
  String get v3rDiscardKeep => 'Seguir editando';

  @override
  String get v3rDiscardConfirm => 'Descartar';

  @override
  String get v3rModerationUnknown => 'Otro motivo';

  @override
  String get v3rMenu => 'Acciones de seguridad del contenido';

  @override
  String get v3rMember => 'Miembro de Elix';

  @override
  String get v3rAnonymous => 'Anónimo';

  @override
  String get v3rProfile => 'Perfil';

  @override
  String get v3rPost => 'Publicación';

  @override
  String get v3rReply => 'Respuesta';

  @override
  String get v3rAiProfile =>
      'Posible cuenta automatizada o uso no declarado de IA';

  @override
  String get v3rConflict =>
      'Ya hay otra denuncia pendiente para este elemento. Tus datos actuales siguen aquí, pero no se han guardado. Consulta la denuncia pendiente para reintentarla o cancelarla.';

  @override
  String get v3rAccountChanged =>
      'Tu cuenta ha cambiado. Cierra este panel y vuelve a empezar.';

  @override
  String get v3rQueuedSaved =>
      'Tus datos están guardados en tu cola privada de denuncias en este dispositivo.';

  @override
  String get v3rEdit => 'Cancelar y editar';

  @override
  String get v3rCancelFailed =>
      'No se pudo cancelar la denuncia pendiente. Tus datos siguen aquí.';

  @override
  String get v3rRejected =>
      'El servidor no aceptó los datos de esta denuncia. Revísalos e inténtalo de nuevo.';

  @override
  String v3rMismatch(String category) {
    return 'Ya existe una denuncia para este elemento con otro motivo: $category. Esta denuncia no se añadió.';
  }

  @override
  String get v3rInvalid =>
      'Comprueba el motivo seleccionado y la longitud de tu explicación.';

  @override
  String get v3rDeleteConfirm => '¿Eliminar esta denuncia pendiente?';

  @override
  String get v3rOffline =>
      'Tu cuenta, la referencia al contenido, el motivo y tu explicación se enviarán de forma privada para su revisión.';

  @override
  String get v3rMisinfoQuestion =>
      '¿Qué parece estar mal? (Opcional, selección múltiple)';

  @override
  String get v3rAiQuestion => '¿Qué has notado? (Opcional, selección múltiple)';

  @override
  String get v3rMisinfoUrl => 'Enlace a la fuente (opcional)';

  @override
  String get v3rMisinfoUrlError =>
      'Introduce un enlace válido que empiece por http:// o https://, o borra este campo.';

  @override
  String get v3rCombinedError =>
      'Tus selecciones, el enlace a la fuente y la explicación pueden tener hasta 2000 caracteres en total. Acórtalos para enviar la denuncia. Lo que introdujiste sigue aquí.';

  @override
  String get v3rSigInaccurate => 'No coincide con los hechos';

  @override
  String get v3rSigOutdated => 'Información desactualizada';

  @override
  String get v3rSigMisleading => 'Fuera de contexto o engañoso';

  @override
  String get v3rSigUnsourced => 'Faltan fuentes que lo respalden';

  @override
  String get v3rSigHighFrequency => 'Muchas publicaciones en poco tiempo';

  @override
  String get v3rSigRepeated => 'Contenido repetido';

  @override
  String get v3rSigIrrelevant => 'Respuestas irrelevantes';

  @override
  String get v3rSigSimilar => 'Contenido similar en varias cuentas';

  @override
  String get v3rSigExternal => 'Enlaces frecuentes a sitios externos';

  @override
  String get v3rSigAutomated =>
      'Dice ser una persona, pero parece publicar automáticamente';

  @override
  String get v3rProfileMisinfoError =>
      'Los perfiles no se pueden denunciar como posible información falsa. Denuncia una publicación o respuesta específica, o elige otro motivo. Tus datos siguen aquí.';

  @override
  String get v3rSuccessTimeline =>
      'Las denuncias suelen revisarse en el plazo de una semana.';
}
