import { PAGE_IDS } from './state_model.mjs';
import {
  describeError,
  formatExpiry,
  formatScope,
  moderationActionLabel,
  reasonCodeLabel,
  shortIdentity,
  targetKindLabel,
  trustTierLabel,
} from './forum_ui_text.mjs';
import { escapeHtml } from './forum_shell_renderer.mjs';
import { icon, sealIcon } from './icons.mjs';
import {
  REPORT_REASON_CODES,
  actionsForTargetKind,
} from './moderation_model.mjs';
import { renderQrCodeSvg } from './qr_code.mjs';
import {
  LOCALE_NATIVE_NAMES,
  SUPPORTED_LOCALES,
  getCurrentLocale,
  t,
} from './web_i18n.mjs';
import { TRUST_TIERS, meetsMinPostTier } from './web_session_client.mjs';
import { renderElixFaq } from './faq_page.mjs';

export function renderPageBody(viewModel, uiState = {}) {
  const pageId = viewModel?.page?.id ?? viewModel?.route?.pageId;
  let bodyHtml;

  switch (pageId) {
    case PAGE_IDS.home:
      bodyHtml = renderHome(viewModel, uiState);
      break;
    case PAGE_IDS.discover:
      bodyHtml = renderDiscovery(viewModel);
      break;
    case PAGE_IDS.boards:
      bodyHtml = renderBoards(viewModel);
      break;
    case PAGE_IDS.board:
      bodyHtml = renderBoard(viewModel, uiState);
      break;
    case PAGE_IDS.thread:
      bodyHtml = renderThreadDetail(viewModel, uiState);
      break;
    case PAGE_IDS.deliberation:
      bodyHtml = renderDeliberationDetail(viewModel, uiState);
      break;
    case PAGE_IDS.content:
      bodyHtml = renderStandaloneContent(viewModel);
      break;
    case PAGE_IDS.profile:
      bodyHtml = renderProfile(viewModel);
      break;
    case PAGE_IDS.login:
      bodyHtml = renderLogin(viewModel, uiState.login ?? {});
      break;
    case PAGE_IDS.sessions:
      bodyHtml = renderSessions(viewModel, uiState);
      break;
    case PAGE_IDS.notifications:
      bodyHtml = renderNotifications(viewModel);
      break;
    case PAGE_IDS.moderation:
      bodyHtml = renderModeration(viewModel, uiState);
      break;
    case PAGE_IDS.faq:
      bodyHtml = renderElixFaq();
      break;
    default:
      bodyHtml = renderNotFound(viewModel);
  }

  return `${renderThreadDraftForm(uiState.threadDraft)}${bodyHtml}`;
}

function renderProfile(viewModel) {
  const profile = viewModel.profile ?? {};
  const did = String(profile.did ?? viewModel.route?.params?.did ?? '').trim();
  const handle = String(profile.handle ?? '').trim().replace(/^@/, '');
  const displayName = String(profile.displayName ?? '').trim() || handle || shortIdentity(did);
  const bio = String(profile.bio ?? '').trim();
  const posts = viewModel.profilePosts ?? [];
  const initial = threadInitial(displayName, did);
  const tier = profile.reputationTier ?? 'basic';
  const credentials = Array.isArray(profile.publicCredentials) ? profile.publicCredentials : [];
  const privacyCopy = profile.missing
    ? t('profile.missingPrivacyBody')
    : t('profile.privacyBody');

  return `
    <section class="cols profile-layout" aria-labelledby="profile-title">
      ${renderLeftRail(viewModel, 'you')}
      <section class="feed profile-feed" aria-labelledby="profile-title">
        <header class="public-profile-head">
          <span class="public-profile-avatar" aria-hidden="true">${escapeHtml(initial)}</span>
          <div class="public-profile-copy">
            <p class="section-label">${escapeHtml(t('profile.publicLabel'))}</p>
            <h1 id="profile-title">${escapeHtml(displayName)}</h1>
            ${handle ? `<p class="public-profile-handle">@${escapeHtml(handle)}</p>` : ''}
            <p class="public-profile-did" title="${escapeAttribute(did)}">${escapeHtml(shortIdentity(did))}</p>
            ${bio ? `<p class="public-profile-bio">${escapeHtml(bio)}</p>` : ''}
            <div class="public-profile-badges">
              ${profile.missing ? '' : `<span class="profile-badge">${icon('eye', 14)}${escapeHtml(t('profile.publicLabel'))}</span>`}
              <span class="profile-badge is-trust">${sealIcon(14)}${escapeHtml(trustTierLabel(tier))}</span>
              ${credentials.map(renderPublicCredentialBadge).join('')}
            </div>
          </div>
        </header>
        ${profile.missing ? `<p class="profile-not-published">${escapeHtml(t('profile.notPublished'))}</p>` : ''}
        <div class="profile-posts-head">
          <h2>${escapeHtml(t('profile.publicPosts'))}</h2>
          <span class="label-mono">${escapeHtml(String(posts.length))}</span>
        </div>
        <div class="profile-post-list">
          ${viewModel.profilePostsUnavailable
            ? `<p class="empty-state">${escapeHtml(t('profile.postsUnavailable'))}</p>`
            : posts.length
              ? posts.map(renderProfilePost).join('')
              : `<p class="empty-state">${escapeHtml(t('profile.noPosts'))}</p>`}
        </div>
      </section>
      <aside class="side profile-context">
        <section class="card">
          <h5>${escapeHtml(t('profile.privacyTitle'))}</h5>
          <p>${escapeHtml(privacyCopy)}</p>
        </section>
        <section class="card profile-trust-card">
          <h5>${escapeHtml(t('profile.trustTitle'))}</h5>
          <span class="profile-trust-line">${sealIcon(16)}${escapeHtml(trustTierLabel(tier))}</span>
        </section>
        ${credentials.length ? `
          <section class="card profile-credential-card">
            <h5>${escapeHtml(t('profile.credentialsTitle'))}</h5>
            <div class="profile-credential-list">
              ${credentials.map((credential) => `
                <div>
                  <strong>${escapeHtml(publicCredentialLabel(credential))}</strong>
                  <span>${escapeHtml(credential.issuerDid)}</span>
                </div>
              `).join('')}
            </div>
          </section>
        ` : ''}
      </aside>
    </section>
  `;
}

function renderPublicCredentialBadge(credential) {
  return `<span class="profile-badge is-credential">${sealIcon(14)}${escapeHtml(publicCredentialLabel(credential))}</span>`;
}

function publicCredentialLabel(credential) {
  switch (credential?.badge) {
    case 'age_over_18': return t('profile.credential.age18');
    case 'nationality': return t('profile.credential.nationality', { value: credential.value });
    case 'taiwan_citizenship': return t('profile.credential.taiwanCitizen');
    case 'human_assurance': return trustTierLabel(credential.value);
    default: return credential?.credentialType ?? '';
  }
}

function renderProfilePost(post) {
  const typeLabel = post.type === 'note'
    ? t('common.note')
    : post.type === 'murmur'
      ? t('common.murmur')
      : t('profile.discussion');
  const href = post.type === 'discussion' && post.boardId && post.threadId
    ? `#/boards/${encodeURIComponent(post.boardId)}/threads/${encodeURIComponent(post.threadId)}`
    : ['murmur', 'note'].includes(post.type) && post.id ? `#/content/${encodeURIComponent(post.type)}/${encodeURIComponent(post.id)}` : null;
  const title = post.title ? `<h3>${escapeHtml(post.title)}</h3>` : '';
  const body = post.body ? `<p>${escapeHtml(post.body)}</p>` : '';
  const inner = `
    <span class="profile-post-source">${escapeHtml(typeLabel)}</span>
    ${post.createdAt ? renderThreadTime(post.createdAt, 'profile-post-time') : ''}
    ${title}${body}
  `;
  return href
    ? `<a class="profile-post-card" href="${escapeAttribute(href)}">${inner}<span class="profile-post-arrow" aria-hidden="true">→</span></a>`
    : `<article class="profile-post-card">${inner}</article>`;
}

function renderNotifications(viewModel) {
  const notifications = viewModel.notifications?.items ?? [];
  const hasUnread = notifications.some((notification) => !notification.isRead);
  return `
    <section class="cols" aria-labelledby="notifications-title">
      ${renderLeftRail(viewModel, 'notifications')}
      <section class="feed notifications-page" aria-labelledby="notifications-title">
        <div class="feed-head notifications-head">
          <div>
            <p class="section-label">${escapeHtml(t('notifications.kicker'))}</p>
            <h1 id="notifications-title">${escapeHtml(t('notifications.title'))}</h1>
            <p>${escapeHtml(t('notifications.localOnly'))}</p>
          </div>
          ${hasUnread ? `<button class="secondary-action" type="button" data-action="mark-all-notifications-read">${escapeHtml(t('notifications.markAllRead'))}</button>` : ''}
        </div>
        <section class="card notification-list">
          ${notifications.length === 0 ? `<p class="notification-empty">${escapeHtml(t('notifications.empty'))}</p>` : notifications.map(renderNotificationRow).join('')}
        </section>
      </section>
      ${renderRightRail(viewModel, viewModel.boards ?? [])}
    </section>
  `;
}

function renderNotificationRow(notification) {
  const actor =
    String(notification.actorDisplayName ?? '').trim() ||
    notification.actorHandle ||
    shortIdentity(notification.actorDid);
  const label = notification.type === 'mention'
    ? t('notifications.mention')
    : notification.type === 'reply_to_post'
      ? t('notifications.replyToPost')
      : t('notifications.replyToThread');
  const href = `#/boards/${encodeURIComponent(notification.boardId)}/threads/${encodeURIComponent(notification.threadId)}`;
  return `
    <a class="notification-row${notification.isRead ? '' : ' is-unread'}" href="${escapeAttribute(href)}" data-action="open-notification" data-notification-id="${escapeAttribute(notification.id)}">
      <span class="notification-avatar" aria-hidden="true">${escapeHtml((actor || 'E').charAt(0).toUpperCase())}</span>
      <span class="notification-copy"><strong>${escapeHtml(actor)}</strong><span>${escapeHtml(label)}</span></span>
      ${renderThreadTime(notification.createdAt, 'notification-time')}
      ${notification.isRead ? '' : '<span class="notification-unread-dot" aria-hidden="true"></span>'}
    </a>
  `;
}

function renderHome(viewModel, uiState = {}) {
  const boards = viewModel.boards ?? [];
  const preferences = normalizeUiPreferences(uiState.preferences);

  return `
    ${renderError(viewModel.error)}
    <section class="cols social-home mobile-focus-home" aria-labelledby="feed-title">
      ${renderLeftRail(viewModel, 'feed')}
      <section class="feed focus-feed" aria-labelledby="feed-title">
        <!-- The handoff's feed column carries no page heading — it opens
             straight into the composer and the stream. The heading stays for
             assistive tech, and the read-only state is already shown by the
             session pill in the header. -->
        <h1 id="feed-title" class="visually-hidden">${escapeHtml(t('home.publicScopeTitle'))}</h1>
        ${renderMobileFocusStage(viewModel, boards, preferences)}
      </section>
      ${renderRightRail(viewModel, boards)}
    </section>
  `;
}

function renderBoards(viewModel) {
  return `
    ${renderError(viewModel.error)}
    <section class="cols" aria-labelledby="boards-title">
      ${renderLeftRail(viewModel, 'boards')}
      <section class="feed boards-page" aria-labelledby="boards-title">
        <div class="feed-head">
          <div>
            <p class="section-label">${escapeHtml(t('boards.kicker'))}</p>
            <h1 id="boards-title">${escapeHtml(t('boards.title'))}</h1>
            <p>${escapeHtml(t('boards.subtitle'))}</p>
          </div>
          <a class="primary-action" href="#/">${escapeHtml(t('common.backToFeed'))}</a>
        </div>
        ${renderBoardDirectory(viewModel.boards ?? [], {
          title: t('boards.directoryTitle'),
          emptyText: t('boards.directoryEmpty'),
        })}
      </section>
      ${renderRightRail(viewModel, viewModel.boards ?? [])}
    </section>
  `;
}

function renderBoard(viewModel, uiState = {}) {
  const board = viewModel.board ?? {};
  if (board.missing) {
    return renderMissingBoard(viewModel, board);
  }

  const boardTitle = board.title || viewModel.page?.title || t('common.board');
  const threads = viewModel.threads ?? [];
  const deliberations = viewModel.deliberations ?? [];
  const gate = boardPostingGate(board, viewModel.session);
  const postAction = renderBoardPostAction(viewModel, gate);
  const threadContext = {
    session: viewModel.session,
    boardId: board.id ?? '',
    boardSlug: board.slug ?? board.id ?? '',
    boardTitle: board.title ?? board.slug ?? board.id ?? '',
    canReply: Boolean(viewModel.actions?.canReply),
  };

  return `
    ${renderNotice(uiState.notice)}
    ${renderError(viewModel.error)}
    <section class="cols" aria-labelledby="board-title">
      ${renderLeftRail(viewModel, 'boards')}
      <section class="feed board-detail" aria-labelledby="board-title">
        <section class="board-head" aria-labelledby="board-title">
          <div class="heading">
            <p class="section-label">${escapeHtml(t('board.kicker'))}</p>
            <h1 id="board-title">${escapeHtml(boardTitle)}${gate.gated ? ` ${renderGateBadge(gate)}` : ''}</h1>
            ${board.description ? `<p>${escapeHtml(board.description)}</p>` : ''}
            ${gate.gated ? `<p class="gate-requirement">${escapeHtml(gate.description)}</p>` : ''}
            <p>${escapeHtml(t('board.description'))}</p>
          </div>
          <div class="permission-state" aria-label="${escapeAttribute(t('common.permission'))}">
            <span class="lbl">${escapeHtml(t('common.permission'))}</span>
            <span class="val">${renderPermissionLabel(viewModel)}</span>
            <span class="lbl">${escapeHtml(t('common.trustTier'))}</span>
            <span class="val">${escapeHtml(trustTierLabel(viewModel.session?.trustTier ?? 'anonymous'))}</span>
          </div>
          ${postAction}
        </section>
        <section class="card deliberation-list${deliberations.length ? ' is-populated' : ''}" aria-labelledby="deliberation-list-title">
          <div class="head">
            <h3 id="deliberation-list-title">${escapeHtml(t('deliberation.boardTitle', { count: deliberations.length }))}</h3>
            ${viewModel.session?.authenticated && viewModel.actions?.canCreateThread && !gate.blocked
              ? `<button class="btn small" type="button" data-action="new-deliberation" data-board-id="${escapeAttribute(board.id ?? '')}">${escapeHtml(t('deliberation.new'))}</button>`
              : ''}
          </div>
          ${renderDeliberationList(deliberations, board)}
        </section>
        <section class="card thread-list" aria-labelledby="thread-list-title">
          <div class="head">
            <h3 id="thread-list-title">${escapeHtml(t('board.threadListTitle', { count: threads.length }))}</h3>
            <span class="label-mono">${escapeHtml(t('board.activity'))}</span>
          </div>
          ${renderThreadList(threads, threadContext)}
        </section>
        ${renderExternalSection(board, viewModel.externalContent)}
      </section>
      ${renderRightRail(viewModel, viewModel.boards ?? [])}
    </section>
  `;
}

