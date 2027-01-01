// I3/I4 visual tokens. Change this file when restyling server-rendered share cards.
// Redesign Step 2 (I4): Direction B structure + Direction C color (青松釉綠). Light is the default output.
// Same export shape as the current file; only values change (plus no new keys), so og_image.mjs needs no code change.
// Dark values are listed in comments for design reference only; OG output stays light by default.
export const OG_THEME = Object.freeze({
  width: 1200,
  height: 630,
  fontFamily: 'Noto Sans TC',
  colors: Object.freeze({
    background: '#F4F5F2', // --elix-bg        (dark ref #131715)
    surface: '#FFFFFF',    // --elix-surface   (dark ref #1C221F)
    border: '#D6DDD8',     // --elix-border    (dark ref #303A35)
    text: '#181D1B',       // --elix-text      (dark ref #EFF3F0)
    muted: '#525D58',      // --elix-text-muted (dark ref #A4B0AA)
    accent: '#1D5E4E',     // --elix-primary   (dark ref #6BC7AE)
    chip: '#EAECE7',       // --elix-soft      (dark ref #252D29)
    tile: '#EAECE7',       // --elix-soft      (dark ref #252D29)
    divider: '#D6DDD8',    // --elix-border    (dark ref #303A35)
  }),
});
