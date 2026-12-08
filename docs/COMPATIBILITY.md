# Compatibility and Qualification

This table separates observations, source settings and synthetic checks. It does
not promise support beyond the evidence recorded here.

| Area | Evidence | Status / limit |
|---|---|---|
| Public releases preview.4 app and preview.5 source | Preview.4 arm64 DMG SHA-256 `7653b139eda51c45d7203ba879fff6fb364ea8f73ce6f1583326bcfcb99a679a`. Preview.5 source archive and checksum are public release assets. | Preview.4's widget has no route to open Details. Preview.5 source adds the route; opening its URL was verified in the local development build. A normal click on an uncovered desktop widget remains unverified. The preview.5 source archive is not an app binary. These release facts add no UPS compatibility; hardware evidence remains limited to the specific SMC1500I trials below. |
| Preview.6 notarized DMG, brief SMC1500I session | Four valid samples; after normal Stop, the bundled reader exited and USB was released. See [brief preview.6 session](#preview6-notarized-dmg-short-smc1500i-session). | One short session on mains only. Battery operation and energy-meter accuracy were not tested. Managed history graphs are not available in build 5; Wh is a session estimate over covered time. |
| H17 managed app, preview.3 build 2 (2026-11-30) | Two normal-app Start/Stop sessions produced 10 and 6 valid samples. Both readers exited with code 0, released USB and closed both streams. The app quit. The medium desktop widget showed retained readings, estimated Wh, coverage and stale state. | Energy in this build used the app polling clock. Preview.4 corrects that calculation. The hardware trial was bounded to one SMC1500I and the two sessions described below. |
| H16 continuous app on SMC1500I (2026-11-30) | 722 consecutive samples over 3,603 seconds, zero missed slots. The signed app and its installed medium desktop widget displayed measurements. The widget subsequently showed **Stopped · stale · On line**. | The Stop request reached the reader. It released USB and exited with code 1 and `guard_error`. The app showed **Read failed** and quit normally. Clean Stop and routine operation remain open. [Details](#smc1500i-continuous-app-and-widget). |
| H15 bounded terminal trial, candidate E117, SMC1500I (2026-11-28) | Eight fresh samples were observed during 35 seconds of capture. Stop was requested while active and returned code 0; owned resources were released. | Terminal evidence for this candidate and run only. It does not demonstrate continuous monitoring, GUI or widget behavior, or a distributable binary. |
| Continuous synthetic twin app session (2026-11-28) | The signed twin app started a synthetic operational fixture, displayed 21 samples over 100 seconds, completed Stop and published `stopped` to the shared store. A separate second startup quit normally while acquisition was active. | Synthetic lifecycle evidence for this candidate only. It does not qualify the UPS, hardware reader, daily use, or the installed widget. The separately recorded H15 trial above was a bounded physical-device terminal run, not this continuous app session. See [screenshots](SCREENSHOTS.md#continuous-synthetic-twin-app-and-widget-2026-11-28). |
| H13 bounded terminal trial, SMC1500I (2026-11-06) | The E66 reader produced eight fresh samples, including charge, estimated runtime, load, input/output voltage and frequency, output current, battery voltage and temperature. The driver derived W and VA from load and nominal ratings. The captured fields had no energy counter. | Stop was requested while active about 35 seconds after the first fresh sample. The reader ended with `guard_error`. Its process and channels closed, ownership was released, the time fuse stayed idle, and macOS still detected the UPS. Normal Stop, sustained monitoring and desktop widget updates remain open. |
| Apple service, E84 source kit (2026-11-06) | The project's `ups-probe --session` reported one online UPS with battery charge and battery voltage. Runtime was unavailable. This uses the Apple reader and snapshot adapter that also supply the app's default mode. | One observation of the macOS power-source service. The probe does not publish to the widget. The E84 window was tested separately with simulated data. |
| E84 local app and widget package (2026-11-06) | A second export reproduced the 525-file source tar and its offline kit byte for byte. The signed app and widget were built from that snapshot. After extraction, four signatures and the contents, modes and link targets of the five components retained from E80 were verified. The extracted app finished launching in synthetic preview mode, displayed a main-sized window and quit normally. | This run observed window presence and the app lifecycle. Widget rendering, advanced hardware acquisition, installation from a download and operation on a second Mac remain separate checks. |
| E81 component mapping for E80 | The exact archived helper was inspected with authenticated PyInstaller readers. The inventory covers 157 PYZ names, 152 ZIP entries, nine project Python modules and their notice associations. The packaged libpython code/data matches the pinned PBS library. Sixteen declared extension initializers are defined in instruction-bearing sections, with their referenced notice texts present. | Static component and notice mapping. Compiled Python source-path associations are nominal. Applicable distribution terms and corresponding-source delivery remain a maintainer review. See [component inventory](FROZEN_PAYLOAD_COMPONENTS.md). |
| E66 bounded SMC1500I package | The helper completed a requested Stop after two samples with a synthetic producer. On 2026-11-06, H12 opened the signed E66 app and observed idle mode. The first UI lookup took 114.6 seconds. The operator chose Quit before Start and the app exited normally after 147.8 seconds. | H12 consumed its single launch. No advanced samples were acquired. Normal Stop on the SMC1500I and longer monitoring remain open. |
| E74 base app and E80 local package | The E74 base archive contains 83 members, nine backend modules, 25 runtime notice files and eight native notice files. E80 replaced only `RuntimeNotices/README.md` and `RuntimeNotices/manifest.json` from the final E79 delivery project archive; the other 23 runtime notice payloads were byte-identical and all eight native notices matched the E79 checksum inventory. The resulting E80 archive is `UPS-Monitor-0.1.0-preview.1-macOS-local.tar.gz` (SHA-256 `fa52c17c719127acb2d85aed6f3cc08f162094b8429e4332c827a32ba46a5eb6`). | The E80 archive was restored with `/usr/bin/tar -xzpf`; all 83 members retained byte, mode and link parity, and four signatures (outer app, widget, helper and producer) verified after extraction. This remains a local development package based on the E74 app, not a rebuild with the E79 native reader. GUI, app/UPS runtime, USB, downloaded installation and Gatekeeper assessment remain unqualified or NOT_RUN. See the [build inputs](OFFLINE_DEVELOPER_KIT.md) and [release gates](RELEASE_CHECKLIST.md). |
| E79 rebuilt native reader candidate | The E79 native recipe records an ARM64 product, minimum macOS 27.0, 403,760 bytes, mode `0600`, and a passing supervised static audit. | Static candidate only: not launched, signed, installed or tested with USB/UPS. The E80 package reuses the E74 app and its E73 native reader; it does not contain this E79 reader candidate. |
| E65 local SMC1500I package | Source-built arm64 producer, frozen helper, signed app and widget, nine backend modules and eight native notice files verified locally. | Apple Silicon, managed runtime minimum macOS 27.0. E65 has static package evidence. Device Stop, widget refresh during reading, downloaded installation and sustained operation remain open. See [local validation](LOCAL_VALIDATION_2026-11-04.md). |
| Build toolchain and offline checks | E54 recorded Xcode 27.1 (27A9275), Swift 6.4, Python 3.15.2 and macOS SDK 27.0; the full local check passed on its frozen copy. E55 later passed 36 targeted tests and verified a file-only copy of the synthetic runtime. | Historical toolchain snapshots, not a current toolchain matrix or a clean-room rebuild. E55 did not repeat E54's full check. |
| Swift/UI deployment declaration | The Swift package and app UI target declare macOS 14+. | This declaration is distinct from the E79 native reader candidate minimum of macOS 27.0; neither setting alone proves runtime compatibility on the declared minimum. |
| Intel Mac | No local runtime evidence recorded | Not qualified. |
| Native Apple power-source path | Historical observations include a native service read and a production-mode app session on 2026-10-11. The service enumerated one UPS and the internal Mac battery; the app selected the UPS and showed online status, reported battery voltage and a derived charge ratio. AC voltage, active/apparent power, current, temperature and runtime were unavailable in that observation. | Point-in-time capability observations only. No accuracy, LCD-agreement, multi-device or long-duration qualification. See [native baseline](NATIVE_BASELINE.md). |
| Experimental `apcmicrolink` hardware path | H09 (2026-10-28) historically recorded reported battery charge, estimated runtime, load, voltage, current, frequency and temperature fields. Active watts and apparent volt-amperes were derived from load percentages and nominal ratings; no Wh/kWh counter was present. The session ended `failed/guard_error`, so clean Stop was not established. H10 did not start the app or access USB because signature verification stopped its preflight. | Hardware use occurred historically, but the path is not qualified for daily use. H10 added no hardware observation. No accuracy, sustained-operation or clean-Stop claim. No individual sample values are reproduced here. |
| Synthetic E51 app and managed session | E57 (2026-11-04) observed one synthetic GUI session: Start, two fixture samples (charge 90→91%; estimated runtime 3,000→2,995 s), Stop and Quit. The managed receipt records two samples, cancellation with return code 0, quiesced consumer/publisher, resolved ownership and a stopped shared-store snapshot. | Synthetic control and data-path observation only; all values are fabricated. It does not qualify hardware behavior or daily use. |
| NUT model/data path | Synthetic decoder and client fixtures; patched `upsc` interop fixture uses a temporary loopback server | Synthetic only; no live NUT server or UPS compatibility demonstrated by these fixtures. |
| Experimental `apcmicrolink` source and package | The offline build compiled the pinned NUT/HIDAPI reader. The local managed app package includes it. | Ordinary app startup selects Apple power sources. Advanced acquisition requires an explicit managed session. |
| NUT stable 2.8.5 | Dependency baseline records that this version does not contain `apcmicrolink` | Does not imply compatibility for other NUT devices or drivers. |
| Widget extension | E58 observed an earlier stopped fixture. On 2026-11-06 the system-hosted E70 medium widget was identified on the desktop. It displayed the ordinary fixture at 74%, estimated runtime 35 min, derived 180 W and 215 VA. Following normal Quit it displayed **Stopped · stale · On line** and retained the readings. On 2026-11-28 a medium offscreen render used the shared stopped data from the synthetic twin run. | E70 first showed **Shared data unavailable**. The live widget still displayed an older capture immediately after an app refresh. The separately supervised E70 app timed out before managed acquisition started. The current desktop extension was not identified during the 2026-11-28 trial; its image is only an offscreen render. Freshness during managed collection, installed-widget updates, its Stop button, and real-device behavior remain open. See [visual evidence](SCREENSHOTS.md). |
| Offscreen visual probe | Eight synthetic widget/menu/energy component canvases rendered locally with ImageRenderer | Partial raster review only. Progress controls are placeholders; the ordinary/accessibility-requested pair was pixel-identical. No installed-widget, enlarged-text or VoiceOver qualification. |
| Earlier production UI and history | On 2026-10-11, a production-mode app session showed fresh native UPS data; manual refresh, history controls, short exports and normal quit/reopen were observed. | These historical checks do not establish current compatibility, driver behavior, full UI coverage, VoiceOver support or daily-use qualification. |
| Energy estimates | Preview.4 replayed both H17 recordings through the operational reader, app and widget store. Wh and coverage matched an independent integration based on the time of each active-power observation. Tests included a skipped sample, a missing slot and a duplicate after a read error. | Wh are estimated from driver-derived watts. Accuracy against a reference energy meter has not been measured. |

## Preview.6 notarized DMG short SMC1500I session

A short session with the notarized preview.6 build 5 DMG used one APC
Smart-UPS C 1500 (SMC1500I) on mains. Four samples passed validation. The app
reported battery charge, estimated runtime,
battery voltage, input and output voltage, input and output frequency, output
current, temperature and load. Active watts and apparent volt-amperes were
derived from load fractions and nominal ratings. Wh was an estimate over the
covered interval, not a meter reading. After Stop, the bundled Managed reader
exited normally and released USB.

This was one short session. Battery operation, energy-meter accuracy, sustained
use and other UPS models were not tested. Managed readings are not recorded in
the standard history graphs in build 5; session Wh remains an in-memory estimate.
No individual readings, timestamps, identifiers or private report contents are
reproduced here. This result is separate from the two H17 preview.3 sessions
below.

## SMC1500I continuous app and widget

On 2026-11-30 the signed continuous development app started a managed USB
session on one APC Smart-UPS C 1500 (SMC1500I). Its details window displayed
the published measurements. The macOS desktop hosted the medium production-mode
widget from that app. Its displayed runtime, load, input and output voltage,
active power and apparent power agreed with the captured sample at the displayed
precision. A later view of that same capture showed its age and the stale label.
WidgetKit schedules desktop updates independently of the app's polling interval.

The app observed 722 consecutive samples over 3,603 seconds. The largest gap
observed was 6.455 seconds, with zero missed slots. Every sample reported
operation on mains. Following Stop, the collector recorded `failed/guard_error`
and the reader exited with code 1. The first-I/O diagnostic traced a regular
report write returning `-1` where 64 bytes were expected. The native reader
had not recorded a Stop request at that transition. Its cleanup receipt confirmed that it sent
the protocol Stop and released USB. Both streams closed, the reader process
and its process group exited, ownership cleared and the app quit normally.
The app displayed **Read failed**. The same desktop widget retained the last
capture and displayed **Stopped · stale · On line**. That label denotes an ended
feed and the mains status of the saved sample. Its retained snapshot matched
sample 721, one behind the final feed sample. It does not distinguish a reader
error from a successful Stop. This one-hour H16 trial left clean Stop open.
H17 below records a later clean Stop on preview.3 build 2; it does not change
H16's outcome.

Inspection of the preview.4 and preview.5 frontend sources confirmed that both
could write **Stopped** to widget storage for a failed managed capture. Open
the app to inspect the outcome on those builds. Preview.6 changes how the app
publishes that outcome. H16 and H17 used earlier builds.

## H17 managed app result, preview.3 build 2

On 2026-11-30, the app was already open normally with Managed selected. Two
Start/Stop cycles collected 10 and 6 valid readings. Both Stops completed
cleanly: the reader exited with code 0, released USB and closed both output
streams. The app then Quit normally.

Feed-recalculated energy coverage was 43.535 seconds and 22.987 seconds. Because
app polling did not align with those feed samples, the app showed only 20.628
seconds and 5.245 seconds of coverage. The app displayed an estimated Wh value,
and the medium desktop widget showed the matching estimate after an asynchronous
refresh, alongside the retained readings, coverage time and stale state. The
private widget snapshot contained current-session samples. This bounded result
does not qualify another Mac, 24/7 use, energy-meter accuracy or a distributable
build.

Preview.4 uses the time of each active-power observation. Replaying the two
recordings through the app recovered 43.408 and 22.863 seconds of power
coverage, respectively. Independent integration of the same power observations
agreed for every accepted interval. The native reader is unchanged. This
verification replayed the captured data offline.

The runtime is an estimate reported by the UPS. The reader derives W and VA from
separate load fractions and nominal ratings. The two temperature labels share
one descriptor. The earlier H16 build disabled in-app energy integration.
Managed sessions keep history and alerts disabled. The public screenshot gallery
uses synthetic data.

## Interpreting earlier trials

H09/H10 and the later E57 synthetic observation are distinct evidence. A
successful synthetic session does not resolve H09's failed clean Stop, and the
H10 preflight block is not a new hardware failure. Historical evidence remains
scoped to its recorded session and build.

The qualitative native capability record is in [NATIVE_BASELINE.md](NATIVE_BASELINE.md); it is not a
device, USB or protocol compatibility test. NUT source/build and licensing
boundaries are in [NUT_FEASIBILITY.md](NUT_FEASIBILITY.md),
[NUT_GUARDS.md](NUT_GUARDS.md), [NUT_UPSTREAM_STATUS.md](NUT_UPSTREAM_STATUS.md),
and [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).

No compatibility claim should be inferred from an SDK version, deployment
target, synthetic fixture, successful compile or source-level guard. Real driver
work has additional safety and consent gates; see
[RELEASE_CHECKLIST.md](RELEASE_CHECKLIST.md).