function renderDeliberationList(deliberations, board) {
  if (!deliberations.length) {
    return `<p class="empty-state">${escapeHtml(t('deliberation.empty'))}</p>`;
  }
  return `<div class="deliberation-cards">${deliberations.map((item) => {
    const href = `#/boards/${encodeURIComponent(board.id ?? board.slug ?? '')}/deliberations/${encodeURIComponent(item.id)}`;
    return `<a class="thread-row deliberation-row" href="${escapeAttribute(href)}">
      <span class="thread-row-main">
        <strong>${escapeHtml(item.title ?? '')}</strong>
        <span>${escapeHtml(item.prompt ?? '')}</span>
      </span>
      <span class="thread-row-meta">${escapeHtml(t('deliberation.counts', {
        statements: item.statementCount ?? item.statement_count ?? 0,
        participants: item.participantCount ?? item.participant_count ?? 0,
      }))}</span>
    </a>`;
  }).join('')}</div>`;
}

function renderDeliberationDetail(viewModel, uiState = {}) {
  const board = viewModel.board ?? {};
  const deliberation = viewModel.deliberation;
  const boardId = board.id || viewModel.route?.params?.boardId || '';
  const boardHref = `#/boards/${encodeURIComponent(boardId)}`;
  if (!deliberation) {
    return `${renderError(viewModel.error)}<section class="cols"><section class="feed">
      <a class="back-link" href="${escapeAttribute(boardHref)}">${escapeHtml(t('common.backToBoard'))}</a>
      <section class="card"><h2>${escapeHtml(t('deliberation.notFound'))}</h2></section>
    </section></section>`;
  }

  const statements = deliberation.statements ?? [];
  const report = deliberation.report ?? {};
  const gate = boardPostingGate(board, viewModel.session);
  const canParticipate = Boolean(
    viewModel.session?.authenticated &&
    viewModel.session?.capabilities?.canPost &&
    !gate.blocked,
  );
  const responses = {
    ...(deliberation.viewerResponses ?? {}),
    ...(uiState.deliberationResponses ?? {}),
  };
  const answeredCount = statements.filter((statement) => responses[statement.id]?.stance).length;
  const activeStatement = statements.find((statement) => !responses[statement.id]?.stance) ?? statements[0] ?? null;
  const activeIndex = activeStatement ? statements.findIndex((statement) => statement.id === activeStatement.id) : -1;
  const disclosure = deliberation.exportMode === 'pseudonymous_matrix'
    ? t('deliberation.export.matrix')
    : deliberation.exportMode === 'no_external_analysis'
      ? t('deliberation.export.none')
      : t('deliberation.export.aggregates');

  return `
    ${renderNotice(uiState.notice)}
    ${renderError(viewModel.error)}
    <section class="cols deliberation-detail" aria-labelledby="deliberation-title">
      ${renderLeftRail(viewModel, 'boards')}
      <section class="feed opinion-map-feed">
        <a class="back-link" href="${escapeAttribute(boardHref)}">${escapeHtml(t('common.backToBoard'))}</a>
        <header class="board-head opinion-map-heading">
          <div class="heading">
            <p class="opinion-map-tag">${escapeHtml(t('deliberation.opinionMap'))}</p>
            <h1 id="deliberation-title">${escapeHtml(deliberation.title ?? '')}</h1>
            <p>${escapeHtml(deliberation.prompt ?? '')}</p>
            <p class="gate-requirement">${escapeHtml(disclosure)}</p>
          </div>
          ${canParticipate
            ? `<button class="btn" data-action="add-deliberation-statement" data-board-id="${escapeAttribute(boardId)}" data-deliberation-id="${escapeAttribute(deliberation.id)}">${escapeHtml(t('deliberation.addStatement'))}</button>`
            : viewModel.session?.authenticated
              ? `<div class="gate-blocked" role="note"><button class="btn" type="button" disabled>${escapeHtml(t('deliberation.addStatement'))}</button><p>${escapeHtml(gate.kind === 'credential'
                ? t('board.credentialBlockedMessage')
                : t('board.gateBlockedMessage', { tier: trustTierLabel(viewModel.session?.trustTier ?? TRUST_TIERS.anonymous) }))}</p></div>`
              : `<a class="btn" href="#/login">${escapeHtml(t('deliberation.signIn'))}</a>`}
        </header>
        <section class="opinion-voting-stage" aria-label="${escapeAttribute(t('deliberation.statements'))}">
          ${statements.length ? `<div class="opinion-progress" aria-label="${escapeAttribute(t('deliberation.progress', { answered: answeredCount, total: statements.length }))}">
            <span class="opinion-progress-bars">${statements.map((statement) => `<i class="${responses[statement.id]?.stance ? 'done' : ''}"></i>`).join('')}</span>
            <span>${escapeHtml(t('deliberation.progressCount', { answered: answeredCount, total: statements.length }))}</span>
          </div>` : ''}
          ${activeStatement ? renderOpinionStatement({
            statement: activeStatement,
            statementIndex: activeIndex,
            statementCount: statements.length,
            deliberation,
            selected: responses[activeStatement.id]?.stance,
            canParticipate,
            boardId,
          }) : `<p class="empty-state">${escapeHtml(t('deliberation.noStatements'))}</p>`}
          <p class="opinion-export-foot">${escapeHtml(disclosure)}</p>
          ${answeredCount ? `<details class="opinion-response-history">
            <summary>${escapeHtml(t('deliberation.reviewResponses', { count: answeredCount }))}</summary>
            <div>${statements.filter((statement) => responses[statement.id]?.stance).map((statement) => `<article>
              <span>${escapeHtml(statement.text ?? '')}</span>
              <strong>${escapeHtml(t(`deliberation.${responses[statement.id].stance}`))}</strong>
              ${canParticipate ? `<button
                type="button"
                class="btn small"
                data-action="withdraw-deliberation-vote"
                data-board-id="${escapeAttribute(boardId)}"
                data-deliberation-id="${escapeAttribute(deliberation.id)}"
                data-statement-id="${escapeAttribute(statement.id)}"
              >${escapeHtml(t('deliberation.withdraw'))}</button>` : ''}
            </article>`).join('')}</div>
          </details>` : ''}
        </section>
      </section>
      <aside class="side deliberation-results">
        <section class="card opinion-results-card">
          <p class="section-label">${escapeHtml(t('deliberation.resultsKicker', { count: report.statement_count ?? statements.length }))}</p>
          <h3>${escapeHtml(t('deliberation.results'))}</h3>
          <div class="opinion-result-stats">${escapeHtml(t('deliberation.participation', {
            participants: report.participant_count ?? 0,
            responses: report.response_count ?? 0,
          }))}</div>
          <div class="opinion-map-placeholder" role="note">
            <span aria-hidden="true">◌ ◉ ◌</span>
            <p>${escapeHtml(
            report.cluster_status === 'aggregate_only'
              ? t('deliberation.aggregateOnly')
              : t('deliberation.insufficientParticipants'),
            )}</p>
          </div>
          ${(report.consensus ?? []).length ? `<section class="opinion-consensus">
            <span>${escapeHtml(t('deliberation.consensusLabel'))}</span>
            <p>${escapeHtml(report.consensus[0]?.text ?? '')}</p>
          </section>` : ''}
          ${(report.disagreement ?? []).length ? `<section class="opinion-disagreement">
            <h4>${escapeHtml(t('deliberation.mostDivisive'))}</h4>
            ${(report.disagreement ?? []).slice(0, 3).map((item) => renderOpinionAggregate(item)).join('')}
          </section>` : ''}
          ${viewModel.session?.authenticated && deliberation.exportMode !== 'no_external_analysis'
            ? `<button class="btn small" data-action="export-deliberation" data-board-id="${escapeAttribute(boardId)}" data-deliberation-id="${escapeAttribute(deliberation.id)}">${escapeHtml(t('deliberation.exportAction'))}</button>`
            : ''}
        </section>
      </aside>
    </section>`;
}

function renderOpinionStatement({
  statement,
  statementIndex,
  statementCount,
  deliberation,
  selected,
  canParticipate,
  boardId,
}) {
  const orderedStances = ['disagree', 'pass', 'agree'];
  return `<div class="opinion-card-stack${statementCount > 1 ? ' has-more' : ''}">
    <article class="opinion-statement-card">
      <span class="opinion-card-context">${escapeHtml(deliberation.title ?? '')}</span>
      <p>${escapeHtml(statement.text ?? '')}</p>
      <small>${escapeHtml(t('deliberation.statementMeta', { index: statementIndex + 1 }))}</small>
    </article>
    ${canParticipate ? `<div class="opinion-vote-row" role="group" aria-label="${escapeAttribute(t('deliberation.respond'))}">
      ${orderedStances.map((stance) => `<button
        type="button"
        class="btn small${selected === stance ? ' is-selected' : ''} opinion-vote ${stance}"
        data-action="cast-deliberation-vote"
        data-board-id="${escapeAttribute(boardId)}"
        data-deliberation-id="${escapeAttribute(deliberation.id)}"
        data-statement-id="${escapeAttribute(statement.id)}"
        data-stance="${stance}"
      ><span aria-hidden="true">${stance === 'agree' ? '✓' : stance === 'disagree' ? '✕' : '▷'}</span>${escapeHtml(t(`deliberation.${stance}`))}</button>`).join('')}
    </div>` : ''}
    ${selected && canParticipate ? `<button
      type="button"
      class="btn small opinion-withdraw"
      data-action="withdraw-deliberation-vote"
      data-board-id="${escapeAttribute(boardId)}"
      data-deliberation-id="${escapeAttribute(deliberation.id)}"
      data-statement-id="${escapeAttribute(statement.id)}"
    >${escapeHtml(t('deliberation.withdraw'))}</button>` : ''}
  </div>`;
}

function renderOpinionAggregate(item = {}) {
  const agree = Number(item.agree ?? 0);
  const pass = Number(item.pass ?? 0);
  const disagree = Number(item.disagree ?? 0);
  const total = agree + pass + disagree;
  const agreePct = total ? Math.round((agree / total) * 100) : 0;
  const passPct = total ? Math.round((pass / total) * 100) : 0;
  const disagreePct = Math.max(0, 100 - agreePct - passPct);
  return `<article class="opinion-aggregate">
    <p>${escapeHtml(item.text ?? '')}</p>
    <span class="opinion-bars" aria-hidden="true"><i class="agree" style="width:${agreePct}%"></i><i class="pass" style="width:${passPct}%"></i><i class="disagree" style="width:${disagreePct}%"></i></span>
    <small><span>${agreePct}% ${escapeHtml(t('deliberation.agree'))}</span><span>${passPct}% ${escapeHtml(t('deliberation.pass'))}</span><span>${disagreePct}% ${escapeHtml(t('deliberation.disagree'))}</span></small>
  </article>`;
}

function renderThreadDetail(viewModel, uiState = {}) {
  const board = viewModel.board ?? {};
  if (board.missing) {
    return renderMissingBoard(viewModel, board);
  }

  const thread = viewModel.thread;
  const boardId = board.id || viewModel.route?.params?.boardId || '';
  const boardHref = `#/boards/${encodeURIComponent(boardId)}`;

  if (!thread) {
    return `
      ${renderError(viewModel.error)}
      <section class="cols" aria-labelledby="missing-thread-title">
        ${renderLeftRail(viewModel, 'boards')}
        <section class="feed thread-detail" aria-labelledby="missing-thread-title">
          <a class="back-link" href="${escapeAttribute(boardHref)}">${escapeHtml(t('common.backToBoard'))}</a>
          <section class="card not-found-page">
            <p class="section-label">${escapeHtml(t('notFound.kicker'))}</p>
            <h2 id="missing-thread-title">${escapeHtml(t('notFound.title'))}</h2>
            <p>${escapeHtml(t('notFound.body', { path: viewModel.route?.params?.threadId ?? '' }))}</p>
          </section>
        </section>
        ${renderRightRail(viewModel, viewModel.boards ?? [])}
      </section>
    `;
  }

  const title = thread.title || thread.subject || t('common.threadFallback');
  const locked = Boolean(thread.locked);
  const posts = thread.posts ?? [];
  const context = {
    session: viewModel.session,
    boardId: board.id ?? boardId,
    canReply: Boolean(viewModel.actions?.canReply),
    authenticated: Boolean(viewModel.session?.authenticated),
    thread,
    threadId: thread.id ?? '',
  };
  const replyCount = threadReplyCount(thread, posts);

  return `
    ${renderNotice(uiState.notice)}
    ${renderError(viewModel.error)}
    <section class="cols" aria-labelledby="thread-title">
      ${renderLeftRail(viewModel, 'boards')}
      <section class="feed thread-detail" aria-labelledby="thread-title">
        <a class="back-link" href="${escapeAttribute(boardHref)}">${escapeHtml(t('common.backToBoard'))}</a>
        <article class="thread-detail-shell">
          <header class="thread-hd">
            <p class="thread-crumb">${escapeHtml(t('thread.kicker'))}</p>
            <h1 id="thread-title">${escapeHtml(title)}${locked ? ` ${renderLockedBadge()}` : ''}</h1>
            <div class="thread-hd-meta">
              ${renderThreadIdentity(thread)}
              <span>${escapeHtml(t('board.replyCount', { count: replyCount }))}</span>
              ${renderThreadTime(thread.updatedAt ?? thread.createdAt)}
            </div>
            ${locked ? renderLockedBanner(thread.lockReasonCode) : ''}
          </header>
          <section class="thread-conversation" aria-labelledby="thread-replies-title">
            ${renderThreadOriginalPost(thread, context)}
            ${renderCommunityNotes(viewModel.communityNotes ?? [], context)}
            ${renderThreadReplyComposer({ locked, context, draft: uiState.replyDraft })}
            ${renderThreadReplies(posts, context)}
          </section>
        </article>
      </section>
      ${renderThreadContextRail(viewModel, board)}
    </section>
  `;
}

