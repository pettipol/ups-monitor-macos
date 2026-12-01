# Product QA: GUI, widget and backend

## Scope and evidence

Independent source review and synthetic offline checks on 2026-11-30 against
the preview.4 interface, before the subsequent widget navigation and presentation
changes. The results describe the tested development checkout. The signed
distribution has a separate recipient-side acceptance check. All readings here
used fixtures.

## What clicking the widget can and cannot do

The widget is a static small/medium snapshot (`Widget/UPSMonitorWidget.swift`).
It has no buttons, source selector, manual refresh action, custom `widgetURL`,
or explicit application deep-link handler. A click relies on macOS's default
activation of the containing app. Reopening its details window after closing
all windows, foreground focus, and source-specific navigation are **not
verified** by these tests. This is a concrete UX acceptance gap if clicking the
widget is expected to open a particular details view reliably.

The reliable explicit source path is the menu-bar popover's **Open details**
action, which calls `openWindow(id: "details")` and activates the application
(`App/UPSMonitorApp.swift`). The application provides a details WindowGroup and
a menu-bar extra; the widget is not itself a compact interactive dashboard.

The **Widget status** command opens a separate status sheet. Its refresh button
queries WidgetKit configuration counts for small/medium/other sizes. **No
widgets added** means no matching configured widget was reported. A positive
count does not prove correct rendering or shared-data access: the sheet
deliberately labels both **Not verified**. It does not install a widget or
replace a broken one.

## Apparently missing readings and controls

| Scenario | Expected behavior | Acceptance evidence |
| --- | --- | --- |
| Small widget | Charge, state and capture age; no six-metric grid or energy summary | `UPSWidgetView.smallContent`; widget presentation tests |
| Medium widget | Runtime, load, W, input/output V and VA; energy summary when available | `mediumMetricIDs`; widget formatter tests |
| Apple omits a metric | **Not reported**, rather than a synthetic zero or inferred W from VA | monitor formatter and widget zero/missing/provenance tests |
| App is live but widget is stale | Widget is the last published capture; WidgetKit scheduling is independent of foreground polling | publisher throttle and timeline tests |
| Stop or failed acquisition | Preserve last capture with explicit stale/stopped/failed state | widget-host and presentation tests |
| History recording is off | Widget sharing still works; historical catalog is independent | `WidgetHostIntegrationTests` |
| Only one UPS is present | Details source picker is absent | `UPSDetailsView`, source count guard |
| Managed selected | Remain idle until **Start session**; no implicit Apple fallback | `ManagedOperationalGUIFlowTests` |
| Missing bundled runtime | Fail closed with an availability message | same GUI-flow tests |
| Stop/quit or unresolved ownership | Prevent overlapping replacement sessions | backend-switch and managed GUI-flow tests |

Measurements request widget reload at most once per 300 seconds; selected
state changes may request reload after 30 seconds. Lifecycle transitions have
exceptions. These are reload requests, not guaranteed desktop update times.
The provider schedules entries using the same captured payload and asks for a
new timeline after 900 seconds. Scheduled age changes do not acquire a new
sample. With a short freshness threshold, a correctly running widget can
therefore show **Stale capture** while the app continues to acquire readings.

The main details pane scrolls. Battery, input, output, UPS, energy, history and
export controls can lie below the initial viewport. History and energy exports
have eligibility conditions; absence of a button is not proof of data loss.
The archive button, alert bell and history clock are separate controls.

## Checks performed

The focused current-source incremental build and test command passed using
`swift test --disable-sandbox --scratch-path <existing-cache>` and a filter for
`UPSMonitorUITests`, `UPSWidgetUITests`, `UPSWidgetDataTests`,
`UPSWidgetBridgeTests`, `WidgetHostIntegrationTests`, `WidgetInstallationTests`,
`BackendSwitchTests`, `ManagedOperationalGUIFlowTests` and `HistoryBrowserTests`.
Module caches were redirected to temporary directories. This tests view
construction, presentation contracts and injected model flows; it does not
exercise mouse clicks, actual SwiftUI sheets, VoiceOver or WindowServer.
The run reported 50 XCTest cases and 51 Swift Testing tests, with no failures.

