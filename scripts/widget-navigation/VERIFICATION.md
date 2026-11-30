# Synthetic navigation verification

Local macOS GUI run completed on 2026-12-01 (Europe/Rome).
The disposable fixture used the unique app ID
`org.example.ups.navigation20261130n1.synthetic` and matching `.synthetic.widget`
extension ID. It was an isolated copy of the previously built synthetic fixture,
with rewritten bundle IDs and an ad-hoc signature, staged in the user's
Applications folder so Launch Services could resolve its default URL scheme.
No installed production app was modified by this check.

Observed runner output, exit code 0:

```text
PASS synthetic fixture identity: app ID, URL scheme, executable, and widget extension match
PASS negative identity rejection: public/release-style bundle ID against fixture
PASS negative identity rejection: different synthetic bundle ID against fixture
PASS negative identity rejection: wrong app path
PASS cold URL launch: one synthetic details window became frontmost
PASS warm URL: same process and window, active/frontmost, no duplicate
PASS negative URL cases: wrong path and action query left the existing fixture window unchanged
PASS zero windows: AX close left the fixture process running with no visible window
PASS zero-window reopen: same process restored one frontmost details window
PASS: widget navigation fixture checks completed; owned process quit normally
```

The cold/warm/reopen events used default URL routing, without an app override.
Window counts and closure used existing Accessibility permission; on-screen
window IDs and foreground process identity were independently observed through
macOS APIs. Four deterministic runner safety tests also passed.

After the run, NSWorkspace reported zero processes for this unique fixture and
the previous synthetic fixture. Only the unique disposable copy was explicitly
unregistered and removed. The previous synthetic instance was normally quit
after matching its exact PID, start time, executable path, and test arguments.

Limits: this is a synthetic GUI smoke check on an existing fixture build, not a
fresh-build reproducibility receipt or a physical click on an installed desktop
widget. No UPS device compatibility, live telemetry, distribution signing, or
release behavior is qualified. Invalid URLs were checked with an existing
window. An exploratory direct AppleEvent with zero windows showed SwiftUI can
create a scene before the application URL guard; absence of that framework
behavior is not claimed or required by this runner.
