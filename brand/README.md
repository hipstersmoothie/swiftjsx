# gadg.at brand

The mark is the **grid**: three gadgets (teal, yellow, purple) and a fourth being made (dotted, with
the sparkle), on pink. Colors and the hard ink outlines and shadows are the site's
(`site/public/index.html`); the type is Fredoka (SIL OFL 1.1), here as `fredoka.css`, the same
inlined face as the site.

- `node brand/build.mjs` renders `out/`: `logo-mark.svg`/`.png` (the app icon, square 1024),
  `logo-lockup.png` (mark + wordmark, transparent) and `logo-lockup-on-cream.png`, `avatar.png`
  and `banner.png` (Bluesky's 1:1 and 3:1). Rendering uses headless Chrome (`render.mjs`).
- `node brand/concepts.mjs` renders the four directions considered (A sparkle, B grid, C the g,
  D a gadget character) into `out/concepts.png`. B was picked on 2026-12-15.
- `GADGAT_APP_PASSWORD=… node brand/set-profile.mjs` sets @gadg.at's display name, description,
  avatar and banner.
- The app icon (`Apps/Host/Host/Assets.xcassets/AppIcon.appiconset/AppIcon.png`) is
  `out/logo-mark.png` flattened:
  `magick brand/out/logo-mark.png -background "#FF5C8A" -alpha remove -alpha off -strip PNG24:…/AppIcon.png`.