The current-source `ups-render-probe` build passed. After a failed first output
location, an explicitly authorized native offscreen run succeeded using an
owned existing parent directory. It rendered 18 synthetic PNGs, all present in
its manifest. Representative compact energy, long-name, extreme-energy and
small stale images were inspected: the text preserves units, provenance,
capture age and stale state; long titles truncate. The small charge-progress
view shows ImageRenderer's yellow blocked-control placeholder, an already
documented renderer limitation, not evidence of installed widget failure.
The manifest SHA-256 is
`a16d97f6c77cc4945df580c5363ad6b9eebfd6df00dcba2fc4ddcdace18e2b13`.
This verifies offscreen component rendering; desktop WidgetKit interaction and
actual family dimensions remain outside the evidence.

An initial broad `--skip-build` run reused older binaries and was red. It
reported an operational energy assertion after quit, an executable setuid-mode
boundary assertion, and six client fixture compiler failures caused by denied
temporary-file creation. Those results cannot be promoted to current-source
regressions without rebuilding and repeating the affected subsets. A separate
current-source follow-up produced the following results:

- Operational application and energy tests passed after rebuilding; the
  earlier quit/energy failure did not reproduce against current source.
- NUT semantic decoding and coordinator/read-wrapper checks passed except the
  executable-mode fixture case described below.
- The six NUT client fixture compiler failures remained blocked: the test
  launches clang with a minimal environment that omits `TMPDIR`, so setting
  the parent shell's `TMPDIR` cannot repair the denied compiler temporary-file
  creation. This is a test-harness portability gap in this restricted runtime,
  not demonstrated client behavior failure.
- The setuid executable rejection test remained red at
  `NUTSnapshotReaderTests.swift:102`. An independent temporary-file probe
  requested mode `04700` but read back `0700`. The environment strips the mode
  bit that the test expects to exercise. Production validation rejects the
  relevant special/write bits with `(st_mode & 06022) == 0`; this run cannot
  establish the setuid branch dynamically.
- The real-time continuity simulation was skipped because its explicit
  `UPS_CONTINUITY_SIM_ROOT` opt-in was absent. Its existence does not count as a
  completed long-duration run here.

Those outcomes describe the restricted first pass. An authorized native
follow-up then exercised the same offline synthetic code outside that sandbox.
Python protocol/capture/publication/framing/pacing/stream/app-controlled tests
passed 100 cases. Managed entrypoints, observation receipt and bounded-process
observation tests passed another 48 cases. Diagnostic replay modules requiring
explicit pinned native binaries are not standalone discovery tests; erroneous
discovery invocations were discarded and are not counted as product failures
or passes.

The authenticated cooperative-Stop source stage was also replayed through its
dedicated test CLI: seven additional native fake-HID cases passed. The fixture
checks its linked libraries and rejects hardware/network imports; these are
synthetic protocol and cleanup tests, not UPS device tests. Total backend
Python/native replay coverage from these three completed runs: 155 cases.

### Full Swift follow-up on the native Mac

The entire current-source suite was built and run with explicit authorization
outside the restricted sandbox, reusing its existing build cache and enabling
`UPS_CONTINUITY_SIM_ROOT` in an owned temporary directory. Exit status: **0**.
XCTest enumerated 309 cases, with two explicitly skipped optional interop cases
and no failures. Swift Testing passed another 159 tests. Thus 466 Swift tests
passed and two remained skipped. The real-time synthetic continuity test ran
for **97.037 seconds** and passed, including a sample after the 90-second
threshold, read-failure stale retention and normal Stop publication.

The six NUT client fixture tests and executable-mode boundary test all passed
in this native run. Their restricted first-pass failures therefore do not
demonstrate product regressions. The operational application/energy tests also
passed. No new code defect was reproduced in these offline runs.