export function renderCommunityNotes(notes = [], context = {}) {
  if (!Array.isArray(notes) || notes.length === 0) return '';
  const helpfulCount = notes.filter((note) => note?.aggregate?.status === 'helpful').length;
  const summaryLabel = helpfulCount > 0
    ? `${helpfulCount} 則獲評有幫助`
    : `${notes.length} 則，可展開查看`;
  const cards = notes.map((note) => {
    const status = String(note?.aggregate?.status ?? 'needs_more_ratings');
    const statusLabel = {
      helpful: '社群評價為有幫助',
      not_helpful: '社群評價為沒有幫助',
      disputed: '評價有分歧',
      target_changed: '原內容已變更',
      removed_by_host: '已由此 Forum Host 隱藏',
      withdrawn: '作者已撤回',
      needs_more_ratings: '尚待更多評分',
    }[status] ?? '尚待更多評分';
    const sources = Array.isArray(note?.sources) ? note.sources : [];
    const sourceLinks = sources
      .filter((source) => safeHttpUrl(source?.url))
      .map((source) => `<a class="community-note-source" href="${escapeAttribute(source.url)}" target="_blank" rel="noopener noreferrer">${escapeHtml(source.title || source.url)}</a>`)
      .join('');
    const ratingCount = Number(note?.aggregate?.rating_count ?? 0);
    const scorer = note?.aggregate?.scorer_id
      ? `${note.aggregate.scorer_id} v${note.aggregate.scorer_version ?? 1}`
      : '';
    const topReasons = Array.isArray(note?.aggregate?.top_tags)
      ? note.aggregate.top_tags.map((entry) => entry?.tag).filter(Boolean).slice(0, 2).join(' · ')
      : '';
    const rateControl = context.authenticated && note?.author_did !== context.session?.subject
      ? '<span class="community-note-rate-handoff">請使用持有 DID 的 Elix app 簽署評分</span>'
      : '';
    return `<article class="community-note-card" data-note-status="${escapeAttribute(status)}">
      <header><strong>${escapeHtml(statusLabel)}</strong><span>${escapeHtml(String(ratingCount))} 次評分</span></header>
      <p>${escapeHtml(note?.body ?? '')}</p>
      <div class="community-note-sources">${sourceLinks}</div>
      <footer>${scorer || topReasons ? `<span>${escapeHtml([scorer, topReasons].filter(Boolean).join(' · '))}</span>` : ''}${rateControl}</footer>
    </article>`;
  }).join('');
  return `<details class="community-notes" aria-label="社群脈絡">
    <summary class="community-notes-summary"><span>社群脈絡 · Community Notes</span><small>${escapeHtml(summaryLabel)}</small></summary>
    <div class="community-notes-content">
      <div class="community-notes-heading"><p>由使用者簽署並附上來源；狀態是此 Forum Host 的聚合結果，不代表全域真相。</p></div>
      ${cards}
      <p class="community-note-privacy">簽章評分會私密送至此 Forum Host；公眾只會看到聚合數量、原因與狀態。</p>
    </div>
  </details>`;
}

function safeHttpUrl(value) {
  try {
    const parsed = new URL(String(value));
    return parsed.protocol === 'http:' || parsed.protocol === 'https:';
  } catch {
    return false;
  }
}

function threadAuthor(thread) {
  return thread?.authorDid || thread?.subjectDid || thread?.author || null;
}

function authorHandle(entity) {
  if (!entity || typeof entity !== 'object') return null;
  const handle = String(entity.authorHandle ?? entity.author_handle ?? entity.handle ?? '').trim();
  return handle || null;
}

function authorDisplayName(entity) {
  if (!entity || typeof entity !== 'object') return shortIdentity(threadAuthor(entity));
  const displayName = String(
    entity.authorDisplayName ?? entity.author_display_name ?? entity.displayName ?? entity.display_name ?? '',
  ).trim();
  const handle = authorHandle(entity);
  if (displayName && handle) return `${displayName} · @${handle.replace(/^@/, '')}`;
  if (displayName) return displayName;
  if (handle) return handle;
  return shortIdentity(threadAuthor(entity));
}

function threadReplyCount(thread, posts = []) {
  const rawCount = thread?.replyCount ?? thread?.replies;
  const count = Number(rawCount);
  return Number.isFinite(count) ? count : posts.length;
}

function threadTitle(thread) {
  return thread?.title || thread?.subject || t('common.threadFallback');
}

function threadBody(thread) {
  return thread?.body || thread?.content || thread?.text || threadTitle(thread);
}

function threadInitial(primary, fallback = 'T') {
  const value = String(primary || fallback || '').trim();
  return (value.charAt(0) || 'T').toUpperCase();
}

function renderPkPill(label = t('focus.passkeyCompact')) {
  return `<details class="trust-explanation"><summary class="pk-pill">${escapeHtml(label)}</summary><p>${escapeHtml(t('trust.signatureExplanation'))}</p></details>`;
}

function renderThreadIdentity(entity) {
  const author = threadAuthor(entity);
  const label = authorDisplayName(entity);
  const signed = Boolean(author);
  return `
    <span class="thread-identity">
      ${renderProfileAuthorLink({ author, label, className: 'did-handle' })}
      ${signed ? renderPkPill() : ''}
    </span>
  `;
}

function renderProfileAuthorLink({ author, label, className }) {
  const identity = String(author ?? '').trim();
  const title = identity && label !== shortIdentity(identity)
    ? ` title="${escapeAttribute(identity)}"`
    : '';
  if (!identity.startsWith('did:')) {
    return `<span class="${escapeAttribute(className)}"${title}>${escapeHtml(label)}</span>`;
  }
  return `<a class="${escapeAttribute(className)} profile-author-link" href="#/profiles/${encodeURIComponent(identity)}"${title}>${escapeHtml(label)}</a>`;
}

function renderThreadTime(value, className = 'thread-time') {
  const parsed = value ? new Date(value) : null;
  const pad = (number) => String(number).padStart(2, '0');
  const label = parsed && !Number.isNaN(parsed.getTime())
    ? `${parsed.getFullYear()}-${pad(parsed.getMonth() + 1)}-${pad(parsed.getDate())} ${pad(parsed.getHours())}:${pad(parsed.getMinutes())}`
    : t('common.recent');
  const datetime =
    parsed && !Number.isNaN(parsed.getTime()) ? ` datetime="${escapeAttribute(parsed.toISOString())}"` : '';

  return `<time class="${escapeAttribute(className)}"${datetime}>${escapeHtml(label)}</time>`;
}

function renderThreadOriginalPost(thread, context = {}) {
  const author = threadAuthor(thread);
  const authorLabel = authorDisplayName(thread);
  const signed = Boolean(author);
  const body = threadBody(thread);
  const threadId = context.threadId ?? thread?.id ?? '';
  const report = context.authenticated
    ? renderReportControl({
        targetKind: 'thread',
        targetRef: threadId,
        boardId: context.boardId ?? '',
      })
    : '';
  const ownerActions = renderOwnerActions(thread, 'thread', context, thread.title ?? '');

  return `
    <article class="thread-op">
      <div class="thread-post-lane">
        <div class="thread-op-avatar">${escapeHtml(threadInitial(threadTitle(thread), author))}</div>
        <span class="thread-line" aria-hidden="true"></span>
      </div>
      <div class="thread-post-content">
        <div class="thread-post-top">
          ${renderProfileAuthorLink({ author, label: authorLabel, className: 'thread-author' })}
          <span class="thread-source">${escapeHtml(t('thread.originalMarker'))}${signed ? ` · ${renderPkPill(t('thread.signedPk'))}` : ''}</span>
          ${renderThreadTime(thread.createdAt ?? thread.updatedAt, 'thread-post-time')}
          ${ownerActions}
        </div>
        <div class="thread-body-copy">${renderThreadParagraphs(body, { mentions: thread.mentions })}</div>
        ${renderPollDetail(thread.poll, { ...context, pollId: threadId })}
        ${renderReactions(thread, 'thread', context)}
        ${renderThreadActionRow({
          hideHearts: true,
          hearts: thread.likeCount ?? thread.likes ?? 0,
          comments: threadReplyCount(thread, thread.posts ?? []),
          reposts: thread.repostCount ?? 0,
          report,
        })}
      </div>
    </article>
  `;
}

function renderThreadParagraphs(value, { mentions = [] } = {}) {
  const text = String(value ?? '').trim();
  if (!text) return `<p>${escapeHtml(t('common.threadFallback'))}</p>`;

  return text
    .split(/\n{2,}/)
    .map((paragraph) => `<p>${renderMentionLinks(paragraph, mentions).replaceAll('\n', '<br>')}</p>`)
    .join('');
}

function renderMentionLinks(value, mentions) {
  const text = String(value ?? '');
  const references = (Array.isArray(mentions) ? mentions : [])
    .map((mention) => ({
      did: String(mention?.did ?? '').trim(),
      token: String(mention?.token ?? '').trim(),
    }))
    .filter((mention) => mention.did.startsWith('did:') && mention.token.startsWith('@'))
    .slice(0, 10)
    .sort((left, right) => right.token.length - left.token.length);
  if (!references.length) return escapeHtml(text);

  let cursor = 0;
  let html = '';
  while (cursor < text.length) {
    let next = null;
    for (const mention of references) {
      const escaped = mention.token.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
      const expression = new RegExp(
        `(^|\\s)(${escaped})(?=\\s|[.,!?，。！？、:;；：)]|$)`,
        'i',
      );
      const match = expression.exec(text.slice(cursor));
      if (!match) continue;
      const start = cursor + match.index + match[1].length;
      const candidate = { start, end: start + match[2].length, mention };
      if (!next || candidate.start < next.start) next = candidate;
    }
    if (!next) {
      html += escapeHtml(text.slice(cursor));
      break;
    }
    html += escapeHtml(text.slice(cursor, next.start));
    html += `<a class="mention-profile-link" href="#/profiles/${encodeURIComponent(next.mention.did)}">${escapeHtml(text.slice(next.start, next.end))}</a>`;
    cursor = next.end;
  }
  return html;
}

function renderThreadActionRow({ hideHearts = false, hearts = 0, comments = 0, reposts = 0, report = '' } = {}) {
  return `
    <div class="thread-action-row" aria-label="${escapeAttribute(t('thread.actionsAria'))}">
      ${hideHearts ? '' : renderThreadIconButton('heart', hearts)}
      ${renderThreadIconButton('comment', comments)}
      ${renderThreadIconButton('repost', reposts)}
      ${renderThreadIconButton('share', '')}
      ${report}
    </div>
  `;
}

function renderPollDetail(poll, { boardId = '', pollId = '', session = {} } = {}) {
  if (!poll?.options?.length) return '';
  const canVote = Boolean(session?.capabilities?.canPost);
  const totalVotes = poll.options.reduce((total, option) => total + (Number(option.votes) || 0), 0);
  const status = poll.closesAt ? `投票中 · ${formatExpiry(poll.closesAt)}` : '投票中';
  return `<section class="board-poll" aria-label="版內投票">
    <div class="board-poll-top"><span class="board-poll-live">● ${escapeHtml(status)}</span><span>${escapeHtml(`${totalVotes} 人投票`)}</span></div>
    <p class="board-poll-rule">限具本版發言資格的憑證持有人投票；每人一票。</p>
    <div class="board-poll-options">${poll.options.map((option) => {
      const votes = Number(option.votes) || 0;
      const percent = totalVotes ? Math.round((votes / totalVotes) * 100) : 0;
      return `<button class="board-poll-option" type="button" data-action="cast-poll-vote" data-board-id="${escapeAttribute(boardId)}" data-poll-id="${escapeAttribute(pollId)}" data-option-id="${escapeAttribute(option.id)}" ${canVote ? '' : 'disabled'}><span class="board-poll-fill" style="width:${percent}%" aria-hidden="true"></span><span class="board-poll-option-row"><span>${escapeHtml(option.label)}</span><strong>${percent}%</strong></span></button>`;
    }).join('')}</div>
    <p class="board-poll-vote-hint">${escapeHtml(canVote ? '選擇一個選項即可投票' : '需具本版發言資格才能投票')}</p>
  </section>`;
}

function renderThreadIconButton(kind, label) {
  const content = label === '' ? '' : `<span>${escapeHtml(label)}</span>`;
  return `<button class="thread-action" type="button" aria-label="${escapeAttribute(t(`thread.action.${kind}`))}">${renderThreadActionIcon(kind)}${content}</button>`;
}

function renderThreadReplyComposer({ locked, context = {}, draft = null } = {}) {
  const sessionIdentity = context.session?.subjectDid || context.session?.did || null;
  const canReply = Boolean(context.canReply) && !locked;
  const label = canReply ? t('common.reply') : locked ? t('moderation.lockedNoReply') : t('thread.loginToReply');
  const activeDraft = draft && draft.threadId === context.threadId ? draft : null;
  if (canReply && activeDraft) {
    const results = activeDraft.mentionResults ?? [];
    const picker = activeDraft.mentionPickerOpen ? `
      <section class="reply-mention-picker" aria-label="${escapeAttribute(t('thread.mentionTitle'))}">
        <label class="reply-mention-search">
          <span>${escapeHtml(t('thread.mentionTitle'))}</span>
          <input type="search" data-reply-mention-search value="${escapeAttribute(activeDraft.mentionQuery ?? '')}" placeholder="${escapeAttribute(t('thread.mentionSearch'))}" autocomplete="off" />
        </label>
        ${activeDraft.mentionLoading ? `<p class="reply-mention-status">${escapeHtml(t('thread.mentionLoading'))}</p>` : ''}
        ${activeDraft.mentionError ? `<p class="reply-mention-status is-error">${escapeHtml(t('thread.mentionUnavailable'))}</p>` : ''}
        <div class="reply-mention-results">${results.map(renderMentionActor).join('')}</div>
      </section>` : '';
    return `
      <form class="thread-reply-composer is-expanded" data-reply-form data-board-id="${escapeAttribute(context.boardId)}" data-thread-id="${escapeAttribute(context.threadId)}">
        <div class="thread-reply-avatar">${escapeHtml(threadInitial(shortIdentity(sessionIdentity), sessionIdentity))}</div>
        <div class="thread-reply-editor">
          <textarea class="thread-reply-textarea" data-reply-body maxlength="5000" placeholder="${escapeAttribute(t('thread.composerPlaceholder'))}">${escapeHtml(activeDraft.body ?? '')}</textarea>
          <div class="thread-reply-toolbar">
            <button class="reply-mention-toggle" type="button" data-action="toggle-reply-mention-picker">@ ${escapeHtml(t('thread.mentionAction'))}</button>
            <span>${escapeHtml(t('thread.mentionPrivacy'))}</span>
            <button class="secondary-action" type="button" data-action="cancel-reply-draft">${escapeHtml(t('common.cancel'))}</button>
            <button class="thread-composer-send" type="button" data-action="submit-reply-draft" ${activeDraft.submitting ? 'disabled' : ''}>${escapeHtml(activeDraft.submitting ? t('thread.replySigning') : t('common.reply'))}</button>
          </div>
          ${picker}
        </div>
      </form>`;
  }
  const field = canReply
    ? `<button class="thread-composer-field" type="button" data-action="open-reply-draft" data-board-id="${escapeAttribute(context.boardId)}" data-thread-id="${escapeAttribute(context.threadId)}">${escapeHtml(t('thread.composerPlaceholder'))}</button>`
    : `<a class="thread-composer-field" href="#/login">${escapeHtml(t('thread.composerPlaceholder'))}</a>`;

  return `
    <div class="thread-reply-composer">
      <div class="thread-reply-avatar${sessionIdentity ? '' : ' is-anonymous'}">${escapeHtml(sessionIdentity ? threadInitial(shortIdentity(sessionIdentity), sessionIdentity) : '·')}</div>
      ${field}
      <button class="thread-composer-send" type="button" ${canReply ? `data-action="open-reply-draft" data-board-id="${escapeAttribute(context.boardId)}" data-thread-id="${escapeAttribute(context.threadId)}"` : 'disabled'}>${escapeHtml(label)}</button>
    </div>
  `;
}

