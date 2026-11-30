# Release Gates

This checklist is an acceptance contract, not a record of successful tests.
Attach a dated command result, test artifact or observed behavior to each item.

Preparation evidence: [CI configuration](CI.md), [validation sequence](VALIDATION.md),
[compatibility](COMPATIBILITY.md), [bounded privacy audit](PRIVACY_AUDIT.md),
[data policy](../PRIVACY.md) and [license inventory](../THIRD_PARTY_NOTICES.md).
Their presence does not automatically clear any gate below.

## Continuous managed reader

| Step | Acceptance evidence |
|---|---|
| Build the reader and its matching runtime | Fresh native build on Apple silicon, seven generated inputs, full source checkpoints, successful link audit. The frozen stager verifies the signed reader against the audited unsigned bytes and pins all nine runtime modules. [Build and replay](../backend/nut/native-build/cooperative-stop-v1/README.md) |
| Exercise Stop at the USB write boundary | The synthetic barrier covers cancellation before the ordinary write, a full write, a short write, a failed write and a stuck write. Check ordinary exit or error, EOF and release of the process group. Record real Stop separately. |
| Verify energy and the UI | Feed known watts and elapsed times. Check Wh, covered duration, a gap, Stop and a new session. Open from Finder, select Managed, Start, Stop and Start again. Verify the medium widget's energy, capture age and stopped state. |
| Confirm on a target UPS | H17 on preview.3 build 2 completed two normal-app Start/Stop cycles with 10 and 6 valid samples. Both readers exited 0, released USB and reached EOF on both streams. The app quit. The medium desktop widget refreshed asynchronously and matched the app's retained estimate. |
| Verify power-observation timing | Preview.4 replayed both recorded sessions through the app and widget store with irregular polling delays. Its Wh and coverage agreed with independent integration of active watts on the reader's observation clock. Missing sequences, missed slots and errors interrupt coverage. |
| Publish the download | Supply corresponding sources, licenses, change notices and checksums beside the signed app. Keep the notary result and the ticket. Verify the downloaded, stapled app on another compatible Mac and identify the exact archive digest tested. [Distribution procedure](DISTRIBUTION_READINESS.md#open-source-distribution-of-the-continuous-monitor) |

## Foundation

The [E89 local candidate check](LOCAL_VALIDATION_2026-11-19.md) verifies the
updated HIDAPI 0.16 package and its source reconstruction. The later H15
terminal trial on candidate E117 and an SMC1500I observed eight fresh samples
over 35 seconds. After a Stop request while active, the reader exited with code
0 and released its resources.

H16 on 2026-11-30 verified an hour of acquisition and 722 consecutive samples
on the SMC1500I, but its reader returned code 1 with `guard_error` at Stop.
Later that day, H17 preview.3 build 2 completed two clean Stops and normal app
Quit on one UPS. This establishes bounded lifecycle evidence for that candidate.
Build 2 used the app polling clock for managed energy. The preview.4 offline
replay verified the corrected reader-based timing. Other-Mac, 24/7,
reference-meter and distributable-installation qualification remain open.
[H17 result](COMPATIBILITY.md#h17-managed-app-result-preview3-build-2) ·
[H16 result](COMPATIBILITY.md#smc1500i-continuous-app-and-widget).

On 2026-11-28, a signed synthetic twin app run showed 21 fixture samples during
100 seconds, a completed Stop and `stopped` shared state. A separate second
startup quit normally during acquisition. The app window is synthetic evidence;
the accompanying medium widget is an offscreen render from stopped shared data.
The desktop extension was not identified during that synthetic run. See the [visual record](SCREENSHOTS.md)
and [compatibility table](COMPATIBILITY.md).

The local E74 package built and signed the app and widget using the native
reader built in E73. Its archive and four component signatures were checked
on the development Mac. H12 opened the separate E66 candidate and quit
before acquisition started. The subsequent H13 terminal trial recorded eight
fresh SMC1500I readings and a requested Stop. All owned processes closed, but
the reader returned `guard_error`. H14 reproduced that outcome on E89. Desktop
widget qualification requires observing the system-hosted widget during capture and after Stop.
See [compatibility](COMPATIBILITY.md) and the [local build procedure](REAL_PREVIEW_PACKAGE.md).

- [ ] Source-only clean checkout builds using the documented toolchain.
- [ ] The selected revision passes hosted CI with the documented toolchain.
- [ ] The full native reader can be rebuilt from the declared source inputs on an independent build host.
- [ ] Exact dependency revisions, licenses and checksums are recorded.
- [ ] CI actions are reviewed and pinned; outside pull requests receive no secrets.
- [ ] Deployment target is supported by APIs and validated separately from SDK version.
- [ ] Signing, App Group and widget registration requirements are documented and tested.

## Correctness

- [ ] Native enumeration includes UPS and excludes the Mac's internal battery.
- [ ] Capacity denominators, sentinel values, minutes and millivolts are normalized correctly.
- [ ] Multiple UPS sources, absent devices and malformed source dictionaries are covered.
- [ ] NUT parsing covers partial lines, escaping, oversized responses, EOF, errors and timeouts.
- [ ] No writable NUT or UPS commands are exposed through UI or transport APIs.
- [ ] Source changes, reconnection and clock changes cannot mix unrelated histories.
- [ ] Stale or unsupported values cannot appear as current zero-valued measurements.
- [ ] Energy tests cover constant/ramping loads, missing intervals, reset and invalid time.
- [ ] Native, upstream-derived and application-estimated quantities remain distinguishable.

## Product

- [ ] Menu and details work with real telemetry, including missing advanced fields.
- [ ] Source selection, settings, export, retention and deletion work end to end.
- [ ] Display handles long values, accessibility sizes, VoiceOver and light/dark appearance.
- [ ] Widget works when installed, shows age, and behaves honestly when the app stops updating.
- [ ] Local notifications are optional and do not imply shutdown protection.
- [ ] No required accounts, network telemetry or cloud service.

## Hardware Qualification

- [ ] Each real test lists device model, firmware, platform, backend and exact version.
- [ ] A separate consent record precedes interface claims or potentially disruptive work.
- [ ] Native service and power settings are compared before/after authorized driver tests.
- [ ] LCD comparisons state observations and tolerances, not unsupported calibration claims.
- [ ] Sleep/wake and disconnect behavior are separated into simulated and observed evidence.
- [ ] No Linux or different-firmware result is presented as local macOS proof.
- [ ] The target UPS's advanced telemetry is either demonstrated or remains an explicit blocker.

## Publication

- [ ] No real serials, UUIDs, addresses, credentials or unredacted dumps in files or Git history.
- [ ] MIT covers original code only; dependency notices and source obligations are satisfied.
- [ ] English README, Italian guide, contribution and security policies are present.
- [ ] Compatibility table distinguishes tested, experimental, unsupported and unknown cases.
- [ ] Public repository and release links exist and match tested revisions.
- [x] Preview.4 public DMG download matches the checksum recorded for the tested artifact. [Download and checksum](https://github.com/pettipol/ups-monitor-macos/releases/tag/v0.1.0-preview.4).
- [x] The same DMG was installed with Finder and opened on an independent compatible Mac. One window exposed Backend and Refresh. The widget registered and the app quit normally. [Recipient run](https://github.com/pettipol/ups-monitor-macos/actions/runs/46540160098).
- [x] Preview.4 Developer ID signatures, its stapled image ticket and the normal Gatekeeper assessments passed. [Distribution record](DISTRIBUTION_READINESS.md#public-binary-for-preview4).

A source preview can be useful before every gate passes, but it must not be
presented as the completed advanced monitor for a target UPS.
