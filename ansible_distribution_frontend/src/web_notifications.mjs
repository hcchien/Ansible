const STORAGE_PREFIX = 'elix.notifications.read.v1';

export function projectWebReplyNotifications({ feeds = [], subjectDids = [], readIds = [] }) {
  const localDids = new Set(
    subjectDids.map((did) => String(did ?? '').trim()).filter(Boolean),
  );
  if (localDids.size === 0) return [];

  const read = new Set(readIds);
  const threads = new Map();
  const posts = new Map();

  for (const feed of feeds) {
    for (const item of feed.items ?? []) {
      if (item?.op_type !== 'insert') continue;
      if (item.entity_type === 'thread') {
        threads.set(item.entity_id, item);
      } else if (item.entity_type === 'post') {
        posts.set(item.entity_id, item);
      }
    }
  }

  const notifications = [];
  for (const feed of feeds) {
    for (const item of feed.items ?? []) {
      if (item?.entity_type !== 'post' || item.op_type !== 'insert') continue;
      if (localDids.has(item.author_did)) continue;

      const payload = item.payload ?? {};
      const threadId = payload.threadId ?? payload.thread_id ?? item.thread_id ?? null;
      const parentPostId =
        payload.parentPostId ?? payload.parent_post_id ?? item.parent_post_id ?? null;
      const parent = parentPostId ? posts.get(parentPostId) : null;
      const thread = threadId ? threads.get(threadId) : null;
      const mentionDids = payload.mentionDids ?? payload.mention_dids ?? [];
      const mentioned = Array.isArray(mentionDids) &&
        mentionDids.slice(0, 10).some((did) => localDids.has(String(did ?? '').trim()));
      const participated = [...posts.values()].some((post) => {
        const ownPayload = post.payload ?? {};
        const ownThread = ownPayload.threadId ?? ownPayload.thread_id ?? post.thread_id;
        return ownThread === threadId && localDids.has(post.author_did) &&
          Date.parse(post.created_at) < Date.parse(item.created_at);
      });
      const type = mentioned
        ? 'mention'
        : parent && localDids.has(parent.author_did)
          ? 'reply_to_post'
          : ((thread && localDids.has(thread.author_did)) || participated)
            ? 'reply_to_thread'
            : null;
      if (!type || !threadId) continue;

      const id = `${type === 'mention' ? 'mention' : 'reply'}:${item.entity_id}`;
      notifications.push({
        id,
        type,
        actorDid: item.author_did ?? '',
        actorDisplayName:
          item.author_display_name ??
          item.authorDisplayName ??
          payload.author_display_name ??
          payload.authorDisplayName ??
          null,
        actorHandle: item.author_handle ?? payload.author_handle ?? null,
        boardId: item.board_id ?? feed.boardId ?? thread?.board_id ?? '',
        threadId,
        postId: item.entity_id,
        createdAt: item.created_at ?? null,
        isRead: read.has(id),
      });
    }
  }

  return notifications.sort(
    (left, right) => Date.parse(right.createdAt ?? 0) - Date.parse(left.createdAt ?? 0),
  );
}

export function createWebNotificationReadStore({ storage }) {
  function readIds(subjectDid) {
    try {
      const decoded = JSON.parse(storage.getItem(storageKey(subjectDid)) ?? '[]');
      return Array.isArray(decoded) ? decoded.filter((id) => typeof id === 'string') : [];
    } catch {
      return [];
    }
  }

  function markRead(subjectDid, notificationId) {
    const ids = new Set(readIds(subjectDid));
    ids.add(notificationId);
    write(subjectDid, [...ids]);
  }

  function markAllRead(subjectDid, notificationIds) {
    const ids = new Set(readIds(subjectDid));
    for (const id of notificationIds) ids.add(id);
    write(subjectDid, [...ids]);
  }

  function write(subjectDid, ids) {
    // A disabled or full browser store must not suppress incoming alerts.
    try { storage?.setItem(storageKey(subjectDid), JSON.stringify(ids)); }
    catch { /* read markers are best effort */ }
  }

  function migrateReadIds(subjectDid, sourceDids = []) {
    const merged = new Set();
    for (const did of sourceDids) {
      if (typeof did === 'string' && did !== subjectDid) {
        for (const id of readIds(did)) merged.add(id);
      }
    }
    for (const id of readIds(subjectDid)) merged.add(id);
    write(subjectDid, [...merged]);
    return readIds(subjectDid);
  }

  return { readIds, markRead, markAllRead, migrateReadIds };
}

function storageKey(subjectDid) {
  return `${STORAGE_PREFIX}.${encodeURIComponent(String(subjectDid ?? 'anonymous'))}`;
}