function renderMentionActor(actor) {
  const label = actor.displayName || actor.handle || shortIdentity(actor.did);
  const handle = actor.handle ? `@${String(actor.handle).replace(/^@/, '')}` : shortIdentity(actor.did);
  return `<button class="reply-mention-result" type="button" data-action="select-reply-mention" data-did="${escapeAttribute(actor.did)}" data-handle="${escapeAttribute(actor.handle ?? '')}" data-display-name="${escapeAttribute(actor.displayName ?? '')}">
    <span class="reply-mention-avatar">${escapeHtml(threadInitial(label, actor.did))}</span>
    <span><strong>${escapeHtml(label)}</strong><small>${escapeHtml(handle)}</small></span>
  </button>`;
}

function renderThreadReplies(posts, context = {}) {
  return `
    <section class="thread-replies" aria-labelledby="thread-replies-title">
      <div class="thread-replies-head">
        <h3 id="thread-replies-title">${escapeHtml(t('thread.repliesTitle', { count: posts.length }))}</h3>
      </div>
      ${
        posts.length
          ? posts.map((post) => renderThreadReplyItem(post, context)).join('')
          : `<p class="empty-state">${escapeHtml(t('thread.noReplies'))}</p>`
      }
    </section>
  `;
}

export function renderReactions(entity, targetType, context = {}) {
  const reactions = entity.reactions ?? [];
  const did = context.session?.subjectDid ?? context.session?.did;
  const mine = reactions.find((r) => (r.signingAuthorDid || r.authorDid) === did);
  const common = ` data-board-id="${escapeAttribute(context.boardId ?? entity.boardId ?? '')}" data-target-id="${escapeAttribute(entity.id ?? '')}" data-target-type="${targetType}" data-existing-id="${escapeAttribute(mine?.id ?? '')}" data-revision="${escapeAttribute(mine?.revision ?? '')}"`;
  const types = [['thumbsUp', '👍'], ['happy', '😄'], ['sad', '😢'], ['angry', '😠']];
  return `<div class="reaction-controls">
    ${context.session?.capabilities?.canReact ? `<details class="reaction-picker"><summary aria-label="${escapeAttribute(t('reaction.choose'))}">${types.find(([type]) => type === mine?.reactionType)?.[1] ?? '♡'} ${escapeHtml(t('reaction.choose'))}</summary>
      <div class="reaction-options">${types.map(([type, emoji]) => `<button type="button" data-action="react"${common} data-reaction-type="${type}" aria-pressed="${mine?.reactionType === type}" aria-label="${escapeAttribute(t(`reaction.${type}`))}">${emoji}</button>`).join('')}
      ${mine ? `<button type="button" data-action="react"${common} data-reaction-type="remove">${escapeHtml(t('reaction.remove'))}</button>` : ''}</div></details>` : ''}
    <details class="reaction-people"><summary>${types.filter(([type]) => reactions.some((r) => r.reactionType === type)).map(([type, emoji]) => `${emoji} ${reactions.filter((r) => r.reactionType === type).length}`).join(' · ') || '♡ 0'} <span>${escapeHtml(t('reaction.people'))}</span></summary>
      <div class="reaction-people-list">${reactions.length ? types.map(([type, emoji]) => {
        const people = reactions.filter((r) => r.reactionType === type);
        return people.length ? `<section><h4>${emoji} ${escapeHtml(t(`reaction.${type}`))} · ${people.length}</h4><ul>${people.map((person) => `<li>${renderProfileAuthorLink({ author: person.authorDid, label: authorDisplayName(person), className: 'reaction-person' })}</li>`).join('')}</ul></section>` : '';
      }).join('') : escapeHtml(t('reaction.empty'))}</div>
    </details>
  </div>`;
}

function renderThreadReplyItem(post, context = {}) {
  const anonymous = Boolean(context.anonymousReplies) || !post.authorDid && !post.subjectDid && !post.author;
  const author = post.authorDid || post.subjectDid || post.author || null;
  const displayName = authorDisplayName(post);
  const avatar = anonymous ? '·' : threadInitial(displayName, author);
  const authorLabel = anonymous ? t('common.anonymous') : displayName;
  const title = author && !anonymous && authorLabel !== shortIdentity(author) ? ` title="${escapeAttribute(author)}"` : '';

  if (post.removed) {
    return `
      <article class="thread-reply-item is-removed">
        <div class="thread-reply-avatar${anonymous ? ' is-anonymous' : ''}">${escapeHtml(avatar)}</div>
        <div class="thread-reply-content">
          <div class="thread-reply-top">
            ${anonymous
              ? `<span class="thread-reply-name"${title}>${escapeHtml(authorLabel)}</span>`
              : renderProfileAuthorLink({ author, label: authorLabel, className: 'thread-reply-name' })}
            ${renderThreadTime(post.createdAt ?? post.updatedAt, 'thread-reply-time')}
          </div>
          ${renderRemovedTombstone(post.reasonCode)}
        </div>
      </article>
    `;
  }

  const report = context.authenticated
    ? renderReportControl({
        targetKind: 'post',
        targetRef: post.id ?? '',
        boardId: context.boardId ?? '',
      })
    : '';
  const ownerActions = renderOwnerActions(
    post,
    'post',
    context,
    post.body ?? post.content ?? '',
  );

  return `
    <article class="thread-reply-item">
      <div class="thread-reply-avatar${anonymous ? ' is-anonymous' : ''}">${escapeHtml(avatar)}</div>
      <div class="thread-reply-content">
        <div class="thread-reply-top">
          ${anonymous
            ? `<span class="thread-reply-name is-anonymous"${title}>${escapeHtml(authorLabel)}</span>`
            : renderProfileAuthorLink({ author, label: authorLabel, className: 'thread-reply-name' })}
          ${renderThreadTime(post.createdAt ?? post.updatedAt, 'thread-reply-time')}
          ${ownerActions}
        </div>
        <div class="thread-reply-body">${renderThreadParagraphs(post.body ?? post.content ?? '', { mentions: post.mentions })}</div>
        <div class="thread-mini-actions">
          ${renderReactions(post, 'post', context)}
          ${renderThreadMiniAction('comment', post.replyCount ?? 0)}
          ${report}
        </div>
      </div>
    </article>
  `;
}

function renderOwnerActions(entity, entityType, context, currentValue) {
  const sessionDid = context.session?.subjectDid ?? context.session?.did ?? '';
  const authorDid = entity.authorDid ?? entity.subjectDid ?? entity.author ?? '';
  if (!sessionDid || sessionDid !== authorDid || !entity.id || !entity.revision) return '';

  const common =
    ` data-entity-type="${escapeAttribute(entityType)}"` +
    ` data-entity-id="${escapeAttribute(entity.id)}"` +
    ` data-board-id="${escapeAttribute(context.boardId ?? '')}"` +
    ` data-revision="${escapeAttribute(entity.revision)}"`;
  return `
    <span class="content-owner-actions">
      <button type="button" data-action="edit-own-content"${common} data-current-value="${escapeAttribute(currentValue)}">${escapeHtml(t('content.edit'))}</button>
      <button type="button" data-action="delete-own-content"${common}>${escapeHtml(t('content.delete'))}</button>
    </span>
  `;
}

function renderThreadMiniAction(kind, count) {
  return `<button class="thread-mini-action" type="button" aria-label="${escapeAttribute(t(`thread.action.${kind}`))}">${renderThreadActionIcon(kind)}<span>${escapeHtml(count)}</span></button>`;
}

function renderThreadContextRail(viewModel, board = {}) {
  const boardId = board.id || '';
  const boardTitle = board.title || board.id || t('common.board');
  const href = boardId ? `#/boards/${encodeURIComponent(boardId)}` : '#/boards';
  const permission = renderPermissionLabel(viewModel);
  const trustTier = trustTierLabel(viewModel.session?.trustTier ?? TRUST_TIERS.anonymous);

  return `
    <aside class="right-rail thread-context-rail" aria-label="${escapeAttribute(t('common.feedContextAria'))}">
      <section class="side-panel thread-board-card">
        <p class="section-label">${escapeHtml(t('thread.boardContext'))}</p>
        <a class="thread-board-title" href="${escapeAttribute(href)}">#${escapeHtml(boardTitle)}</a>
        <p class="thread-board-meta">${escapeHtml(permission)} · ${escapeHtml(t('common.trustTier'))}: ${escapeHtml(trustTier)}</p>
      </section>
      <section class="side-note">
        ${escapeHtml(t('home.publicScopeNote'))}
      </section>
    </aside>
  `;
}

// V3 trust-ladder posting gate: maps both V3 `min_post_tier` (`sms_verified`,
// `verified_human`) and legacy V2 board credential policies onto the clear
// 3-tier human ladder (Lv.0 Open / Lv.1 SMS Human / Lv.2 Strong Human) without
// exposing VC Wallet or raw credential claim jargon.
function boardPostingGate(board, session) {
  const minPostTier = board?.postingPolicy?.minPostTier ?? null;
  const credential = board?.accessPolicy?.credentialRequirement ?? null;
  const credentialGated = Boolean(credential);
  const lv1Gated = minPostTier === TRUST_TIERS.smsVerified;
  const lv2Gated = minPostTier === TRUST_TIERS.verifiedHuman || credentialGated;
  const gated = lv1Gated || lv2Gated;
  const trustTier = session?.trustTier ?? TRUST_TIERS.anonymous;
  const effectiveMinTier = lv2Gated
    ? TRUST_TIERS.verifiedHuman
    : lv1Gated
      ? TRUST_TIERS.smsVerified
      : minPostTier;

  return {
    gated,
    kind: credentialGated ? 'credential' : lv1Gated ? 'lv1' : 'tier',
    tierLevel: lv2Gated ? 2 : lv1Gated ? 1 : 0,
    requiredTier: effectiveMinTier,
    credential,
    description: credentialGated
      ? t('board.credentialRequirement')
      : lv1Gated
        ? t('board.lv1GateRequirement')
        : t('board.gateRequirement', { tier: trustTierLabel(effectiveMinTier) }),
    blocked:
      Boolean(session?.authenticated) &&
      (credentialGated || (gated && !meetsMinPostTier(trustTier, effectiveMinTier))),
  };
}

function renderGateBadge(gate = {}) {
  const label = gate.tierLevel === 1
    ? t('board.lv1GateBadge')
    : gate.kind === 'credential'
      ? t('board.credentialGateBadge')
      : t('board.gateBadge');
  return `<span class="gate-badge">${escapeHtml(label)}</span>`;
}

function renderBoardPostAction(viewModel, gate) {
  if (gate.blocked) {
    return `
      <div class="gate-blocked" role="note">
        <button class="primary-action" type="button" disabled>${escapeHtml(t('common.newThread'))}</button>
        <p>${escapeHtml(gate.kind === 'credential'
          ? t('board.credentialBlockedMessage')
          : t('board.gateBlockedMessage', { tier: trustTierLabel(viewModel.session?.trustTier ?? TRUST_TIERS.anonymous) }))}</p>
      </div>
    `;
  }

  const boardId = viewModel.board?.id || viewModel.board?.slug || '';
  const boardAttribute = boardId ? ` data-board-id="${escapeAttribute(boardId)}"` : '';

  return viewModel.actions?.canCreateThread
    ? `<div class="board-create-actions"><button class="secondary-action" type="button" data-action="new-thread"${boardAttribute}>${escapeHtml(t('common.newThread'))}</button><button class="primary-action board-new-poll" type="button" data-action="new-poll"${boardAttribute}>${escapeHtml('新增投票')}</button></div>`
    : `<a class="primary-action" href="#/login">${escapeHtml(t('board.signInToPost'))}</a>`;
}

function renderMissingBoard(viewModel, board) {
  const boards = viewModel.boards ?? [];
  const boardTitle = board.title || board.id || t('common.board');

  return `
    <section class="cols" aria-labelledby="missing-board-title">
      ${renderLeftRail(viewModel, 'boards')}
      <section class="feed board-detail" aria-labelledby="missing-board-title">
        <section class="feed-head">
          <div>
            <p class="section-label">${escapeHtml(t('board.notAvailableKicker'))}</p>
            <h1 id="missing-board-title">${escapeHtml(boardTitle)}</h1>
            <p>${escapeHtml(t('board.notAvailableBody'))}</p>
          </div>
          <a class="primary-action" href="#/">${escapeHtml(t('common.backToFeed'))}</a>
        </section>
        ${renderBoardDirectory(boards, {
          title: t('boards.fromRelayTitle'),
          emptyText: t('boards.fromRelayEmpty'),
        })}
      </section>
      ${renderRightRail(viewModel, boards)}
    </section>
  `;
}