The two remaining skips are `UPSCInteropTests`: they require an explicitly
qualified completion-hardened client fixture and all three
`UPS_TEST_UPSC`, `UPS_TEST_UPSC_SHA256`, `UPS_TEST_PYTHON` inputs. No matching
qualified fixture was found in the inspected existing temporary builds; an
arbitrary installed executable was not substituted. These skips leave that
specific native-client/synthetic-server interoperability path unverified in
this run. They do not affect the completed injected/client-helper tests.

## Remaining interactive acceptance

Use the exact intended signed candidate and a synthetic feed to verify:

1. Close the details window, click small and medium widgets, and record whether
   the expected window opens and receives focus; repeat while the app runs and
   after a normal quit.
2. Compare the selected source and capture timestamp between app and widget;
   wait through a widget reload budget and inspect stale labeling.
3. Resize the details window, scroll to energy/history/export controls, use
   keyboard focus and test long names and large text.
4. Open **Widget status**, refresh and close/reopen the sheet; compare reported
   configuration counts with the actual desktop widgets.
5. In a separately authorized hardware session, verify real acquisition and
   cleanup. Synthetic test success alone does not establish compatibility.

No product changes or redundant tests were added for interaction behavior that
requires the installed WidgetKit/app lifecycle to establish an honest result.

## Next GUI revision: independent native navigation check

This separate check covers a subsequently rebuilt synthetic application, not
the previously signed preview.4 candidate. The revised app uses one details
`Window`, an application-specific URL scheme, and an identified native window
for activation. The widget attaches the corresponding details URL.

The fixture's mode was explicitly `YES` and each cold launch received
`--synthetic-preview`. Its tested executable SHA-256 was
`f700ea6faf22289c9397fd8c6aabc3c9c2254d36423826f1baaca662e471d9f8`.
The test targeted its exact bundle ID and application path. AX queries/actions
were limited to that application; the frontmost check recorded only whether
the fixture was frontmost. No real monitor application was closed or changed.

| Native scenario | Observed result |
| --- | --- |
| URL opens details | One details window |
| Repeat URL with details open | One window; no duplicate |
| Close details through its AX close button | Zero AX windows; after 0.6 seconds zero on-screen application windows |
| URL while process remains open with zero windows | One details window reopened |
| Normal fixture quit, verify process absent, cold URL launch | A new process with one details window |
| Existing visible fixture is in background | Same process and window ID became active/frontmost after URL |

The URL was delivered through Launch Services to the exact fixture application.
This exercises the actual native app/window lifecycle but does not constitute
clicking an installed WidgetKit desktop tile. That final integration remains
open. The test did not force foreground activation itself.

The application acquired focus after each tested URL. Repeated observations
over two seconds also showed subsequent loss of foreground status in some
runs; the cause was not established. Therefore the evidence supports focus
acquisition, not uninterrupted focus retention. An early test incorrectly
treated disappearance of AX windows as proof of process exit; it was corrected
to wait for absence from `NSRunningApplication` before cold-launch checks.

The new **App monitoring status** accessibility label was present. Its full
value was not exposed through the three standard AX attributes inspected in
this run, so spoken/value accessibility is not claimed. A source-review concern
was also sent to the author: synthetic preview uses a synthetic NUT snapshot
while its model backend remains Apple, so an unconditional Apple status row
would misdescribe that preview. Later author edits require a fresh receipt.

### Final status-row correction and smoke check

The author corrected both findings: the row now uses the synthetic mode title
in previews and exposes the complete source/state/session message as one
accessibility label. A fresh synthetic launch of the subsequent executable
with SHA-256
`0e1f911fb07ff1174dd1de268229834374ed0e4c145200525882e6d518771d8c`
exposed this exact native AX label:

> App status: Synthetic preview · Current · Managed session inactive

A screenshot restricted to that fixture's window was captured and visually
checked. The status row is visible, complete and consistent with the preview
banner. This final smoke therefore closes the two status-row findings. It does
not establish VoiceOver pronunciation, normal Apple hardware acquisition, or
the installed desktop widget click path. The fixture was terminated normally
after the check.

The Apple-basic widget patch was reviewed independently: its visible-field
filter preserves zero, invalid and degraded readings, omits only unavailable
Apple fields, leaves NUT's metric set intact, and phrases line state as a
captured observation. Its author owns the focused presentation tests and
rendering receipts; those later runs are not included in the earlier full-suite
counts above.

