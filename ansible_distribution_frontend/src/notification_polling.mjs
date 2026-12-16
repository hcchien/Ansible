export const DEFAULT_NOTIFICATION_POLL_INTERVAL_MS = 5 * 60 * 1000;

export function normalizeNotificationPollInterval(value) {
  const interval = Number(value);
  return Number.isFinite(interval) && interval >= 10000 && interval <= 86400000
    ? Math.round(interval) : DEFAULT_NOTIFICATION_POLL_INTERVAL_MS;
}

// Independent of routing/rendering. First automatic refresh is one interval
// after start; explicit notification-page visits can still refresh immediately.
export function createNotificationPoller({refresh, intervalMs, timers = globalThis}) {
  let timer = null;
  let busy = false;
  let active = false;
  async function tick() {
    if (!active || busy) return;
    busy = true;
    try { await refresh(); } catch { /* Retry on the next scheduled tick. */ }
    finally { busy = false; }
  }
  return {
    start() {
      if (active || typeof timers?.setInterval !== 'function') return;
      active = true;
      timer = timers.setInterval(tick, normalizeNotificationPollInterval(intervalMs));
    },
    stop() {
      active = false;
      if (timer !== null) timers.clearInterval(timer);
      timer = null;
    },
  };
}