function renderLogin(viewModel, loginState = {}) {
  const status = loginState.status ?? viewModel.session?.status ?? 'idle';
  const challenge = loginState.challenge ?? null;
  const requestedScopes = loginState.requestedScopes ?? [];
  const statusCopy = loginStatusCopy(status);
  const v3Mode = loginState.v3Mode === 'login' ? 'login' : 'register';
  const v3Submitting = Boolean(loginState.v3Submitting);

  return `
    ${renderError(viewModel.error)}
    <section class="card v3-web-login" aria-labelledby="v3-login-title">
      <p class="section-label">${escapeHtml(t('login.v3.kicker'))}</p>
      <h2 id="v3-login-title">${escapeHtml(v3Mode === 'register' ? t('login.v3.registerTitle') : t('login.v3.loginTitle'))}</h2>
      <p>${escapeHtml(t('login.v3.body'))}</p>
      <form class="v3-auth-form" data-v3-passkey-form aria-busy="${v3Submitting}" data-v3-auth-mode="${escapeAttribute(v3Mode)}">
        ${
          v3Mode === 'register'
            ? `<label class="v3-auth-field">
                <span>${escapeHtml(t('login.v3.handleLabel'))}</span>
                <input name="handle" type="text" value="${escapeAttribute(loginState.v3Handle ?? '')}"${v3Submitting ? ' disabled' : ''} required minlength="2" maxlength="32" autocomplete="username webauthn" placeholder="${escapeAttribute(t('login.v3.handlePlaceholder'))}" />
              </label>`
            : ''
        }
        <p class="login-security-notice">${escapeHtml(t('login.v3.securityNotice'))} <a href="https://policies.google.com/privacy" target="_blank" rel="noopener noreferrer">Google Privacy</a> · <a href="https://policies.google.com/terms" target="_blank" rel="noopener noreferrer">Google Terms</a></p>
        <div class="v3-auth-actions">
          <button class="primary-action" type="submit"${v3Submitting ? ' disabled' : ''}>${escapeHtml(v3Submitting ? t('login.v3.submitting') : v3Mode === 'register' ? t('login.v3.passkeyRegisterButton') : t('login.v3.passkeyLoginButton'))}</button>
          <button class="secondary-action" type="button" data-action="toggle-v3-auth-mode"${v3Submitting ? ' disabled' : ''}>${escapeHtml(v3Mode === 'register' ? t('login.v3.switchToLogin') : t('login.v3.switchToRegister'))}</button>
        </div>
        <p class="qr-hint">${escapeHtml(t('login.v3.passkeyHint'))}</p>
      </form>
    </section>

    <details class="legacy-app-login"${challenge ? ' open' : ''}>
      <summary>${escapeHtml(t('login.v3.appFallbackSummary'))}</summary>
      <section class="login-grid" aria-labelledby="login-title">
        <div class="qr-block">
          ${renderChallengePayloadPreview(challenge)}
          <span class="label-mono">${escapeHtml(challenge ? t('login.scanWithApp') : t('login.appLogin'))}</span>
          <span class="qr-hint">${escapeHtml(challenge ? t('login.qrHint') : t('login.createApprovalRequest'))}</span>
        </div>
        <div class="card login-page">
          <p class="section-label">${escapeHtml(t('login.kicker'))}</p>
          <h2 id="login-title">${escapeHtml(t('login.title'))}</h2>
          <p>${escapeHtml(statusCopy.message)}</p>
          ${
            challenge
              ? `<button class="primary-action" type="button" data-action="poll-login">${escapeHtml(t('login.checkApproval'))}</button>`
              : `<button class="primary-action" type="button" data-action="start-login">${escapeHtml(statusCopy.button)}</button>`
          }
          ${challenge ? renderLoginChallengeDetails(challenge) : `<p class="scope-empty">${escapeHtml(t('login.noChallenge'))}</p>`}
          <p class="section-label">${escapeHtml(t('login.requestedScopes'))}</p>
          ${renderScopeChips(requestedScopes)}
        </div>
      </section>
      <aside class="info-banner">
        <span class="icon"></span>
        <div>
          <strong>${escapeHtml(t('login.identityStaysTitle'))}</strong>
          <span>${escapeHtml(t('login.identityStaysBody'))}</span>
        </div>
      </aside>
    </details>
  `;
}

function renderSessions(viewModel, uiState = {}) {
  const session = viewModel.session ?? {};
  if (session.authRail === 'v3_hosted' || !session.authenticated) {
    return renderV3AccountSettings(viewModel, uiState);
  }
  const scopes = session.scopes ?? [];
  const preferences = normalizeUiPreferences(uiState.preferences);
  const identity = shortIdentity(session.subjectDid || session.subject) || t('sessions.titleFallback');
  const trustTier = trustTierLabel(session.trustTier);

  return `
    ${renderError(viewModel.error)}
    <section class="settings-home" aria-labelledby="settings-title">
      <div class="settings-topbar">
        <span></span>
        <p id="settings-title" class="settings-title">${escapeHtml(t('settings.title'))}</p>
        <a href="#/" class="settings-done">${escapeHtml(t('settings.done'))}</a>
      </div>

      <section class="settings-identity-hero" aria-label="${escapeAttribute(t('settings.localIdentity'))}">
        <span class="settings-avatar" aria-hidden="true">${renderUserGlyph()}</span>
        <div>
          <h2>${escapeHtml(t('settings.localIdentity'))}</h2>
          <p>${escapeHtml(t('settings.localDidLine', { identity, trustTier }))}</p>
        </div>
        <span class="settings-edit">${escapeHtml(t('settings.edit'))}</span>
      </section>

      ${renderSettingsGroup(t('settings.identityGroup'), [
        renderSettingsRow({ icon: renderWalletGlyph(), title: t('settings.wallet.title'), code: 'WALLET', detail: t('settings.wallet.detail'), value: t('settings.wallet.value') }),
        renderSettingsRow({ icon: renderSyncGlyph(), title: t('settings.sync.title'), code: 'SYNC', detail: t('settings.sync.detail'), value: t('settings.sync.value') }),
        renderSettingsRow({ icon: renderShieldGlyph(), title: t('settings.audit.title'), code: 'ADMIN', detail: t('settings.audit.detail'), value: t('settings.audit.value') }),
        renderSettingsRow({ icon: t('settings.language.icon'), title: t('settings.language.title'), code: 'LANGUAGE', detail: t('settings.language.detail'), value: t('settings.language.value') }),
      ])}
      ${renderLanguagePicker()}

      ${renderSettingsGroup(t('settings.dailyGroup'), [
        renderSettingsRow({ icon: renderBellGlyph(), title: t('settings.inbox.title'), code: 'INBOX', detail: t('settings.inbox.detail'), value: t('settings.inbox.value') }),
        renderSettingsRow({ icon: renderNoticeGlyph(), title: t('settings.notifications.title'), code: 'NOTIFICATIONS', detail: t('settings.notifications.detail'), value: t('settings.notifications.value') }),
        renderSettingsRow({ icon: 'A', title: t('settings.reading.title'), code: 'READING', detail: t('settings.reading.detail'), value: t('settings.reading.value') }),
      ])}

      <section class="settings-preferences" aria-label="${escapeAttribute(t('settings.interfaceAria'))}">
        <p class="settings-group-label">${escapeHtml(t('settings.interfaceGroup'))}</p>
        <div class="settings-preference-block">
          <div class="settings-copy">
            <p class="section-label">${escapeHtml(t('settings.theme.label'))}</p>
            <h3>${escapeHtml(t('settings.theme.title'))}</h3>
            <p>${escapeHtml(t('settings.theme.body'))}</p>
          </div>
          <div class="theme-settings-grid">
            ${renderSceneThemePicker('personal', t('focus.personalScene'), preferences.personalTheme)}
            ${renderSceneThemePicker('forum', t('focus.forumScene'), preferences.forumTheme)}
          </div>
        </div>
        <div class="settings-preference-block">
          <div class="settings-copy">
            <p class="section-label">${escapeHtml(t('settings.motion.label'))}</p>
            <h3>${escapeHtml(t('settings.motion.title'))}</h3>
            <p>${escapeHtml(t('settings.motion.body'))}</p>
          </div>
          <div class="motion-options">
            ${renderMotionOption('slide', t('settings.motion.slide.title'), t('settings.motion.slide.body'), preferences.motionMode)}
            ${renderMotionOption('book', t('settings.motion.book.title'), t('settings.motion.book.body'), preferences.motionMode)}
            ${renderMotionOption('cube', t('settings.motion.cube.title'), t('settings.motion.cube.body'), preferences.motionMode)}
          </div>
        </div>
      </section>

      ${renderSettingsGroup(t('settings.boundariesGroup'), [
        renderSettingsRow({ icon: renderKeyGlyph(), title: t('settings.recovery.title'), code: 'RECOVERY', detail: t('settings.recovery.detail'), value: t('settings.recovery.value'), tone: 'danger' }),
        renderSettingsRow({ icon: renderBlockedGlyph(), title: t('settings.blocked.title'), code: 'BLOCKED', detail: t('settings.blocked.detail'), value: t('settings.blocked.value') }),
      ])}

      <section class="settings-session-card" aria-label="${escapeAttribute(t('sessions.kicker'))}">
        <p class="section-label">${escapeHtml(t('common.scopes'))}</p>
        ${renderScopeChips(scopes)}
        ${
          viewModel.actions?.canRevokeSession
            ? `<button class="danger-action" type="button" data-action="revoke-session">${escapeHtml(t('sessions.revokeCurrent'))}</button>`
            : ''
        }
      </section>

      <p class="settings-version">${escapeHtml(t('settings.version'))}</p>
    </section>
  `;
}

function renderV3AccountSettings(viewModel, uiState) {
  const session = viewModel.session ?? {};
  const preferences = normalizeUiPreferences(uiState.preferences);
  const disabled = uiState.accountBusy ? ' disabled' : '';
  const tier = Number.isInteger(session.v3TrustTier) ? session.v3TrustTier : 0;
  const attributes = (session.verifiedAttributes ?? [])
    .filter(value => ['twn_citizen', 'age_18_plus'].includes(value));
  const identity = session.handle || shortIdentity(session.subjectDid);
  return `
    ${renderError(viewModel.error)}
    <section class="settings-home account-settings" aria-labelledby="account-title">
      <div class="settings-topbar"><h1 id="account-title">${escapeHtml(t('account.title'))}</h1>
        <a href="#/" class="settings-done">${escapeHtml(t('settings.done'))}</a></div>
      ${session.authenticated ? `
        <section class="settings-session-card">
          <h2>${escapeHtml(identity)}</h2>
          <p>${escapeHtml(t(`account.tier${tier}`))}</p>
          <p>${escapeHtml(t('account.custody'))}</p>
          ${attributes.length ? `<p>${attributes.map(value => escapeHtml(t(`account.${value}`))).join(' · ')}</p>` : ''}
          <a href="#/profiles/${encodeURIComponent(session.subjectDid)}">${escapeHtml(t('account.profile'))}</a>
        </section>
        <section class="settings-session-card" aria-labelledby="verification-title">
          <h2 id="verification-title">${escapeHtml(t('account.verification'))}</h2>
          <p>${escapeHtml(t('account.validity'))}</p>
          <h3>${escapeHtml(t('account.tier1'))}</h3>
          <p>${escapeHtml(t('account.oauthDescription'))}</p>
          <p class="account-unavailable">${escapeHtml(t('account.oauthUnavailable'))}</p>
          <h3>${escapeHtml(t('account.tier2'))}</h3>
          <p>${escapeHtml(t('account.nfcDescription'))}</p>
          <details class="account-verification-guide"><summary>${escapeHtml(t('account.verifyOnPhone'))}</summary>
            <ol><li>${escapeHtml(t('account.phoneStep1', { handle: identity }))}</li>
              <li>${escapeHtml(t('account.phoneStep2'))}</li>
              <li>${escapeHtml(t('account.phoneStep3'))}</li></ol>
          </details>
          <button type="button" class="primary-action" data-action="refresh-account"${disabled}>${escapeHtml(t(uiState.accountBusy ? 'account.working' : 'account.refresh'))}</button>
        </section>
        <section class="settings-session-card">
          <h2>${escapeHtml(t('account.signOut'))}</h2>
          <p>${escapeHtml(t('account.signOutDescription'))}</p>
          <button type="button" class="danger-action" data-action="sign-out"${disabled}>${escapeHtml(t('account.signOut'))}</button>
        </section>` : `<section class="settings-session-card"><p>${escapeHtml(t('account.signInRequired'))}</p><a class="primary-action" href="#/login">${escapeHtml(t('common.login'))}</a></section>`}
      <section class="settings-session-card"><h2>${escapeHtml(t('settings.language.title'))}</h2>${renderLanguagePicker()}</section>
      <section class="settings-session-card">
        <h2>${escapeHtml(t('settings.interfaceGroup'))}</h2>
        <div class="theme-settings-grid">
          ${renderSceneThemePicker('personal', t('focus.personalScene'), preferences.personalTheme)}
          ${renderSceneThemePicker('forum', t('focus.forumScene'), preferences.forumTheme)}
        </div>
        <div class="motion-options">
          ${renderMotionOption('slide', t('settings.motion.slide.title'), t('settings.motion.slide.body'), preferences.motionMode)}
          ${renderMotionOption('book', t('settings.motion.book.title'), t('settings.motion.book.body'), preferences.motionMode)}
          ${renderMotionOption('cube', t('settings.motion.cube.title'), t('settings.motion.cube.body'), preferences.motionMode)}
        </div>
      </section>
    </section>`;
}

function renderLanguagePicker() {
  const current = getCurrentLocale();
  return `
    <nav class="language-picker" aria-label="${escapeAttribute(t('settings.language.title'))}">
      ${SUPPORTED_LOCALES.map((locale) => `
        <a
          class="language-option${locale === current ? ' is-active' : ''}"
          href="?lang=${encodeURIComponent(locale)}#/sessions"
          lang="${escapeAttribute(locale)}"
          ${locale === current ? 'aria-current="true"' : ''}
        >${escapeHtml(LOCALE_NATIVE_NAMES[locale])}</a>
      `).join('')}
    </nav>
  `;
}

/// The feed stage. The handoff's revised web layout drops the tab row above
/// the feed, so this is a single chronological stream: compose, then posts
/// carrying their own source labels. Board conversations stay reachable from
/// the rail's boards destination.
function renderMobileFocusStage(viewModel, boards, preferences) {
  return `
    <section class="mobile-focus-stage" data-motion-mode="${escapeAttribute(preferences.motionMode)}" aria-label="${escapeAttribute(t('focus.mobileAria'))}">
      ${renderPersonalScene(viewModel, boards, preferences)}
    </section>
  `;
}

/// The stream itself: compose, then the posts. The scene label and meta row
/// went with the switcher — each post carries its own source label, which is
/// how the handoff explains why something is in the feed.
function renderPersonalScene(viewModel, boards, preferences) {
  return `
    <section class="scene-panel personal-scene" data-scene="personal" data-scene-theme="${escapeAttribute(preferences.personalTheme)}" aria-label="${escapeAttribute(t('focus.personal.title'))}">
      <div class="forum-list">
        ${renderComposeCard(viewModel)}
        ${renderRelayFeed(boards, viewModel)}
      </div>
    </section>
  `;
}

function renderSignedPill(label) {
  return `<span class="signed-pill">${escapeHtml(label)}</span>`;
}

function renderSettingsGroup(label, rows) {
  return `
    <section class="settings-group">
      <p class="settings-group-label">${escapeHtml(label)}</p>
      <div class="settings-list">${rows.join('')}</div>
    </section>
  `;
}