## Installed preview.5

The local Apple Development build 4 passed signature and runtime inventory checks after installation. The app opened in Apple mode. The production widget extension running from that installation rendered the new basic-data explanation on the desktop. The app reported a current Apple reading and an inactive Managed session. Opening the widget's URL in the installed app brought its existing details window to the foreground with the same PID. Acquisition stayed in Apple mode.

The pointer trial did not prove the normal click end to end. Another window covered the widget at the test point. Accessibility exposed window raise and context menu actions only. The installed widget rendering and the URL routing are two observed results. Reproducing the uncovered desktop click remains a separate check.

LaunchServices subsequently identified the installed build as the only handler for the widget's details URL. Opening that URL without specifying an application brought its existing details window to the front. The process, window count and inactive Managed session stayed the same. A separate hit test checked 25 interior points of the desktop widget. Other windows covered every point, so that check did not send a click.

The [synthetic navigation check](../scripts/widget-navigation/README.md) exercises default URL routing in a disposable app with distinct app and extension identifiers. Native observations covered a cold launch, reuse of the same visible window, reopening after all windows closed and a normal Quit. The [verification record](../scripts/widget-navigation/VERIFICATION.md) describes the fixture and the behavior of invalid URLs.

## Energy across a simulated night

The [continuity test](../Tests/UPSAppHostTests/OvernightEnergyContinuityTests.swift) supplies 5,761 synthetic observations at five-second intervals from 22:00 to 06:00 UTC. Input and UPS power are available for two hours before midnight and four hours after 02:00. Both channels record one interruption and six hours of coverage. The expected totals are 10,000 Wh for input and 4,200 Wh for UPS power. The test reads the UPS total and covered time back from the widget snapshot store and checks that a new session starts with zero covered time and no energy estimate.

Run `swift test --filter OvernightEnergyContinuityTests` to reproduce the accelerated calculation. Eight hours of physical acquisition, actual WidgetKit refresh timing and Mac sleep/wake behavior require separate observations.

## Managed capture outcomes in preview.6

The app and widget share the result of the managed session. Nine frozen operational app tests passed with simulated process receipts and readings. The suite exercised a spontaneous reader failure while collecting, failure during Stop, failure before launch, Quit, source reselection, restart and return to a healthy Apple session. Stored readings remained available at their original capture time after a terminal error. A transient polling error followed by clean shutdown produced **Stopped**.

Eleven widget bridge tests passed. A terminal failure requested a timeline reload after the shared store contained **Read failed**, including when the preceding transient failure had the same payload. A duplicate terminal event did not request another refresh. The next valid active reading requested a refresh immediately. WidgetKit schedules the actual desktop redraw.

Run `swift test --filter ManagedFrozenOperationalAppTests` and `swift test --filter UPSWidgetBridgeTests` for these checks. The [compatibility record](COMPATIBILITY.md) identifies the builds used in the physical SMC1500I trials.

## Mains transfers and wake recovery

[OperationalPowerTransferTests](../Tests/UPSAppHostTests/OperationalPowerTransferTests.swift) sends three synthetic operational samples through the reader, app model and widget snapshot store. The samples cover mains, battery and restored mains. The checks include an unavailable input voltage on battery, restored input voltage and the time of the last reading after Stop.

[WorkspaceSleepWakeRecoveryTests](../Tests/UPSAppHostTests/WorkspaceSleepWakeRecoveryTests.swift) delivers workspace sleep and wake notifications inside the test process and advances the model's clock by one hour. It checks that an Apple source selected from two sources survives the interruption, that the previous reading becomes stale, and that fresh readings resume. In Managed mode it counts launches of the synthetic helper and checks the app and widget data after wake.

On macOS, run `swift test --filter OperationalPowerTransferTests` and `swift test --filter WorkspaceSleepWakeRecoveryTests`. The tests use temporary storage and injected sources. Physical transfer timing, USB recovery after actual sleep and desktop WidgetKit refresh timing require observations on a Mac with a connected UPS.
