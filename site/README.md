# Public website

Buildless bilingual static site. Serve this directory as the site root (for example with `python3 -m http.server 8080 --directory site`). English is at `/`, Italian at `/it/`. Relative asset paths support GitHub Pages project hosting.

The GitHub Pages workflow checks links in both languages and publishes the two HTML pages and their assets when changes land on main. To run the same link checks locally, use `python3 scripts/check-site.py` from the repository root.

Images are copied from the repository's synthetic public gallery in `docs/images/`. They show fixture values, never hardware measurements; the widget image is an offscreen render. Update both language pages and their evidence links when changing product claims. Version-specific source links target `0.1.0-preview.4`; manual and qualification links target `main` and can evolve independently.