function renderSettingsRow({ icon, title, code, detail, value, tone = 'neutral' }) {
  return `
    <div class="settings-row">
      <span class="settings-row-icon" aria-hidden="true">${icon}</span>
      <span class="settings-row-copy">
        <span class="settings-row-title">${escapeHtml(title)} <em>${escapeHtml(code)}</em></span>
        <span class="settings-row-detail">${escapeHtml(detail)}</span>
      </span>
      <span class="settings-row-value is-${escapeAttribute(tone)}">${escapeHtml(value)}</span>
      <span class="settings-chevron" aria-hidden="true">⌄</span>
    </div>
  `;
}

function renderSceneThemePicker(scene, label, selectedTheme) {
  const options = [
    ['light', t('settings.theme.light')],
    ['dark', t('settings.theme.dark')],
    ['auto', t('settings.theme.auto')],
  ];

  return `
    <div class="scene-theme-picker" data-scene="${escapeAttribute(scene)}">
      <div class="scene-theme-head">
        <strong>${escapeHtml(label)}</strong>
        <span>${escapeHtml(scene === 'personal' ? t('settings.theme.personalTag') : t('settings.theme.forumTag'))}</span>
      </div>
      <div class="theme-option-row">
        ${options
          .map(([theme, text]) => {
            const selected = selectedTheme === theme;
            return `<button class="theme-option${selected ? ' is-selected' : ''}" type="button" data-action="set-scene-theme" data-scene="${escapeAttribute(scene)}" data-theme="${escapeAttribute(theme)}" aria-pressed="${selected ? 'true' : 'false'}"><span class="theme-swatch is-${escapeAttribute(theme)}"></span>${escapeHtml(text)}</button>`;
          })
          .join('')}
      </div>
    </div>
  `;
}

function renderMotionOption(mode, title, description, selectedMode) {
  const selected = selectedMode === mode;
  return `
    <button class="motion-option${selected ? ' is-selected' : ''}" type="button" data-action="set-motion-mode" data-motion="${escapeAttribute(mode)}" aria-pressed="${selected ? 'true' : 'false'}">
      <span class="radio-dot" aria-hidden="true"></span>
      <span><strong>${escapeHtml(title)}</strong><em>${escapeHtml(description)}</em></span>
    </button>
  `;
}

function renderNotFound(viewModel) {
  const path = viewModel?.route?.params?.path;

  return `
    ${renderError(viewModel?.error)}
    <section class="card not-found-page" aria-labelledby="not-found-title">
      <p class="section-label">${escapeHtml(t('notFound.kicker'))}</p>
      <h2 id="not-found-title">${escapeHtml(t('notFound.title'))}</h2>
      ${path ? `<p>${escapeHtml(t('notFound.body', { path }))}</p>` : ''}
      <nav class="route-links" aria-label="${escapeAttribute(t('common.routeRecovery'))}">
        <a href="#/">${escapeHtml(t('common.home'))}</a>
        <a href="#/boards">${escapeHtml(t('common.boards'))}</a>
      </nav>
    </section>
  `;
}

// Transient UI notices (report submitted, action recorded) share the
// info-banner shell used by semantic errors.
function renderNotice(notice) {
  if (!notice) return '';

  return `
    <aside class="info-banner is-${escapeAttribute(notice.tone ?? 'success')}" role="status">
      <span class="icon"></span>
      <div>
        <strong>${escapeHtml(notice.title ?? '')}</strong>
        <span>${escapeHtml(notice.message ?? '')}</span>
      </div>
    </aside>
  `;
}

function renderThreadDraftForm(draft) {
  if (!draft) return '';

  const boardId = draft.boardId ?? '';
  const isPoll = draft.type === 'poll';
  const review = draft.reviewing
    ? `
      <div class="thread-signing-review" role="note">
        <strong>${escapeHtml(t('compose.signingReview.title'))}</strong>
        <p>${escapeHtml(t('compose.signingReview.body'))}</p>
        <dl>
          <div><dt>${escapeHtml(t('compose.signingReview.action'))}</dt><dd>${escapeHtml(t('compose.signingReview.publishThread'))}</dd></div>
          <div><dt>${escapeHtml(t('common.board'))}</dt><dd>#${escapeHtml(boardId)}</dd></div>
          <div><dt>${escapeHtml(t('compose.threadDraft.titleLabel'))}</dt><dd>${escapeHtml(draft.title ?? '')}</dd></div>
          <div><dt>${escapeHtml(t('compose.signingReview.visibility'))}</dt><dd>${escapeHtml(t('compose.signingReview.publicFederated'))}</dd></div>
        </dl>
      </div>
    `
    : `
      <label class="thread-draft-label">
        <span>${escapeHtml(t('compose.threadDraft.titleLabel'))}</span>
        <input type="text" data-thread-draft-title value="${escapeAttribute(draft.title ?? '')}" placeholder="${escapeAttribute(t('compose.threadDraft.titlePlaceholder'))}" autocomplete="off" />
      </label>
      ${isPoll ? renderPollDraftFields() : ''}
    `;

  return `
    <section class="card thread-draft-form" data-thread-draft-form data-board-id="${escapeAttribute(boardId)}" aria-labelledby="thread-draft-title">
      <div class="head">
        <h3 id="thread-draft-title">${escapeHtml(isPoll ? '新投票 · POLL' : t('compose.threadDraft.title'))}</h3>
        ${boardId ? `<span class="label-mono">#${escapeHtml(boardId)}</span>` : ''}
      </div>
      ${review}
      <div class="thread-draft-actions">
        <button class="secondary-action" type="button" data-action="cancel-thread-draft">${escapeHtml(t('common.cancel'))}</button>
        <button class="primary-action" type="button" data-action="${draft.reviewing ? 'confirm-thread-draft' : 'submit-thread-draft'}" data-board-id="${escapeAttribute(boardId)}">${escapeHtml(draft.reviewing ? t('compose.signingReview.confirm') : t('common.publish'))}</button>
      </div>
    </section>
  `;
}

function renderPollDraftFields() {
  return `<section class="poll-draft-fields" aria-label="投票選項">
    <div class="poll-draft-heading"><div><strong>投票選項</strong><span>討論標題即為投票題目；至少兩項。</span></div><span data-poll-option-count>2 個選項</span></div>
    <div data-poll-option-list>
      <label class="poll-draft-option"><input data-thread-draft-poll-option type="text" placeholder="選項 1" autocomplete="off" /><span aria-hidden="true">×</span></label>
      <label class="poll-draft-option"><input data-thread-draft-poll-option type="text" placeholder="選項 2" autocomplete="off" /><span aria-hidden="true">×</span></label>
    </div>
    <button class="poll-add-option" type="button" data-action="add-poll-option">＋ 新增選項</button>
    <label class="poll-duration"><span>結束時間</span><select data-thread-draft-poll-duration><option value="">不設定</option><option value="1">1 天後</option><option value="3" selected>3 天後</option><option value="7">7 天後</option></select></label>
  </section>`;
}

function renderError(error) {
  const description = describeError(error);
  if (!description) return '';

  return `
    <aside class="info-banner is-${escapeAttribute(description.tone)}" role="status">
      <span class="icon"></span>
      <div>
        <strong>${escapeHtml(description.title)}</strong>
        <span>${escapeHtml(description.message)}</span>
      </div>
    </aside>
  `;
}

function renderComposeCard(viewModel) {
  const audience = viewModel.session?.authenticated ? t('home.signedBySession') : t('home.loginRequiredForPosting');
  const boardId = viewModel.board?.id || viewModel.board?.slug || viewModel.boards?.[0]?.id || viewModel.boards?.[0]?.slug || '';
  const boardAttribute = boardId ? ` data-board-id="${escapeAttribute(boardId)}"` : '';
  const action = viewModel.actions?.showLogin
    ? `<a class="primary-action" href="#/login">${escapeHtml(t('home.loginToPost'))}</a>`
    : `<button class="primary-action" type="button" data-action="new-thread"${boardAttribute}>${escapeHtml(t('common.publish'))}</button>`;

  // The design's compose row: avatar · italic prompt · publish pill, with the
  // post-type and audience affordances on a second line.
  return `
    <section class="compose" aria-label="${escapeAttribute(t('common.createPostAria'))}">
      <div class="compose-prompt">
        <span class="avatar av">${escapeHtml(sessionAvatarInitial(viewModel.session))}</span>
        <p class="hint">${escapeHtml(t('home.composePrompt'))}</p>
        ${action}
      </div>
      <div class="compose-actions">
        <button type="button">${escapeHtml(t('common.note'))}</button>
        <button type="button">${escapeHtml(t('common.murmur'))}</button>
        <a href="#/boards">${escapeHtml(t('home.composeBoardAction'))}</a>
        <span>${escapeHtml(audience)}</span>
      </div>
    </section>
  `;
}

function sessionAvatarInitial(session) {
  const identity = session?.subjectDid || session?.subject || '';
  const value = String(identity).replace(/^did:[a-z]+:/i, '');
  const first = [...value].find((char) => /\S/.test(char));
  return (first ?? 'E').toUpperCase();
}

/// Left rail — the design's `rail`: an icon nav followed by the subscribed
/// boards. Destinations with no route yet render as disabled rows (the
/// design's shape, without dead links). At tablet width CSS collapses this
/// to the icons-only strip.
function renderLeftRail(viewModel, active) {
  const authenticated = Boolean(viewModel.session?.authenticated);
  const navItems = [
    { id: 'feed', label: t('common.feed'), href: '#/', glyph: 'home' },
    { id: 'discover', label: t('home.discover'), glyph: 'search', href: '#/discover' },
    { id: 'notifications', label: t('home.notifications'), glyph: 'bell', href: '#/notifications' },
    { id: 'boards', label: t('common.boards'), href: '#/boards', glyph: 'board' },
    {
      id: authenticated ? 'sessions' : 'login',
      label: authenticated ? t('common.you') : t('common.login'),
      href: authenticated ? '#/sessions' : '#/login',
      glyph: 'eye',
    },
  ];

  if (authenticated) {
    navItems.push({
      id: 'moderation',
      label: t('common.moderation'),
      href: '#/moderation',
      glyph: 'finger',
    });
  }

  const boards = viewModel.boards ?? [];

  return `
    <aside class="rail" aria-label="${escapeAttribute(t('common.navigationAria'))}">
      <nav class="rail-nav" aria-label="${escapeAttribute(t('common.navAria'))}">
        <p class="rail-label">${escapeHtml(t('common.navigate'))}</p>
        ${navItems.map((item) => renderRailNavItem(item, active)).join('')}
      </nav>
      <div class="rail-block rail-boards">
        <p class="rail-label">${escapeHtml(t('home.publicBoards'))} · ${escapeHtml(String(boards.length))}</p>
        ${
          boards.length
            ? boards.slice(0, 6).map((board) => renderRailBoardRow(board)).join('')
            : `<span class="rail-muted">${escapeHtml(t('common.noBoardsYet'))}</span>`
        }
      </div>
    </aside>
  `;
}

function renderRailNavItem(item, active) {
  const glyph = icon(item.glyph, 22, 'rail-icon');
  const label = `<span>${escapeHtml(item.label)}</span>`;

  if (item.upcoming) {
    return `<span class="rail-item is-upcoming" aria-disabled="true" title="${escapeAttribute(t('common.comingSoon'))}">${glyph}${label}</span>`;
  }

  const current = item.id === active ? ' aria-current="page"' : '';
  return `<a class="rail-item" href="${escapeAttribute(item.href)}"${current}>${glyph}${label}</a>`;
}

function renderRailBoardRow(board) {
  const title = board.title || board.slug || board.id || t('common.board');
  const href = `#/boards/${encodeURIComponent(board.id || board.slug || '')}`;
  const permission = board.permissions?.canWrite ? t('board.permissionWrite') : t('board.permissionRead');

  return `
    <a class="follow-row rail-board-row" href="${escapeAttribute(href)}">
      <span class="hashav" aria-hidden="true">#</span>
      <span class="meta">
        <span class="n">${escapeHtml(title)}</span>
        ${board.description ? `<span class="h">${escapeHtml(board.description)}</span>` : ''}
        <span class="board-policy">${escapeHtml(permission)}</span>
      </span>
    </a>
  `;
}

/// Right rail — the design's two context cards: the boards the relay is
/// serving, and the local-first promise block.
function renderRightRail(viewModel, boards) {
  return `
    <aside class="right-rail" aria-label="${escapeAttribute(t('common.feedContextAria'))}">
      <section class="side-panel card">
        <p class="section-label">${escapeHtml(t('home.publicBoards'))}</p>
        ${
          boards.length
            ? boards
                .slice(0, 4)
                .map((board) => {
                  const title = board.title || board.slug || board.id;
                  const href = `#/boards/${encodeURIComponent(board.id || board.slug || '')}`;
                  const permission = board.permissions?.canWrite ? t('board.permissionWrite') : t('board.permissionRead');
                  return `<a class="trend" href="${escapeAttribute(href)}"><span class="tag">#${escapeHtml(title)}</span><span class="n">${escapeHtml(permission)}</span></a>`;
                })
                .join('')
            : `<span>${escapeHtml(t('common.noBoardsYet'))}</span>`
        }
      </section>
      <section class="side-panel card promise-card">
        <p class="section-label">${escapeHtml(t('home.promiseTitle'))}</p>
        <div class="mini-promise">
          <span class="dot is-moss" aria-hidden="true"></span>
          <span class="tx"><b>${escapeHtml(t('home.promiseLocalTitle'))}</b>${escapeHtml(t('home.promiseLocalBody'))}</span>
        </div>
        <div class="mini-promise">
          <span class="dot is-accent" aria-hidden="true"></span>
          <span class="tx"><b>${escapeHtml(t('home.promiseConsentTitle'))}</b>${escapeHtml(t('home.promiseConsentBody'))}</span>
        </div>
      </section>
      <section class="side-note">
        ${escapeHtml(t('home.publicScopeNote'))}
      </section>
    </aside>
  `;
}

function renderRelayFeed(boards, viewModel) {
  let unavailableNotice = '';
  if (viewModel.publicFeed) {
    const threads = viewModel.publicFeed.threads ?? [];
    if (threads.length) {
      return `
        <section class="card thread-list home-public-feed" aria-label="${escapeAttribute(t('common.feed'))}">
          ${renderThreadList(threads, { session: viewModel.session })}
        </section>
      `;
    }

    if (!viewModel.publicFeed.unavailable) {
      return `<p class="empty-state">${escapeHtml(t('board.noThreads'))}</p>`;
    }

    unavailableNotice = `
      <aside class="info-banner is-warning" role="status">
        <span class="icon"></span>
        <div><span>${escapeHtml(t('home.publicFeedUnavailable'))}</span></div>
      </aside>
    `;
  }

  if (!boards.length) {
    return `${unavailableNotice}
      <article class="post empty-state-card">
        <div class="lane"><span class="av" aria-hidden="true">#</span></div>
        <div class="body">
          <div class="src">${escapeHtml(t('home.publicBoards'))}</div>
          <div class="text"><p>${escapeHtml(t('home.emptyBoardsBody'))}</p></div>
        </div>
      </article>
    `;
  }

  return `${unavailableNotice}${boards.map((board) => renderBoardFeedPost(board, viewModel)).join('')}`;
}

/// Feed card — the design's `post` anatomy: an avatar lane beside a body of
/// source row → author row → heading → text → action row. The relay feed
/// carries boards, so the actions are the board's real affordances rendered
/// as the design's icon buttons (no invented engagement counts).
function renderBoardFeedPost(board, viewModel) {
  const title = board.title || board.slug || board.id || t('common.board');
  const boardId = board.id || board.slug || title;
  const hostName = viewModel.host?.displayName || t('common.relay');
  const description = board.description;
  const href = `#/boards/${encodeURIComponent(boardId)}`;
  const canWrite = Boolean(board.permissions?.canWrite);

  return `
    <article class="post post-board${canWrite ? ' signed' : ''}">
      <div class="lane">
        <span class="av" aria-hidden="true">#</span>
      </div>
      <div class="body">
        <div class="row1">
          <a class="handle" href="${escapeAttribute(href)}">${escapeHtml(title)}${canWrite ? sealIcon(13) : ''}</a>
          <span class="when">${escapeHtml(hostName)}</span>
        </div>
        <div class="src">${escapeHtml(t('home.boardSource', { slug: boardId }))}</div>
        ${description ? `<div class="text"><p>${escapeHtml(description)}</p></div>` : ''}
        <div class="actions">
          <a class="act" href="${escapeAttribute(href)}">${icon('board', 21)}<span class="c">${escapeHtml(t('home.openBoard'))}</span></a>
          <span class="act is-static">${icon(canWrite ? 'write' : 'read', 21)}<span class="c">${escapeHtml(canWrite ? t('home.postingAllowedByRelay') : t('home.readOnlyFromRelay'))}</span></span>
        </div>
      </div>
    </article>
  `;
}

