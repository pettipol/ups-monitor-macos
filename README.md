# UPS Monitor Mac

<p align="center">
  <img src="docs/images/project-mark.svg" alt="Original UPS Monitor Mac project mark; not the app icon" width="72" height="72">
</p>

<p align="center">
  <a href="https://github.com/pettipol/ups-monitor-macos/actions/workflows/ci.yml?query=branch%3Amain"><img src="https://github.com/pettipol/ups-monitor-macos/actions/workflows/ci.yml/badge.svg?branch=main" alt="Synthetic validation CI on main"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT license for original project code"></a>
  <a href="docs/COMPATIBILITY.md"><img src="https://img.shields.io/badge/macOS_target-14%2B-informational?logo=apple" alt="Declared macOS deployment target 14 and later"></a>
  <a href="https://github.com/pettipol/ups-monitor-macos/releases/tag/v0.1.0-preview.7"><img src="https://img.shields.io/badge/status-notarized_app_preview-orange.svg" alt="Notarized public app preview available"></a>
</p>

**A local-first, read-only UPS monitor for macOS.** It combines Apple power-source observations with an optional user-configured Network UPS Tools (NUT) client path, and presents available readings in a menu-bar app, details window, local history, and a WidgetKit extension.

**Public app preview · `0.1.0-preview.7` · build 6**

