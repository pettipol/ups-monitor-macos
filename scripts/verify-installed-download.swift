import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import WidgetKit

let args = CommandLine.arguments
let source = URL(fileURLWithPath: args[1]).standardizedFileURL
let runID = args[2]
setbuf(stdout, nil)
func tick(_ seconds: TimeInterval = 0.1) {
    RunLoop.current.run(until: Date().addingTimeInterval(seconds))
}
func finishTool(_ process: Process, by deadline: Date) -> Bool {
    while process.isRunning && Date() < deadline { tick() }
    if !process.isRunning { return true }
    process.terminate()
    let grace = Date().addingTimeInterval(2)
    while process.isRunning && Date() < grace { tick() }
    if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    let end = Date().addingTimeInterval(2)
    while process.isRunning && Date() < end { tick() }
    return false
}
guard CGSessionCopyCurrentDictionary() != nil else {
    fputs("GUI_SESSION_UNAVAILABLE: static mounted-app checks passed; install and launch were not verified.\n", stderr)
    exit(20)
}
guard let bundle = Bundle(url: source),
      let appID = bundle.bundleIdentifier,
      let widgetURL = bundle.builtInPlugInsURL?.appendingPathComponent("UPSMonitorWidget.appex"),
      let widget = Bundle(url: widgetURL),
      let widgetID = widget.bundleIdentifier,
      let extensionInfo = widget.infoDictionary?["NSExtension"] as? [String: Any],
      extensionInfo["NSExtensionPointIdentifier"] as? String == "com.apple.widgetkit-extension",
      widgetID == appID + ".widget",
      appID.hasSuffix(".real") else {
    fputs("FAIL: app/widget bundle identity or layout mismatch.\n", stderr); exit(1)
}
let manager = FileManager.default
let destination = manager.homeDirectoryForCurrentUser
    .appendingPathComponent("Applications/UPS Monitor Verification-\(runID).app")
try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
guard !manager.fileExists(atPath: destination.path) else {
    fputs("FAIL: unique install destination already exists.\n", stderr); exit(1)
}
func failInstalled(_ message: String, app explicitApp: NSRunningApplication? = nil) -> Never {
    fputs("FAIL: \(message)\n", stderr)
    let app = explicitApp ?? NSRunningApplication.runningApplications(withBundleIdentifier: appID)
        .first { $0.bundleURL?.standardizedFileURL == destination.standardizedFileURL }
    if let app, !app.isTerminated {
        _ = app.terminate()
        let deadline = Date().addingTimeInterval(10)
        while !app.isTerminated && Date() < deadline { tick() }
    }
    if app == nil || app!.isTerminated { try? manager.removeItem(at: destination) }
    exit(1)
}
func runTool(_ process: Process, failure: String, timeout: TimeInterval = 90) {
    do { try process.run() }
    catch { failInstalled(failure) }
    let deadline = Date().addingTimeInterval(timeout)
    guard finishTool(process, by: deadline) else { failInstalled("timeout: " + failure) }
    guard process.terminationStatus == 0 else { failInstalled(failure) }
}
do { try manager.copyItem(at: source, to: destination) }
catch { failInstalled("could not install the verified app copy") }
let quarantine = Process()
quarantine.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
quarantine.arguments = ["-w", "com.apple.quarantine", "0081;\(String(Int(Date().timeIntervalSince1970), radix: 16));GitHub Actions;", destination.path]
runTool(quarantine, failure: "could not mark installed app as quarantined for Gatekeeper assessment")
let verifier = Process()
verifier.executableURL = URL(fileURLWithPath: "/bin/bash")
verifier.arguments = ["scripts/verify-distribution-app.sh", "--in-notarized-dmg", destination.path]
runTool(verifier, failure: "installed app signature, inventory or Gatekeeper verification failed")
guard NSRunningApplication.runningApplications(withBundleIdentifier: appID).isEmpty else {
    failInstalled("same bundle identifier was already running")
}
let opener = Process()
opener.executableURL = URL(fileURLWithPath: "/usr/bin/open")
opener.arguments = [destination.path]
print("Starting normal LaunchServices open on the quarantined, verified installation.")
do { try opener.run() } catch { failInstalled("could not request normal launch") }