function renderBoardDirectory(boards, { title, emptyText }) {
  if (!boards.length) {
    return `
      <section class="card directory board-directory" aria-labelledby="board-directory-title">
        <h3 id="board-directory-title">${escapeHtml(title)}</h3>
        <p>${escapeHtml(emptyText)}</p>
      </section>
    `;
  }

  return `
    <section class="card directory board-directory" aria-labelledby="board-directory-title">
      <div class="directory-head">
        <h3 id="board-directory-title">${escapeHtml(title)}</h3>
        <span class="label-mono">${escapeHtml(t('common.publicCount', { count: boards.length }))}</span>
      </div>
      <ul>
        ${boards.map(renderBoardDirectoryItem).join('')}
      </ul>
    </section>
  `;
}

function renderBoardDirectoryItem(board) {
  const title = board.title || board.id || t('common.board');
  const href = `#/boards/${encodeURIComponent(board.id || '')}`;
  const gate = boardPostingGate(board, null);

  return `
    <li>
      <a href="${escapeAttribute(href)}">${escapeHtml(title)}${gate.gated ? ` ${renderGateBadge(gate)}` : ''}</a>
      <span class="perm${board.permissions?.canWrite ? '' : ' read'}">${escapeHtml(board.permissions?.canWrite ? t('boards.posting') : t('boards.readOnly'))}</span>
      ${board.description ? `<p class="descr">${escapeHtml(board.description)}</p>` : ''}
    </li>
  `;
}

function renderThreadList(threads, context = {}) {
  if (!threads.length) {
    return `<p class="empty-state">${escapeHtml(t('board.noThreads'))}</p>`;
  }

  return `
    <ul>
      ${threads.map((thread) => renderThreadItem(thread, context)).join('')}
    </ul>
  `;
}

function renderThreadItem(thread, context = {}) {
  const title = threadTitle(thread);
  const author = threadAuthor(thread);
  const signed = Boolean(author);
  const initial = threadInitial(title, authorDisplayName(thread) || author);
  const locked = Boolean(thread.locked);
  const posts = thread.posts ?? [];
  const threadId = thread.id ?? '';
  const authenticated = Boolean(context.session?.authenticated);
  const boardId = thread.boardId || context.boardId || '';
  const boardSlug = thread.boardSlug || context.boardSlug || boardId;
  const boardTitle = thread.boardTitle || context.boardTitle || boardId;
  const href = threadId && boardSlug
    ? `#/boards/${encodeURIComponent(boardSlug)}/threads/${encodeURIComponent(threadId)}`
    : null;
  const replyCount = threadReplyCount(thread, posts);
  const status = locked ? t('error.threadLocked.title') : t('thread.statusActive');
  const report = authenticated
    ? renderReportControl({
        targetKind: 'thread',
        targetRef: threadId,
        boardId,
      })
    : '';
  const titleContent = `${escapeHtml(title)}${locked ? ` ${renderLockedBadge()}` : ''}`;
  const rowBody = `
    <span class="board-thread-avatar">${escapeHtml(initial)}</span>
    <span class="board-thread-copy">
      ${boardTitle ? `<span class="board-thread-board"><span aria-hidden="true">#</span>${escapeHtml(boardTitle)}</span>` : ''}
      <span class="board-thread-status"><span class="d${replyCount === 0 ? ' new' : ''}" aria-hidden="true"></span>${escapeHtml(t('board.replyCount', { count: replyCount }))} · ${escapeHtml(status)}</span>
      <span class="board-thread-title">${titleContent}</span>
      ${thread.poll ? '<span class="label-mono">投票</span>' : ''}
      <span class="board-thread-by">
        ${renderThreadIdentity(thread)}
        ${renderThreadTime(thread.updatedAt ?? thread.createdAt, 'board-thread-time')}
      </span>
      ${locked ? renderLockedBanner(thread.lockReasonCode) : ''}
    </span>
  `;

  return `
    <li class="board-thread-row${signed ? ' is-signed' : ''}${locked ? ' is-locked' : ''}"${locked ? ' data-locked="true"' : ''}${threadId ? ` data-thread-id="${escapeAttribute(threadId)}"` : ''}>
      ${
        href
          ? `<a class="board-thread-link thread-title-link" href="${escapeAttribute(href)}">${rowBody}</a>`
          : `<div class="board-thread-link">${rowBody}</div>`
      }
      <div class="board-thread-tools">${renderReactions(thread, 'thread', { ...context, boardId })}${report}</div>
    </li>
  `;
}

// Tombstone for a post removed from this board projection: the content is
// stripped, only the reason code remains visible (to everyone, including the
// author — constitution-mandated visibility).
function renderRemovedTombstone(reasonCode) {
  return `
    <p class="post-tombstone" role="note">
      ${escapeHtml(t('moderation.removedTombstone', { reason: reasonCodeLabel(reasonCode) }))}
    </p>
  `;
}

// Curated federated ("站外 / fediverse") content. Constitution invariants:
// it renders ONLY on boards the host opted into (external_inclusion), is always
// labeled with its origin (instance + actor) and compliance level, is visually
// distinct from native posts, and is NEVER presented as verified. When the
// board did not opt in, nothing renders (and the data layer made no fetch).
function renderExternalSection(board, externalContent) {
  if (board?.postingPolicy?.externalInclusion !== true) {
    return '';
  }

  const items = externalContent?.items ?? [];
  const unavailable = Boolean(externalContent?.unavailable);

  const body = unavailable
    ? `<p class="empty-state">${escapeHtml(t('board.external.unavailable'))}</p>`
    : items.length
      ? `<ul class="external-list">${items.map(renderExternalItem).join('')}</ul>`
      : `<p class="empty-state">${escapeHtml(t('board.external.empty'))}</p>`;

  return `
    <section class="card external-section" aria-labelledby="external-section-title" data-external-section>
      <div class="head">
        <h3 id="external-section-title">${escapeHtml(t('board.external.title'))}</h3>
        <span class="external-origin-badge">${escapeHtml(t('board.external.badge'))}</span>
      </div>
      <p class="external-disclaimer" role="note">${escapeHtml(t('board.external.disclaimer'))}</p>
      ${body}
    </section>
  `;
}

function renderExternalItem(item) {
  const origin = item.instance || item.actorUri || t('board.external.unknownOrigin');
  const actor = item.actorUri || t('board.external.unknownActor');

  return `
    <li class="external-item" data-external-item>
      <div class="external-item-head">
        <span class="external-origin">${escapeHtml(
          t('board.external.from', { instance: origin }),
        )}</span>
        ${renderComplianceBadge(item.complianceLevel)}
      </div>
      <p class="external-body">${escapeHtml(item.content ?? '')}</p>
      <p class="external-actor">${escapeHtml(
        t('board.external.actor', { actor }),
      )}</p>
    </li>
  `;
}

// compatible = instance we assessed; unknown = un-assessed / lower-ranked.
function renderComplianceBadge(level) {
  const compatible = level === 'compatible';
  const label = compatible
    ? t('board.external.compliance.compatible')
    : t('board.external.compliance.unknown');

  return `<span class="compliance-badge is-${compatible ? 'compatible' : 'unknown'}">${escapeHtml(label)}</span>`;
}

function renderLockedBadge() {
  return `<span class="locked-badge">${escapeHtml(t('moderation.target.thread'))} · ${escapeHtml(t('error.threadLocked.title'))}</span>`;
}

function renderLockedBanner(lockReasonCode) {
  return `
    <p class="locked-banner" role="note">
      ${escapeHtml(t('moderation.lockedBanner', { reason: reasonCodeLabel(lockReasonCode) }))}
    </p>
  `;
}

// Inline report picker (signed-in sessions only). The reason enum mirrors the
// relay contract; "other" requires a note, enforced again relay-side.
function renderReportControl({ targetKind, targetRef, boardId }) {
  const targetData = `data-target-kind="${escapeAttribute(targetKind)}" data-target-ref="${escapeAttribute(targetRef)}" data-board-id="${escapeAttribute(boardId)}"`;

  return `
    <details class="report-control">
      <summary class="report-trigger">${escapeHtml(t('report.action'))}</summary>
      <form class="report-form" aria-label="${escapeAttribute(t('report.formAria'))}" data-report-form ${targetData}>
        <label class="report-field">
          <span>${escapeHtml(t('report.reasonLabel'))}</span>
          <select data-report-reason>
            ${REPORT_REASON_CODES.map(
              (code) =>
                `<option value="${escapeAttribute(code)}">${escapeHtml(reasonCodeLabel(code))}</option>`,
            ).join('')}
          </select>
        </label>
        <label class="report-field">
          <span>${escapeHtml(t('report.noteLabel'))}</span>
          <textarea data-report-note rows="2"></textarea>
        </label>
        <p class="report-note-hint">${escapeHtml(t('report.noteRequiredHint'))}</p>
        <button type="button" class="primary-action" data-action="submit-report" ${targetData}>${escapeHtml(t('report.submit'))}</button>
      </form>
    </details>
  `;
}

function renderModeration(viewModel, uiState = {}) {
  const moderation = viewModel.moderation ?? {
    status: 'signed_out',
    reportGroups: [],
    auditActions: [],
    error: null,
  };

  return `
    ${renderNotice(uiState.notice)}
    ${renderError(viewModel.error)}
    <section class="cols" aria-labelledby="moderation-title">
      ${renderLeftRail(viewModel, 'moderation')}
      <section class="feed moderation-console" aria-labelledby="moderation-title">
        <div class="feed-head">
          <div>
            <p class="section-label">${escapeHtml(t('moderation.kicker'))}</p>
            <h1 id="moderation-title">${escapeHtml(t('moderation.title'))}</h1>
            <p>${escapeHtml(t('moderation.subtitle'))}</p>
          </div>
          <a class="primary-action" href="#/">${escapeHtml(t('common.backToFeed'))}</a>
        </div>
        ${renderModerationBody(moderation)}
      </section>
      ${renderRightRail(viewModel, viewModel.boards ?? [])}
    </section>
  `;
}

function renderModerationBody(moderation) {
  if (moderation.status === 'signed_out') {
    return `
      <section class="card moderation-state" aria-labelledby="moderation-signed-out-title">
        <h3 id="moderation-signed-out-title">${escapeHtml(t('moderation.signedOut.title'))}</h3>
        <p>${escapeHtml(t('moderation.signedOut.body'))}</p>
        <a class="primary-action" href="#/login">${escapeHtml(t('common.login'))}</a>
      </section>
    `;
  }

  if (moderation.status === 'not_moderator') {
    return `
      <section class="card moderation-state moderation-forbidden" aria-labelledby="moderation-forbidden-title">
        <p class="section-label">${escapeHtml(t('moderation.notModerator.kicker'))}</p>
        <h3 id="moderation-forbidden-title">${escapeHtml(t('moderation.notModerator.title'))}</h3>
        <p>${escapeHtml(t('moderation.notModerator.body'))}</p>
      </section>
    `;
  }

  return `
    ${renderModerationQueue(moderation.reportGroups ?? [])}
    ${renderModerationAudit(moderation.auditActions ?? [])}
  `;
}

function renderModerationQueue(reportGroups) {
  const reportCount = reportGroups.reduce(
    (total, group) => total + group.reports.length,
    0,
  );

  if (!reportCount) {
    return `
      <section class="card moderation-queue" aria-labelledby="moderation-queue-title">
        <h3 id="moderation-queue-title">${escapeHtml(t('moderation.queueTitle', { count: 0 }))}</h3>
        <p class="empty-state">${escapeHtml(t('moderation.queueEmpty'))}</p>
      </section>
    `;
  }

  return `
    <section class="card moderation-queue" aria-labelledby="moderation-queue-title">
      <h3 id="moderation-queue-title">${escapeHtml(t('moderation.queueTitle', { count: reportCount }))}</h3>
      ${reportGroups.map(renderModerationBoardGroup).join('')}
    </section>
  `;
}

function renderModerationBoardGroup(group) {
  return `
    <section class="moderation-board-group" data-board-id="${escapeAttribute(group.boardId)}">
      <p class="label-mono">${escapeHtml(t('moderation.boardGroup', { board: group.boardId }))}</p>
      ${group.reports.map(renderModerationReport).join('')}
    </section>
  `;
}

function renderModerationReport(report) {
  return `
    <article class="moderation-report" data-report-id="${escapeAttribute(report.id ?? '')}">
      <div class="moderation-report-meta">
        <span class="target-kind">${escapeHtml(targetKindLabel(report.targetKind))}</span>
        <code>${escapeHtml(report.targetRef)}</code>
        <span class="reason-chip">${escapeHtml(reasonCodeLabel(report.reasonCode))}</span>
        <span class="ago">${escapeHtml(report.insertedAt ? formatExpiry(report.insertedAt) : t('common.recent'))}</span>
      </div>
      ${report.note ? `<p class="moderation-note">${escapeHtml(t('moderation.note'))} · ${escapeHtml(report.note)}</p>` : ''}
      <p class="moderation-reporter">${escapeHtml(t('moderation.reporter'))} · ${escapeHtml(shortIdentity(report.reporterDid))}</p>
      <div class="moderation-actions">
        ${actionsForTargetKind(report.targetKind)
          .map((action) => renderModerationActionButton(action, report))
          .join('')}
      </div>
    </article>
  `;
}

function renderModerationActionButton(action, report) {
  return `<button type="button" class="moderation-action-btn${action === 'dismiss_report' ? '' : ' is-primary'}" data-action="moderation-action" data-mod-action="${escapeAttribute(action)}" data-report-id="${escapeAttribute(report.id ?? '')}" data-target-ref="${escapeAttribute(report.targetRef)}" data-board-id="${escapeAttribute(report.boardId)}" data-reason-code="${escapeAttribute(report.reasonCode ?? '')}">${escapeHtml(moderationActionLabel(action))}</button>`;
}

function renderModerationAudit(auditActions) {
  if (!auditActions.length) {
    return `
      <section class="card moderation-audit" aria-labelledby="moderation-audit-title">
        <h3 id="moderation-audit-title">${escapeHtml(t('moderation.auditTitle'))}</h3>
        <p class="empty-state">${escapeHtml(t('moderation.auditEmpty'))}</p>
      </section>
    `;
  }

  return `
    <section class="card moderation-audit" aria-labelledby="moderation-audit-title">
      <h3 id="moderation-audit-title">${escapeHtml(t('moderation.auditTitle'))}</h3>
      <ul>
        ${auditActions.map(renderModerationAuditEntry).join('')}
      </ul>
    </section>
  `;
}

function renderModerationAuditEntry(action) {
  return `
    <li class="moderation-audit-entry">
      <strong>${escapeHtml(moderationActionLabel(action.action))}</strong>
      <code>${escapeHtml(action.targetRef)}</code>
      <span class="reason-chip">${escapeHtml(reasonCodeLabel(action.reasonCode))}</span>
      <span>#${escapeHtml(action.boardId)}</span>
      <span>${escapeHtml(shortIdentity(action.moderatorDid))}</span>
      <span class="ago">${escapeHtml(action.insertedAt ? formatExpiry(action.insertedAt) : t('common.recent'))}</span>
    </li>
  `;
}

function renderLoginChallengeDetails(challenge) {
  return `
    <dl class="challenge-details">
      <div>
        <dt>${escapeHtml(t('login.challengeId'))}</dt>
        <dd><code>${escapeHtml(challenge.challengeId)}</code></dd>
      </div>
      <div>
        <dt>${escapeHtml(t('login.expires'))}</dt>
        <dd>${escapeHtml(formatExpiry(challenge.expiresAt))}</dd>
      </div>
      <div>
        <dt>${escapeHtml(t('login.approval'))}</dt>
        <dd>${escapeHtml(t('login.approvalBody'))}</dd>
      </div>
    </dl>
  `;
}

function renderScopeChips(scopes) {
  if (!scopes.length) return `<p class="scope-empty">${escapeHtml(t('scope.empty'))}</p>`;

  return `
    <ul class="scope-list" aria-label="${escapeAttribute(t('common.scopes'))}">
      ${scopes.map((scope) => `<li>${escapeHtml(formatScope(scope))}</li>`).join('')}
    </ul>
  `;
}

function renderSessionMetric(label, value, copy) {
  return `
    <div>
      <dt>${escapeHtml(label)}</dt>
      <dd>${escapeHtml(value)}</dd>
      <p>${escapeHtml(copy)}</p>
    </div>
  `;
}

function renderChallengePayloadPreview(challenge) {
  if (!challenge) {
    return `
      <div class="challenge-payload-preview" aria-label="${escapeAttribute(t('login.emptyAria'))}">
        <strong>${escapeHtml(t('login.noActiveChallenge'))}</strong>
        <span>${escapeHtml(t('login.createApprovalRequest'))}</span>
      </div>
    `;
  }

  return `
    <div class="challenge-payload-preview" aria-label="${escapeAttribute(t('login.activeQrAria'))}">
      ${renderQrCodeSvg(challenge.qrPayload || challenge.deepLink || '', { ariaLabel: t('login.qrAria') })}
      ${safeApprovalLink(challenge) ? `<a class="primary-action open-elix-app" href="${escapeAttribute(safeApprovalLink(challenge))}">${escapeHtml(t('login.openApp'))}</a>` : ''}
      <a href="/support">${escapeHtml(t('login.needApp'))}</a>
      <strong>${escapeHtml(challenge.challengeId)}</strong>
      <span>${escapeHtml(t('login.scanInstruction'))}</span>
    </div>
  `;
}

function renderPermissionLabel(viewModel) {
  if (viewModel.actions?.canCreateThread) return t('common.postingAvailable');
  if (viewModel.session?.authenticated) return t('common.readOnly');
  return t('common.readOnly');
}

function loginStatusCopy(status) {
  if (status === 'pending') {
    return {
      button: t('login.status.pending.button'),
      message: t('login.status.pending.message'),
      retry: false,
    };
  }

  if (status === 'rejected') {
    return {
      button: t('login.status.rejected.button'),
      message: t('login.status.rejected.message'),
      retry: true,
    };
  }

  if (status === 'expired') {
    return {
      button: t('login.status.expired.button'),
      message: t('login.status.expired.message'),
      retry: true,
    };
  }

  return {
    button: t('login.status.idle.button'),
    message: t('login.status.idle.message'),
    retry: false,
  };
}

function normalizeUiPreferences(preferences = {}) {
  return {
    activeScene: preferences.activeScene === 'forum' ? 'forum' : 'personal',
    personalTheme: normalizeTheme(preferences.personalTheme),
    forumTheme: normalizeTheme(preferences.forumTheme),
    motionMode: ['slide', 'book', 'cube'].includes(preferences.motionMode)
      ? preferences.motionMode
      : 'book',
    coachmarkDismissed: Boolean(preferences.coachmarkDismissed),
  };
}

function normalizeTheme(value) {
  return ['light', 'dark', 'auto'].includes(value) ? value : 'auto';
}

function renderThreadActionIcon(kind) {
  const paths = {
    heart: '<path d="M10 17 C6.2 14.2 4 11.9 4 8.8 C4 6.7 5.4 5.2 7.2 5.2 C8.4 5.2 9.3 5.8 10 6.8 C10.7 5.8 11.6 5.2 12.8 5.2 C14.6 5.2 16 6.7 16 8.8 C16 11.9 13.8 14.2 10 17 Z"/>',
    comment: '<path d="M5 5.5 H15 V12.5 H10.8 L7 15.5 V12.5 H5 Z"/>',
    repost: '<path d="M6 7 H14 L12 5 M14 13 H6 L8 15"/>',
    share: '<path d="M8.5 6.5 L10 5 L11.5 6.5 M10 5 V12"/><path d="M6 10 V15 H14 V10"/>',
  };

  return `<svg class="thread-action-icon" viewBox="0 0 20 20" aria-hidden="true" focusable="false">${paths[kind] ?? paths.heart}</svg>`;
}

function renderUserGlyph() {
  return `
    <svg viewBox="0 0 20 20" aria-hidden="true" focusable="false">
      <circle cx="10" cy="7" r="3.2" />
      <path d="M4 17 C5 13.2 7 11.6 10 11.6 C13 11.6 15 13.2 16 17" />
    </svg>
  `;
}

function renderWalletGlyph() {
  return `<svg viewBox="0 0 20 20"><circle cx="10" cy="10" r="5"/><circle cx="10" cy="10" r="2"/></svg>`;
}

function renderSyncGlyph() {
  return `<svg viewBox="0 0 20 20"><path d="M15 7 A5 5 0 0 0 6 5 L4 7 M5 13 A5 5 0 0 0 14 15 L16 13"/><path d="M4 4 V7 H7 M16 16 V13 H13"/></svg>`;
}

function renderShieldGlyph() {
  return `<svg viewBox="0 0 20 20"><path d="M10 3 L15 5 V9 C15 12.4 13.1 14.8 10 17 C6.9 14.8 5 12.4 5 9 V5 Z"/><path d="M8 10 L9.4 11.4 L12.4 8.2"/></svg>`;
}

function renderBellGlyph() {
  return `<svg viewBox="0 0 20 20"><path d="M6 9 C6 6.3 7.6 4.5 10 4.5 C12.4 4.5 14 6.3 14 9 V12 L15.5 14 H4.5 L6 12 Z"/><path d="M8.5 15 C9 16 11 16 11.5 15"/></svg>`;
}

function renderNoticeGlyph() {
  return `<svg viewBox="0 0 20 20"><path d="M10 3 L15 10 L10 17 L5 10 Z"/></svg>`;
}

function renderKeyGlyph() {
  return `<svg viewBox="0 0 20 20"><circle cx="7" cy="10" r="3"/><path d="M10 10 H17 M14 10 V13 M16 10 V12"/></svg>`;
}

function renderBlockedGlyph() {
  return `<svg viewBox="0 0 20 20"><circle cx="10" cy="10" r="7"/><path d="M5 5 L15 15"/></svg>`;
}

function escapeAttribute(value) {
  return escapeHtml(value).replaceAll('`', '&#96;');
}

