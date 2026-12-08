# UPS Monitor Mac preview.7 — User Manual

This manual covers preview.7, build 6. The previous notarized app was preview.6, build 5. [Release history, source archives and checksums](https://github.com/pettipol/ups-monitor-macos/releases).

Download the notarized, stapled Apple-silicon image: [UPS-Monitor-0.1.0-preview.7-macOS-arm64.dmg](https://github.com/pettipol/ups-monitor-macos/releases/download/v0.1.0-preview.7/UPS-Monitor-0.1.0-preview.7-macOS-arm64.dmg). Verify its SHA-256 with the [checksum file published alongside the DMG](https://github.com/pettipol/ups-monitor-macos/releases/download/v0.1.0-preview.7/UPS-Monitor-0.1.0-preview.7-macOS-arm64.dmg.sha256) and see the [preview.7 release page](https://github.com/pettipol/ups-monitor-macos/releases/tag/v0.1.0-preview.7) for release notes.

After opening the installed app, use the menu-bar icon → **Open details** and check **App status**. **Apple** identifies the native macOS power-source path. **Managed** is a separate reader and remains idle until you choose **Start operational session**; advanced readings require that explicit start. Preview.6 carries a terminal managed-reader failure through to the widget. Any retained sample belongs to its displayed capture time. This failure-state regression was simulated, not tested on real hardware.

## Changes in preview.7

Build 6 can show Apple battery voltage in an available cell of the medium widget. It also adds opt-in recording of Managed readings to local history graphs. The history path was checked with synthetic cases and offline replay of four real SMC1500I samples acquired on preview.6, including SQLite close/reopen, graphs and exports. This replay is not a new preview.7 USB session. The physical USB session below remains evidence for preview.6 build 5 and its bundled reader. See the [hardware trials](COMPATIBILITY.md) and [privacy information](PRIVACY_AUDIT.md).

A separate short session on the notarized preview.6 build 5 DMG used one
SMC1500I on mains: four samples passed validation. After Stop, the bundled
Managed reader exited normally and released USB. The app reported the
charge, estimated runtime, voltages, frequencies, output current, temperature
and load; W and VA were derived, and Wh was estimated over covered time. This
does not test battery operation or meter accuracy. Build 5 did not save Managed
readings to the standard history graphs. This physical trial does not test the
new graph path in preview.7. See the [scoped record](COMPATIBILITY.md#preview6-notarized-dmg-short-smc1500i-session).

## Installing the app and widget

Open the preview.7 disk image in Finder, drag **UPS Monitor** to Applications,
eject the image and open the installed copy. Control-click an empty area of the
desktop, choose **Edit Widgets**, search for **UPS Monitor** and add the medium
size to see voltage, load and power. The public disk image includes the reader.
Its advanced USB mode requires Apple silicon and macOS 27 or later.

![Medium widget with a synthetic Apple sample and instructions for advanced readings](images/widget-apple-basic-preview5-synthetic.png)

For the full set of readings, open the menu-bar icon and choose **Open details**.
Opening Details preserves the current reader state.

![Synthetic medium widget preview: estimated Wh and coverage](images/managed-energy-widget-synthetic.png)

This illustration is synthetic. It demonstrates layout and labels, not live
UPS readings or the currently installed widget. More [synthetic screenshots](SCREENSHOTS.md).

## First launch and ordinary monitoring

Open the locally installed **UPS Monitor** app from Finder or Applications.
Ordinary launch selects the **Apple** power-source reader and observes macOS
power sources. Select a UPS from the menu-bar popover; use **Open details** to open
the full window. Status and **Captured** time describe the selected source's
latest observation. The popover includes **Quit UPS Monitor**.

Closing the Details window leaves the menu-bar app running. To end monitoring
and quit the app, open the menu-bar icon and choose **Quit UPS Monitor**. If a
managed session is active, wait for its cleanup confirmation before starting
another one.

Apple's system interface reports only the metrics it provides for a device.
Charge and battery voltage have been observed on an Apple UPS path; runtime,
load, input/output AC voltage, current, temperature, and power may be absent.
Missing values are shown as **Not reported** (or another explicit quality
label), never as zero. A missing metric does not mean zero load or zero energy.

## Starting an advanced reading

In an app that includes the bundled reader, select **Managed** in the details window. The status is **idle** until
you explicitly select **Start operational session**. Acquisition begins only
after that click. To finish it, select **Stop session**. Stop asks the reader to
finish and release its connection; it sends no UPS control command. Wait for
cleanup confirmation before starting again; a new Start makes a fresh session.
Choose **Apple** to return to the native macOS source view.

If the window says **Managed reader unavailable**, the required helper or release
pin is missing from this app bundle. A normal source build does not provide this
reader. Selecting Managed does not prove that collection has started. The
managed USB path is experimental and has only bounded evidence on one APC
Smart-UPS C 1500 (SMC1500I); it is not qualified for routine, 24/7, or other UPS
use. See [the recorded trials](COMPATIBILITY.md#smc1500i-continuous-app-and-widget).

## Reading the widget

**Seeing charge and several “Not reported” values?** Look at the provider beside the model name. **Apple** means the latest sample came from macOS. The medium widget can show Apple battery voltage when reported. With the public preview.7 disk image, choose the menu-bar icon → **Open details** → **Managed** → **Start operational session** to request advanced readings. **11 sec ago** gives the sample age when WidgetKit last drew it. The displayed age may stay fixed until WidgetKit draws again. **Captured** and **App status** show the sample time and read state. **On line** describes mains power at that observation. The widget alone cannot establish whether the app is running now.

Add **UPS Monitor** from the macOS Notification Center widget gallery to the
desktop. The extension reads the app's sanitized shared snapshot; it does not
query the UPS itself. The small widget shows the source/provider header,
battery **Charge**, charge bar when available, online/on-battery/unknown status,
capture time and age. The medium widget adds **Runtime**, **Load**, **Real power**,
**Input voltage**, **Output voltage**, and **Apparent power**; it can also show
**Battery voltage** when Apple reports it. Estimated energy and covered time
appear when the active managed session supplies them. Values unavailable from
the selected source remain explicitly unavailable.
Metric provenance may say **driver-derived**: in the managed reader, W and VA
are derived from load fractions and nominal ratings, not measured by an energy
meter.

The app's installed medium desktop widget was observed during a bounded local
trial; public images are synthetic and offscreen previews are not proof of
WidgetKit installation. WidgetKit refresh timing is independent of the app's
polling interval, so a widget can briefly show an older capture after refresh.

After Stop, the widget can retain its latest snapshot and label it
**Stopped · stale · On line**. This means collection ended, the sample is stale,
and the saved sample reported mains power. It does not mean monitoring is still
running, nor does the saved line state certify the UPS's current state. **Read
failed** is a distinct app acquisition error. Without a saved snapshot, the
widget may show **Monitoring stopped**, **Read failed**, **No UPS detected**, or
**Widget data unavailable**.

In preview.4 and preview.5, a managed reader error can leave **Stopped** on the
widget even when the app shows **Read failed**. Open the app to check how the
session ended. Any retained measurements belong to the capture time shown.
Preview.6 carries the terminal reader result through to the shared widget data.

## Energy and history

In an eligible managed session, the app integrates accepted active-power
observations into **estimated Wh**. Coverage is the time between accepted
observations; gaps do not add energy or covered time. The medium widget displays
the estimate and coverage when available. Stop retains the completed session's
estimate; a new session starts a new estimate. The estimate is not a meter
reading, bill, complete household consumption, or proof of continuous use.
Input and UPS channels are separate; **UPS** is not a physical output-location
measurement. Missing power or insufficient coverage yields **Energy not
available**, not `0 Wh`. Details: [energy UI contract](ENERGY_UI.md).

**Record history** is off by default. Turn it on in Details to save samples
locally. Apple and external NUT readings can be recorded; preview.7 also records
Managed measurements while a session is active. If recording is enabled during
a session, the current sample can be recorded as well. Choose the clock button
(**Browse stored history**), a session, time range and metric to view the graphs.
The archive remains available after Stop, and sessions stay separate. Repeated
samples are deduplicated; missing intervals appear as gaps rather than zero
values. Turning recording off keeps existing samples on this Mac.

Export history as JSON or CSV. JSON preserves the explicit gap marker; CSV
includes metric values, quality and provenance. Exports can contain timestamps
and session-correlated identifiers. The preview.7 graph and export checks used
synthetic cases and offline replay of four real SMC1500I samples acquired on
preview.6. No sample values are included here. This is not a new physical
Managed-history trial or USB session in preview.7.
See [privacy and storage](PRIVACY_AUDIT.md).

## Compatibility, privacy, and accessibility

The regular app uses Apple's power-source API. The experimental managed USB
reader is a separate, explicitly started path. Evidence for one build and one
device does not qualify another Mac, UPS, driver, long-duration monitoring, or
distribution. The source declares a macOS 14+ UI target, but that declaration is
not proof that every reader works on that minimum; the recorded managed reader
requires macOS 27+ and arm64. Intel execution is not qualified. Check the current
[compatibility table](COMPATIBILITY.md) before relying on a path.

No account or cloud service is required. History is off by default and stored
locally when enabled. A configured App Group shares a selected snapshot with
the widget even when history is off. Avoid sharing the Mac account with people
who should not see those readings. User-created exports can contain timestamps
and session-correlated identifiers. Deleting rows is not a guarantee of physical
erasure from backups or filesystem snapshots.

The app exposes labels for charge and widget metrics, and energy rows have a
combined accessibility description. Full VoiceOver, enlarged-text behavior,
and all interactive controls have not been comprehensively qualified. Report
issues in the [public issue tracker](https://github.com/pettipol/ups-monitor-macos/issues)
with the macOS version, app build, view and steps to reproduce. Do not post
serial numbers or complete system logs.

## Troubleshooting

| What you see | What to check |
|---|---|
| **Not reported** | The selected source did not provide that metric. Keep it unknown; do not infer zero. |
| **Stale capture** or old capture time | Check the app is open and selected source is available. WidgetKit updates on its own schedule. |
| **Stopped · stale** | Managed collection ended. Start a new session only after cleanup is confirmed. |
| **Read failed** | Collection failed. Do not interpret the last sample as current; return to Apple mode or quit normally and inspect the recorded compatibility limits. |
| **Managed reader unavailable** | This app bundle lacks its admitted helper or release pin; use Apple mode. |
| **Widget data unavailable** | Open the app and allow its next publication; verify that this installed build includes its matching widget and sharing configuration. |
| No compatible readings | Confirm the macOS source recognizes the UPS. The public source preview alone does not install a USB driver or qualify a device. |

For safety, v1 does not send electrical, power-off or shutdown commands. Its optional NUT path sends protocol requests only to the configured server. It has no self-test, calibration,
buzzer, or UPS configuration command. Do not install or activate a daemon or
driver as a troubleshooting shortcut. Consult [project scope](../README.md) and
[release checks](RELEASE_CHECKLIST.md).
