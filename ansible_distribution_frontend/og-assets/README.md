# Server-only Open Graph assets

- NotoSansTC-Regular.otf and NotoSansTC-Bold.otf: unmodified Noto Sans TC
  fonts, licensed under SIL Open Font License 1.1. See OFL.txt.
  https://github.com/notofonts/noto-cjk
- LICENSE-resvg: Mozilla Public License 2.0 for @resvg/resvg-wasm 2.6.2.
  The production build copies the unmodified renderer and WASM into dist.
  Source: https://github.com/yisibl/resvg-js

To restyle share cards, edit ../src/og_theme.mjs and the SVG template in
../src/og_image.mjs. Keep font family names consistent with the bundled fonts.
Image URLs change automatically when the template or font files change.
