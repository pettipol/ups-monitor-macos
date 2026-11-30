# Website verification — 2026-11-30

## Visual review

Local Chromium headless through Playwright rendered English and Italian pages at 1440 × 1000 and 390 × 1000 CSS pixels. All four full-page captures were inspected. No horizontal overflow, clipped text, overlapping content or missing images were found. Mobile navigation wraps, cards and galleries stack, and primary actions become full-width. The screenshots retain their natural proportions. Product screenshot details become small on mobile, while their captions and surrounding explanations remain readable.

## Mechanical and interaction checks

All four browser cases had one h1, no empty links, every image loaded, and document width equal to viewport width. Keyboard Tab selected the skip link in both languages; FAQ disclosure opened correctly. A local HTML parser resolved all relative href/src targets and checked image alt attributes. Italian image alternatives were completed during this review. These checks are bounded checks, not a complete WCAG or assistive-technology qualification.

## Product claim review

- `Widget/UPSMonitorWidget.swift` supports only small and medium families, matching the site.
- `Sources/UPSWidgetUI/UPSWidgetView.swift` implements the small charge/state/capture view, six medium metrics (runtime, load, real power, input/output voltage and apparent power), optional energy/coverage, and stale/stopped capture labels.
- `Package.swift` and the Xcode project declare macOS 14 as the deployment target. Advanced reader requirements and bounded SMC1500I evidence follow `docs/COMPATIBILITY.md`; the site does not turn them into general compatibility.
- Every displayed product image is identified as synthetic, including the offscreen widget render. No installable public binary or exact widget refresh cadence is promised.

## Boundaries

This was a local static-site check. It did not launch the product, access a UPS, install a widget, register hosting or publish anything. Remote release/manual links and the deployed GitHub Pages routes require verification after publication. No website runtime dependencies were installed.
