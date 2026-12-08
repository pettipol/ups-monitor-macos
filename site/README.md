# Public website

Buildless bilingual static site. Serve this directory as the site root (for example with `python3 -m http.server 8080 --directory site`). English is at `/`, Italian at `/it/`. Relative asset paths support GitHub Pages project hosting.

The GitHub Pages workflow checks links in both languages and publishes the two HTML pages and their assets when changes land on main. To run the same link checks locally, use `python3 scripts/check-site.py` from the repository root.

Images are copied from the repository's synthetic public gallery in `docs/images/`. They show fixture values, never hardware measurements; the widget image is an offscreen render. This site update is intended for promotion only after preview.6 publication and recipient verification. Its app link targets the notarized Apple-silicon DMG and its direct `.sha256` sidecar; source links target the separate `0.1.0-preview.6` source archive and checksum. Manual and qualification links target `main` and can evolve independently. H17 observations remain limited to two preview.3 sessions showing clean Stop; preview.6 failure-state behavior is simulated, not hardware-verified. Preserve the MIT project license notice and the separate licenses of upstream dependencies.