Download the notarized, stapled Apple-silicon disk image: [UPS-Monitor-0.1.0-preview.7-macOS-arm64.dmg](https://github.com/pettipol/ups-monitor-macos/releases/download/v0.1.0-preview.7/UPS-Monitor-0.1.0-preview.7-macOS-arm64.dmg). Verify its SHA-256 with the [checksum file published alongside the DMG](https://github.com/pettipol/ups-monitor-macos/releases/download/v0.1.0-preview.7/UPS-Monitor-0.1.0-preview.7-macOS-arm64.dmg.sha256) and see the [preview.7 release page](https://github.com/pettipol/ups-monitor-macos/releases/tag/v0.1.0-preview.7) for notes and assets. The previous public app was preview.6, build 5.

After opening the installed app, use the menu-bar icon → **Open details** and check **App status**. **Apple** identifies the native macOS power-source path; **Managed** is a separate reader that remains idle until you choose **Start operational session**. Advanced readings require that explicit Managed start. Preview.6 carries a terminal managed-reader failure through to the widget; the retained sample still belongs to its displayed capture time. The failure-state regression was simulated and was not tested on real hardware.


The app UI declares macOS 14+, while the bundled managed USB reader requires Apple silicon and macOS 27 or later. Intel execution is not qualified. The Apple power-source path reports only the values macOS supplies. Hardware evidence is bounded to one APC Smart-UPS C 1500 (SMC1500I) and the specific trials in the [compatibility record](docs/COMPATIBILITY.md); it is not broad compatibility or routine-use qualification. The app does not send electrical, power-off or shutdown commands. The optional NUT path sends protocol requests only to the server the user configures.

**Public source release · `0.1.0-preview.7`:** [archive](https://github.com/pettipol/ups-monitor-macos/releases/download/v0.1.0-preview.7/ups-monitor-macos-0.1.0-preview.7-source.tar.gz) · [SHA-256 file](https://github.com/pettipol/ups-monitor-macos/releases/download/v0.1.0-preview.7/ups-monitor-macos-0.1.0-preview.7-source.tar.gz.sha256) · [release notes](https://github.com/pettipol/ups-monitor-macos/releases/tag/v0.1.0-preview.7). The archive is for developers; it does not contain a built app or managed-reader runtime. Preview.7 adds opt-in Managed measurements to local history graphs and shows Apple battery voltage in an available medium-widget cell. History was checked with synthetic cases and offline replay of four real SMC1500I samples previously acquired on preview.6, including SQLite close/reopen, graphs and JSON/CSV export. This replay is not a new preview.7 USB session. See the [English user manual](docs/USER_MANUAL.md) and [manuale italiano](docs/MANUALE_UTENTE.md).

![Medium UPS widget with power, voltage and estimated energy, using synthetic data](docs/images/managed-energy-widget-synthetic.png)

## What It Measures

In the bounded H15 terminal trial, candidate E117 on an APC Smart-UPS C 1500
(SMC1500I) published eight fresh samples during 35 seconds of capture. After
Stop was requested while the reader was active, the reader exited with code 0
and released its resources. In the preceding H14 trial on E89, the reader
published eight fresh samples and exited with `guard_error` at Stop.

The advanced reader in the local development package requires Apple Silicon
and macOS 27 or later. An ordinary app launch uses Apple power sources. The
H15 result above applies only to its terminal candidate and bounded run.

The first-IO profile in the E122 package requests cancellation after
90 seconds of capture. A local build for continuous sessions can select
`FIRST_IO_RUNTIME=continuous` with the first-IO native profile. It uses the
same sample-progress and Stop checks and omits the diagnostic timer.
For the corresponding sources and build instructions,
start with the [E122 recipient addendum](docs/source-delivery/e122-first-io-2026-11-21/START_HERE.md)
and [packaging procedure](docs/REAL_PREVIEW_PACKAGE.md). The [E109 recipe](docs/source-delivery/e109-2026-11-20/START_HERE.md)
covers an earlier package. See also [compatibility](docs/COMPATIBILITY.md)
and [offline build inputs](docs/OFFLINE_DEVELOPER_KIT.md).

| Area | What the code provides | Evidence and boundary |
|---|---|---|
| Synthetic app interaction | E62 (2026-11-04): an earlier session showed two fixture samples, Stop and Quit. On 2026-11-28 a signed synthetic twin showed Start, 21 fixture samples during 100 seconds, Stop and Quit; a separate run quit while acquisition was active. | These are distinct synthetic app sessions, not device measurements. The later run supports this fixture-backed lifecycle only; it does not establish real UPS acquisition, full GUI/accessibility acceptance, menu-bar behavior, or installed-widget freshness. See [visual evidence](docs/SCREENSHOTS.md). |
| Apple power-source service | Sanitized UPS status, battery charge and battery voltage when reported | One qualitative native observation is recorded. It did not provide AC voltage or active watts; it is not device compatibility or sustained-read evidence. |
| NUT client path | Allowlisted decoding, bounded local client, and optional configured source | Synthetic loopback fixtures only. No live NUT server or UPS compatibility is claimed. This client path does not install or start a driver or server. |
| Managed USB collector | The preview.4 download bundles the read-only reader for the APC SMC1500I. | H16 exercised the continuous app and its desktop widget. H17 confirmed two Start/Stop cycles on preview.3 with the native reader used by preview.4. [Hardware results](docs/COMPATIBILITY.md#smc1500i-continuous-app-and-widget). |
| Archived observations | Explicit folder import with a separately supplied executable pin, original timestamps and per-field provenance | Always archived and unqualified, never sent to live monitoring, widgets, history, energy or alerts. Unsigned receipt consistency is not hardware authenticity. See the [archive contract](docs/NUT_APP_CONTRACT.md#explicit-archive-detail); native archive-sheet interaction remains unqualified. |
| Energy estimates | Integrates active-watt samples separately for input and UPS power, with covered time and gaps. | Preview.4 replay of two recorded sessions matched independent integration of the reader's watt observations. Accuracy against an external energy meter remains unmeasured. [Energy verification](docs/PRODUCT_QA.md). |
| Local history | Explicitly opt-in SQLite recording, bounded browsing and JSON/CSV export | Preview.7 adds Managed samples to the same local graphs. JSON preserves the explicit gap marker; CSV retains values, quality and provenance. Verification covered synthetic cases and offline replay of four real SMC1500I samples acquired on preview.6, including SQLite close/reopen, graphs and exports. This does not constitute a new preview.7 USB session or establish long-term retention on a user account. |
| Widget | The medium layout shows charge, estimated runtime, load, W, VA, battery voltage and input/output voltage when available. | In H16 the production-mode medium desktop widget displayed real measurements and successive capture times. After ten seconds it marked the previous capture stale. Ordinary reload requests are at least five minutes apart for an unchanged state. First publication, first session sample and Stop can request an immediate reload. WidgetKit chooses when to redraw. The preview.7 battery-voltage layout is synthetically rendered; see [visual examples](docs/SCREENSHOTS.md) and [widget signing and limits](docs/WIDGET_SIGNING.md). |
| Alerts | Optional, default-off session alerts for selected monitoring conditions | macOS authorization and actual banner presentation remain unqualified. Alerts are not shutdown protection. |

The native service observation excluded the Mac's internal battery from monitored sources. No USB interface was opened. Readings can be missing; missing is never represented as zero. Watts (`W`), volt-amperes (`VA`) and estimated watt-hours (`Wh`) are distinct quantities, with derived values, estimates and stale captures labelled. See the [compatibility matrix](docs/COMPATIBILITY.md) and [native observation](docs/NATIVE_BASELINE.md) for the evidence boundary.

**Read-only monitoring:** the app does not send electrical, power-off or shutdown commands, self-tests, calibration or buzzer operations. The optional NUT client sends protocol requests only to its configured server. The project does not install a driver or background service and requires no account, telemetry or cloud dependency. Do not disable existing macOS power-management services to use this project.

## Visuals

The existing screenshots below show the macOS app running its explicit **Synthetic preview**. Every value is fixture data: these are **not UPS measurements**. They show application windows, not an installed WidgetKit extension. The [visual evidence gallery](docs/SCREENSHOTS.md) also records the separate 2026-11-28 continuous synthetic twin run and its offscreen stopped-widget render.

<p align="center">
  <img src="docs/images/app-details-synthetic.jpg" alt="UPS Monitor synthetic preview showing battery and input details with fixture data, not a connected UPS" width="48%">
  <img src="docs/images/app-power-synthetic.jpg" alt="UPS Monitor synthetic preview showing output, W, VA and partial energy estimates from fixture data, not a connected UPS" width="48%">
</p>

The gallery also shows [an archived observation imported from a synthetic fixture](docs/SCREENSHOTS.md#archived-observation-import--synthetic-data), with its original times and unqualified-data labels.

**Medium widget layout with simulated readings.** The renderer uses the project's widget view and a synthetic fixture. Desktop refresh during a real hardware session has not been verified on preview.7.

![Medium widget layout with a synthetic-data banner, charge, runtime, load, power and voltages](docs/images/widget-medium-named-offscreen.png)

See the [gallery](docs/SCREENSHOTS.md) for provenance and the earlier [rendering checks](docs/RENDER_PROBE.md).

## Quickstart

For the public preview.7 app, use the [notarized arm64 DMG](https://github.com/pettipol/ups-monitor-macos/releases/download/v0.1.0-preview.7/UPS-Monitor-0.1.0-preview.7-macOS-arm64.dmg) and verify it with the [published DMG checksum](https://github.com/pettipol/ups-monitor-macos/releases/download/v0.1.0-preview.7/UPS-Monitor-0.1.0-preview.7-macOS-arm64.dmg.sha256). For preview.7 source, use the [source archive](https://github.com/pettipol/ups-monitor-macos/releases/download/v0.1.0-preview.7/ups-monitor-macos-0.1.0-preview.7-source.tar.gz)
and its [SHA-256 file](https://github.com/pettipol/ups-monitor-macos/releases/download/v0.1.0-preview.7/ups-monitor-macos-0.1.0-preview.7-source.tar.gz.sha256),
or choose an earlier version from the [prereleases](https://github.com/pettipol/ups-monitor-macos/releases).
Follow the [archive verification steps](docs/SOURCE_RELEASE.md). The attached
archive contains source, not an installable app, managed-reader runtime or NUT
driver. GitHub's automatically generated source ZIP/tar links are separate
artifacts and do not share that checksum.

The continuous synthetic twin's [app capture](docs/images/continuous-synthetic-app.png) and [stopped medium-widget render](docs/images/continuous-synthetic-widget-stopped.png) are shown in the [visual evidence record](docs/SCREENSHOTS.md#continuous-synthetic-twin-app-and-widget-2026-11-28). The latter is offscreen; it is not a desktop extension screenshot.

The local check on 2026-11-05 covered 723 Python tests across the main and separate reader suites, and 453 distinct Swift tests including the two optional NUT client cases on simulated localhost servers. Swift and Xcode Release builds passed. The Swift compilation resumed after the local process monitor interrupted the first attempt. See the [validation procedure and scope](docs/VALIDATION.md).

The hosted [CI run 44925373618](https://github.com/pettipol/ups-monitor-macos/actions/runs/44925373618) completed both jobs successfully on 2026-11-21 for tree `806bc3a949a012453559a33e53b681b8dbeb3b8a`. [PR #1](https://github.com/pettipol/ups-monitor-macos/pull/1) was a draft at that checkpoint. The run counted 739 Python tests (667 in the source/tests/ad-hoc-build job and 72 reader contracts) and 453 passing Swift test definitions (296 XCTest and 157 Swift Testing), with two optional `upsc` XCTest cases skipped. The app completed an ad-hoc build. This dated result covers that tree only: it does not cover later local changes, hardware, UI/widget behavior, continuity or release. See [CI status](docs/CI.md), the [validation scope](docs/VALIDATION.md) and the historical [2026-11-04 local baseline](docs/LOCAL_VALIDATION_2026-11-04.md).

Both hosted jobs also passed on 2026-11-22 for draft PR head
`9ce532810751737d429bf5088c258903f9c2c44f`, with tested tree
`297e66fdada7ad7c021284c7fdfc7902d8178c86`. Both jobs subsequently passed on
main for the published `0.1.0-preview.2` source. [November 22 run](https://github.com/pettipol/ups-monitor-macos/actions/runs/44967531283) · [preview.2 main run](https://github.com/pettipol/ups-monitor-macos/actions/runs/46442004415)

A separate complete synthetic package composition used a frozen 504-file source
tree (5,787,739 bytes) and completed 25 bounded commands in 57.314 seconds.
The static closure had 25 entries and nine external backend modules bound to
the E60 process-deadline source. Four signature verifications passed, with 25
notice files copied and checked. No product process was launched or UPS/hardware
accessed. These checks did not repeat the test suites or qualify runtime,
reproducibility, distribution or third-party redistribution. See the
[packaging result](docs/LOCAL_VALIDATION_2026-11-04.md#packaging-2026-11-04-e61)
and [build recipe](docs/FROZEN_BUILD_RECIPE.md).

The 2026-11-21 first-IO candidate completed a fresh offline native build and
local app/widget packaging with local signing. Static checks passed, including
a same-machine archive restore with four signature verifications. The helper was reused from
the previously checked candidate; the native reader was freshly built. The
product was not launched. Current UI, Stop behavior, continuity, independent
installation, byte-for-byte reproducibility and redistribution are not
qualified. See [validation](docs/VALIDATION.md) and
[distribution readiness](docs/DISTRIBUTION_READINESS.md).

```sh
git clone https://github.com/pettipol/ups-monitor-macos.git
cd ups-monitor-macos

# Synthetic parser/preflight checks, Swift/Python tests, and ad-hoc build checks.
bash scripts/check.sh
```

The script does not launch the app, widget, probe, or UPS driver. To build and open the app in its explicit synthetic preview:

```sh
xcodebuild -project UPSMonitor.xcodeproj -scheme UPSMonitor \
  -configuration Debug -derivedDataPath .build/app build
open '.build/app/Build/Products/Debug/UPS Monitor.app' --args --synthetic-preview
```

The synthetic preview uses fixture data and does not start live acquisition or history recording. The default local build has no App Group configured and is not a notarized distribution.

For the difference between this source build and the separately packaged local
app, see [Which app to open](docs/GUIDA_ITALIANA.md#quale-app-aprire). The E80
archive is a local development package, not a public release; it was restored
and signature-checked, but not launched in that packaging qualification.

## Optional Native Read

This is separate from the quickstart and the synthetic preview. After reviewing the [native baseline](docs/NATIVE_BASELINE.md), an explicit one-shot session probe can read the existing Apple power-source service:

```sh
swift run ups-probe --session
```

It emits sanitized JSON with opaque process-local source IDs. It does not open USB interfaces or start an UPS driver. This command is not a NUT test and does not qualify compatibility. The separate experimental [managed native profile](docs/MANAGED_NATIVE_RUNTIME.md) has one bounded collector observation, not daily-use qualification; its app path is developer-only and requires a reviewed, explicitly authorized hardware trial. The quickstart does not start that profile.

## Architecture

- `ApplePowerSource` reads the documented Apple service; `UPSRuntime` coordinates snapshots and adapts the optional NUT client path.
- `UPSModel` defines the shared typed snapshot, units, status, provenance and validation rules.
- `UPSMonitorUI` contains menu, details, energy and history presentation components; `UPSAppHost` connects those components to app state.
- `UPSEnergy` integrates eligible input and UPS active-watt samples in memory; `UPSHistory` provides opt-in local persistence and browsing.
- `UPSWidgetData`, `UPSWidgetBridge` and `UPSWidgetUI` publish and present the most recent capture. The [SMC1500I trial](docs/COMPATIBILITY.md#smc1500i-continuous-app-and-widget) covers one installed medium desktop widget.

## Project Status

The public app release is preview.7 build 6; preview.6 build 5 is the previous notarized app and the source of the documented short physical USB trial. Preview.7 adds Managed history graphs and Apple battery voltage in the medium widget. The new history path was checked with synthetic cases and offline replay of four real SMC1500I samples acquired on preview.6; this was not a new preview.7 USB session. The source archive is not an app binary. Hosted CI covers synthetic tests, release builds, plist checks and an ad-hoc signature check. The timed continuity simulation requires `UPS_CONTINUITY_SIM_ROOT` to point to a private writable directory and runs separately from the default CI. See the [CI record](docs/CI.md) for earlier runs, toolchain and skipped checks.

The [H16 trial](docs/COMPATIBILITY.md#smc1500i-continuous-app-and-widget) covers the signed local development app and its desktop widget. The preview.7 build 6 DMG is the current downloadable signed and notarized app; its compatibility scope remains limited to the evidence recorded in the compatibility matrix. The physical USB session documented there is on preview.6 build 5. See the [release checklist](docs/RELEASE_CHECKLIST.md).

## Documentation

Visit the [project website](https://pettipol.github.io/ups-monitor-macos/) or start with the [English user manual](docs/USER_MANUAL.md) and [manuale in italiano](docs/MANUALE_UTENTE.md). The manuals explain the difference between Apple and Managed readings, widget sizes and how to interpret a stale capture. [GUI and backend test results](docs/PRODUCT_QA.md).

| Topic | Document |
|---|---|
| Architecture and app host | [Architecture](docs/ARCHITECTURE.md) · [App host](docs/APP_HOST.md) |
| Data, privacy and security | [Privacy policy](PRIVACY.md) · [Security reporting](SECURITY.md) |
| Compatibility and observations | [Compatibility matrix](docs/COMPATIBILITY.md) · [Native baseline](docs/NATIVE_BASELINE.md) |
| NUT | [Feasibility and boundaries](docs/NUT_FEASIBILITY.md) · [Runtime](docs/NUT_RUNTIME.md) · [Client completion qualification](docs/NUT_CLIENT_COMPLETION.md) · [Experimental driver guards](docs/NUT_GUARDS.md) · [Open upstream issues](docs/NUT_UPSTREAM_STATUS.md) |
| App-controlled capture | [Control pipe and ownership](docs/APP_CONTROLLED_CAPTURE.md) · [Managed native 120-second candidate](docs/MANAGED_NATIVE_RUNTIME.md) |
| Offline NUT candidates | [Shared USB state](docs/NUT_ASYNC_STATE_CANDIDATE.md) · [Guarded IN observation budget](docs/NUT_GUARD_DEADLINE_CANDIDATE.md) · [Ownership retention](docs/NUT_OWNER_RETENTION_CANDIDATE.md) · [Protocol evidence](docs/NUT_PROTOCOL_EVIDENCE.md), not installed or hardware-qualified |
| History and energy | [History storage](docs/HISTORY.md) · [History browsing](docs/HISTORY_BROWSING.md) · [Energy tracker](docs/ENERGY_TRACKER.md) · [Energy UI](docs/ENERGY_UI.md) |
| Widget and alerts | [Widget signing and limits](docs/WIDGET_SIGNING.md) · [Alert policy](docs/ALERT_POLICY.md) · [Alert delivery](docs/ALERT_DELIVERY.md) |
| Build and release | [CI](docs/CI.md) · [Local validation](docs/VALIDATION.md) · [Versioning](docs/VERSIONING.md) · [Release checklist](docs/RELEASE_CHECKLIST.md) |
| Project and participation | [Presentation notes](docs/PROJECT_PRESENTATION.md) · [Screenshots and visual evidence](docs/SCREENSHOTS.md) · [Contributing](CONTRIBUTING.md) · [Third-party notices](THIRD_PARTY_NOTICES.md) · [Changelog](CHANGELOG.md) |
| Italiano | [Guida italiana](docs/GUIDA_ITALIANA.md) |

## License

Original project code is MIT-licensed; third-party components retain their own terms. The preview.7 source archive contains project sources only: it does not include a built app, Managed reader or bundled companion runtime. The notarized app DMG is a separate binary distribution; it includes the Managed USB reader and its companion runtime, including NUT-derived GPL components with their upstream notices. See [LICENSE](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md) before reuse or redistribution.

The advanced backend remains experimental. See the [SMC1500I hardware trial](docs/COMPATIBILITY.md#smc1500i-continuous-app-and-widget)
and the [earlier offline replay qualification](docs/CONTINUOUS_OFFLINE_QUALIFICATION.md).