function safeHref(value) {
  const rawValue = String(value ?? '');
  try {
    const parsed = new URL(rawValue);
    if (['trisaura:', 'https:', 'http:'].includes(parsed.protocol)) {
      return escapeAttribute(rawValue);
    }
  } catch {
    return '#';
  }

  return '#';
}

export function safeApprovalLink(challenge) {
  try {
    const url = new URL(challenge?.deepLink || challenge?.qrPayload || '');
    if (url.protocol !== 'trisaura:' || url.hostname !== 'web-session' || url.pathname !== '/approve') return null;
    const id = url.searchParams.get('challenge_id');
    const relay = new URL(url.searchParams.get('relay_origin'));
    const expected = new URL(challenge.expectedRelayOrigin);
    if (!id || id !== challenge.challengeId || relay.protocol !== 'https:' ||
        relay.origin !== expected.origin || relay.username || relay.password ||
        relay.pathname !== '/' || relay.search || relay.hash || url.hash ||
        [...url.searchParams.keys()].some(key => !['challenge_id', 'relay_origin'].includes(key)) ||
        url.searchParams.getAll('challenge_id').length !== 1 || url.searchParams.getAll('relay_origin').length !== 1) return null;
    return url.href;
  } catch { return null; }
}

function renderDiscovery(viewModel) {
  const discovery = viewModel.discovery ?? { actors: [], posts: [], boards: [] };
  const query = viewModel.route?.params?.query ?? '';
  const actors = (discovery.actors ?? []).map(actor => `<li><a href="#/profiles/${encodeURIComponent(actor.did)}">${escapeHtml(actor.display_name || actor.displayName || actor.handle || shortIdentity(actor.did))}</a></li>`).join('');
  const boards = (discovery.boards ?? []).map(board => `<li><a href="#/boards/${encodeURIComponent(board.slug || board.id)}">${escapeHtml(board.title || board.name || board.id)}</a></li>`).join('');
  const posts = (discovery.posts ?? []).map(post => {
    const payload = typeof post.payload === 'object' && post.payload ? post.payload : {};
    const board = post.board_id || payload.boardId;
    const thread = post.thread_id || payload.threadId || (post.entity_type === 'thread' ? post.entity_id : null);
    const href = board && thread ? `#/boards/${encodeURIComponent(board)}/threads/${encodeURIComponent(thread)}` : `#/content/${encodeURIComponent(post.entity_type)}/${encodeURIComponent(post.entity_id)}`;
    return `<li><a href="${escapeAttribute(href)}">${escapeHtml(payload.title || payload.body || post.title || post.content || t('common.threadFallback'))}</a></li>`;
  }).join('');
  return `<section class="cols"><section class="feed discovery-page"><h1>${escapeHtml(t('home.discover'))}</h1>
    <form data-public-search role="search"><label>${escapeHtml(t('common.searchAria'))}<input name="q" type="search" maxlength="200" value="${escapeAttribute(query)}" /></label><button type="submit">${escapeHtml(t('discover.search'))}</button></form>
    <p>${escapeHtml(t('discover.publicOnly'))}</p>
    ${discovery.unavailable ? `<p role="status">${escapeHtml(t('discover.unavailable'))}</p>` : ''}
    ${[['discover.people',actors],['common.boards',boards],['discover.posts',posts]].map(([title,items]) => `<section><h2>${escapeHtml(t(title))}</h2>${items ? `<ul>${items}</ul>` : `<p>${escapeHtml(t('discover.empty'))}</p>`}</section>`).join('')}
    </section></section>`;
}

function renderStandaloneContent(viewModel) {
  const item = viewModel.content;
  const retry = `<button type="button" class="secondary-action" data-action="retry-current-page">${escapeHtml(t('content.retry'))}</button>`;
  if (!item) return `<section class="feed standalone-content"><h1>${escapeHtml(t('discover.posts'))}</h1>${renderError(viewModel.error)}${retry}</section>`;
  const payload = item.payload ?? {};
  const href = `#/content/${encodeURIComponent(item.entity_type)}/${encodeURIComponent(item.entity_id)}`;
  return `<section class="feed standalone-content"><article class="standalone-content-card"><a href="#/profiles/${encodeURIComponent(item.author_did)}">${escapeHtml(item.author_display_name || item.author_handle || shortIdentity(item.author_did))}</a>${item.sig_verified === true ? renderPkPill(t('thread.signedPk')) : ''}<h1>${escapeHtml(payload.title || item.entity_type)}</h1><p style="white-space:pre-wrap">${escapeHtml(payload.body || payload.content || '')}</p><a href="${escapeAttribute(href)}">${icon('link', 'icon')} ${escapeHtml(t('content.permalink'))}</a></article><section aria-label="${escapeAttribute(t('common.reply'))}"><h2>${escapeHtml(t('common.reply'))}</h2>${viewModel.error ? renderError(viewModel.error) + retry : ''}${(viewModel.contentReplies ?? []).map(reply => `<article class="standalone-content-card"><a href="#/profiles/${encodeURIComponent(reply.author_did)}">${escapeHtml(reply.author_display_name || reply.author_handle || shortIdentity(reply.author_did))}</a><p style="white-space:pre-wrap">${escapeHtml(reply.payload?.content || reply.payload?.body || '')}</p></article>`).join('')}</section></section>`;
}