// Only the ordinary first-open prompt for this assessed download is eligible.
// Unknown app, malware, developer override and permission dialogs are left intact.
func attribute(_ element: AXUIElement, _ key: CFString) -> CFTypeRef? {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, key, &value)
    return value
}
let clock = ContinuousClock()
func confirmStandardFirstOpen(until deadline: ContinuousClock.Instant) -> Bool {
    guard AXIsProcessTrusted() else { return false }
    for service in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.CoreServicesUIAgent") {
        guard clock.now < deadline else { return false }
        let ax = AXUIElementCreateApplication(service.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.5)
        for window in attribute(ax, kAXWindowsAttribute as CFString) as? [AXUIElement] ?? [] {
            guard clock.now < deadline else { return false }
            var pending = [window]
            var labels = [String]()
            var buttons = [(String, AXUIElement)]()
            var visited = 0
            while let element = pending.popLast(), visited < 100 {
                guard clock.now < deadline else { return false }
                visited += 1
                let title = attribute(element, kAXTitleAttribute as CFString) as? String ?? ""
                let role = attribute(element, kAXRoleAttribute as CFString) as? String
                if role == "AXButton" { buttons.append((title, element)) }
                if !title.isEmpty { labels.append(title) }
                if let value = attribute(element, kAXValueAttribute as CFString) as? String { labels.append(value) }
                pending.append(contentsOf: attribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement] ?? [])
            }
            let message = labels.joined(separator: " ").lowercased()
            guard message.contains(destination.deletingPathExtension().lastPathComponent.lowercased()),
                  message.contains("downloaded from the internet"),
                  message.contains("want to open"), buttons.count == 2,
                  Set(buttons.map { $0.0 }) == ["Cancel", "Open"],
                  let open = buttons.first(where: { $0.0 == "Open" }) else { continue }
            return AXUIElementPerformAction(open.1, kAXPressAction as CFString) == .success
        }
    }
    return false
}
var launched: NSRunningApplication?
let launchDeadline = clock.now.advanced(by: .seconds(60))
var confirmed = false
while launched == nil && clock.now < launchDeadline {
    launched = NSRunningApplication.runningApplications(withBundleIdentifier: appID)
        .first { $0.isFinishedLaunching && $0.bundleURL?.standardizedFileURL == destination.standardizedFileURL }
    if launched == nil {
        if !confirmed { confirmed = confirmStandardFirstOpen(until: launchDeadline) }
        if !opener.isRunning && opener.terminationStatus != 0 { failInstalled("LaunchServices returned an error") }
        tick(0.25)
    }
}
print("Launch observation: normal first-open dialog confirmed=\(confirmed), Accessibility available=\(AXIsProcessTrusted()), open command still running=\(opener.isRunning).")
guard finishTool(opener, by: Date().addingTimeInterval(5)), opener.terminationStatus == 0 else {
    failInstalled("normal LaunchServices open did not complete successfully", app: launched)
}
guard let app = launched, app.bundleIdentifier == appID,
      app.bundleURL?.standardizedFileURL == destination.standardizedFileURL,
      app.processIdentifier > 0 else {
    failInstalled("normal launch did not yield the exact installed app PID")
}
print("PASS: normal launch observed for exact installed bundle; PID \(app.processIdentifier).")
func registeredWidget() -> Bool {
    let outputURL = manager.temporaryDirectory.appendingPathComponent("pluginkit-\(UUID().uuidString).txt")
    defer { try? manager.removeItem(at: outputURL) }
    guard manager.createFile(atPath: outputURL.path, contents: nil),
          let output = FileHandle(forWritingAtPath: outputURL.path) else { return false }
    let plugin = Process()
    plugin.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
    plugin.arguments = ["-m", "-D", "-vvv", "-p", "com.apple.widgetkit-extension", "-i", widgetID]
    plugin.standardOutput = output
    plugin.standardError = FileHandle.nullDevice
    runTool(plugin, failure: "WidgetKit registration query failed", timeout: 8)
    try? output.close()
    guard plugin.terminationStatus == 0,
          let listing = try? String(contentsOf: outputURL, encoding: .utf8) else { return false }
    let installedWidget = Bundle(url: destination)?.builtInPlugInsURL?.appendingPathComponent(widgetURL.lastPathComponent)
    guard let installedWidget else { return false }
    return listing.components(separatedBy: .newlines).contains {
        $0.trimmingCharacters(in: .whitespaces) == "Path = " + installedWidget.path
    }
}
let registrationDeadline = Date().addingTimeInterval(30)
var registered = registeredWidget()
while !registered && Date() < registrationDeadline { tick(0.5); registered = registeredWidget() }
guard registered else {
    failInstalled("WidgetKit extension registration at installed bundle path was not confirmed", app: app)
}
print("PASS: WidgetKit extension registered for installed app. WIDGET_RENDER_NOT_VERIFIED.")
guard app.terminate() else { failInstalled("app declined normal quit", app: app) }
let quitDeadline = Date().addingTimeInterval(20)
while !app.isTerminated && Date() < quitDeadline { tick(0.2) }
guard app.isTerminated else { failInstalled("app did not quit normally", app: app) }
try manager.removeItem(at: destination)
print("PASS: app quit normally and the run-specific installation was removed.")
