# Synthetic widget navigation check

This macOS-only probe checks that the small/medium widget's details URL opens
the single details window, reuses it on a warm link, rejects unrelated URL
shapes, and can reopen it after its last window closes. It does not rebuild or
modify the app bundle. It requires Xcode command-line tools and Python 3.
Accessibility permission enables the additional close-last-window/reopen check.

The probe accepts only an app whose bundle ID ends in `.synthetic`, whose app
and embedded WidgetKit extension both have `UPSWidgetFixtureMode=YES`, and whose
registered URL scheme matches the app bundle ID. A public/release bundle is
rejected before launch. The runner also self-checks a release-ID mismatch and a
wrong app path; both must be rejected before it starts the valid fixture.

## Build a disposable fixture (optional)

If no suitable fixture bundle exists, make an isolated copy of the Swift sources
and project file under the temporary directory, then build it there. The helper
sets distinct bundle IDs for the app (`.synthetic`) and its widget
(`.synthetic.widget`); do not pass a global `PRODUCT_BUNDLE_IDENTIFIER` override,
because Xcode applies it to both targets and the result is rejected by the
probe. Neither the checkout nor a distribution candidate is changed:

```sh
DERIVED_DATA="${TMPDIR%/}/ups-monitor-widget-navigation"
FIXTURE_SOURCE="${TMPDIR%/}/ups-monitor-widget-navigation-source"
python3 scripts/widget-navigation/prepare_fixture_project.py \
  --source-root "$PWD" \
  --output-root "$FIXTURE_SOURCE" \
  --bundle-id org.example.ups.synthetic
xcodebuild -project "$FIXTURE_SOURCE/UPSMonitor.xcodeproj" \
  -scheme UPSMonitor \
  -configuration SharedRelease \
  -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath "$DERIVED_DATA" \
  CODE_SIGNING_ALLOWED=YES \
  CODE_SIGNING_REQUIRED=YES \
  CODE_SIGN_IDENTITY=- \
  CODE_SIGN_STYLE=Manual \
  CODE_SIGN_ENTITLEMENTS= \
  UPS_APP_GROUP_ID=group.org.example.ups.synthetic \
  UPS_WIDGET_FIXTURE_MODE=YES \
  REGISTER_APP_WITH_LAUNCH_SERVICES=NO \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES \
  build
```

The resulting app is normally at
`$DERIVED_DATA/Build/Products/SharedRelease/UPS Monitor.app`. Its app and widget
bundle IDs end in `.synthetic` and `.synthetic.widget`, respectively. Xcode
applies an ad-hoc signature to this disposable fixture; no signing identity,
profile, or distribution certificate is used. Do not copy the fixture over a
release or installed app.

For default URL routing, macOS may not discover a bundle inside a private
temporary directory. Build with a fresh, unique synthetic bundle ID, then copy
that fixture to a new, clearly named app in the user's Applications folder
before running. Never replace an existing bundle. The runner registers only
the selected fixture if needed and refuses any conflicting default handler.
After the run, unregister and remove only that disposable copy; retain the
temporary build separately if evidence is needed.

## Run

If you want the close-last-window/reopen check, grant Accessibility permission
to the command-line environment in System Settings before the run. The script
does not request or change that permission. Pass the exact fixture app path and
the bundle ID supplied at build time:

```sh
python3 scripts/widget-navigation/run_navigation.py \
  --app "$DERIVED_DATA/Build/Products/SharedRelease/UPS Monitor.app" \
  --bundle-id org.example.ups.synthetic
```

The runner refuses to start if any process with the fixture bundle ID is
already running. It launches the selected app with `--synthetic-preview` and a
per-run ownership token, then sends the matching URL through Launch Services.
It closes only that process's window through Accessibility when that permission
is available. At cleanup it requests a normal app quit only if the PID, app
path, bundle ID, and ownership token still match this run. It never uses a
forced kill or terminates another process. If ownership cannot be proved,
cleanup fails with an explicit message.

Cold, warm, and reopen links use `open URL` with the verified default handler,
without an explicit `-a` app override. Invalid URLs are delivered directly to
the existing fixture PID by AppleEvent while its details window is open.
Those checks prove that the window and synthetic mode stay unchanged; they do
not prove that SwiftUI avoids creating a scene for an invalid URL when no
window exists. SwiftUI can create that scene before `onOpenURL` rejects it.
Cleanup validates process identity independently of Accessibility, so a failed
AX observation cannot itself prevent the owned app from quitting.

Checks have finite waits (default 12 seconds, configurable from 2 to 30). Exit
codes are `0` for PASS, `1` for FAIL, and `3` for SKIP. An existing fixture
process, a wrong/release bundle, or an unverifiable fixture identity results in
a skip before app launch. A failing window observation is reported as FAIL.
Invalid URL cases are sent only to the running synthetic fixture and must leave
the same single on-screen window in place. If Accessibility permission is
unavailable, cold/warm links and invalid URL behavior are checked by on-screen
window IDs and process activation; closing the last window and reopening it is
explicitly skipped, and the overall result is `SKIP` after the fixture quits.
If Launch Services cannot resolve the fixture's URL scheme to the exact bundle,
the run also reports `SKIP` before launch. The runner never changes privacy or
accessibility settings; AX-only assertions remain unverified without existing
permission.

This is a local GUI smoke check, not a WidgetKit installation test: it sends the
same URL configured by `widgetURL(_:)` and observes the app's response. It does
not test UPS hardware, live telemetry, app signing, or distribution behavior.
It also does not exercise a physical click on an installed desktop widget.

Deterministic runner checks (no GUI or process launch):

```sh
python3 -B -m unittest discover -s scripts/widget-navigation -p 'test_*.py'
```
