# Versioning

`VERSION` is the canonical SemVer identifier for the source tree. Version
`0.1.0-preview.7` adds opt-in Managed history graphs. The notarized app and
the corresponding source archives are published under the same tag. The
[public installation check](https://github.com/pettipol/ups-monitor-macos/actions/runs/48076436442)
verified the DMG downloaded from that release.
Each downloadable build and its source archives are listed on
the [release page](https://github.com/pettipol/ups-monitor-macos/releases).

Apple requires `CFBundleShortVersionString` to contain three numeric
components ([bundle version documentation](https://developer.apple.com/documentation/bundleresources/information-property-list/cfbundleshortversionstring)),
so the app and widget keep `0.1.0` there. Their numeric build version is
`6` for preview.7, `5` for preview.6, `4` for preview.5 and `3` for preview.4. Both bundles also carry `UPSMonitorSemVer`, which preserves the complete
source version for tooling and future presentation. Run
`bash scripts/check-version.sh` to verify the SemVer, changelog heading, and
both bundles' version metadata agree. The main validation sequence runs this
check after its preflight and plist checks.

For a source-preview iteration, update `VERSION`, the matching changelog
heading and both `UPSMonitorSemVer` values together. Keep Apple bundle fields
numeric. A future distributable build needs its own acceptance decision,
release notes and incremented bundle build; this version file does not authorize
signing, notarization, tagging or publication of a binary.

The documented source-only archive workflow is in
[Source Release](SOURCE_RELEASE.md). It requires a reviewed full commit and a
generated checksum. Use the release's exact commit and attached checksum,
not a moving branch or a checksum inferred from this document.
