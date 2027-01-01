// Development server loads the original ES module. The production build
// replaces this loader with a versioned, content-hashed chunk.
export async function loadReportDialog(attempt = 0) {
  if (!attempt) return import('./report_dialog.mjs');
  const url = new URL('./report_dialog.mjs', import.meta.url);
  url.searchParams.set('retry', Date.now().toString(36) + '-' + attempt);
  return import(url.href);
}
