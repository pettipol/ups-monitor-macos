import AppKit
import ApplicationServices
import CoreGraphics
import Foundation
import Security
import WidgetKit

// Pure policy is also exercised by --self-test, without inspecting or changing the UI.
enum FirstOpenDecision: String {
    case eligible, incompleteTree, unexpectedMessage, unexpectedButtons
}
func canonicalText(_ text: String) -> String {
    text.replacingOccurrences(of: "“", with: "\"")
        .replacingOccurrences(of: "”", with: "\"")
        .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
}
func firstOpenDecision(labels: [String], buttons: [String], complete: Bool,
                       names: Set<String>) -> FirstOpenDecision {
    guard complete else { return .incompleteTree }
    guard buttons.count == 2, Set(buttons) == ["Cancel", "Open"] else { return .unexpectedButtons }
    let message = canonicalText(labels.joined(separator: " "))
    let lower = message.lowercased()
    let forbidden = ["cannot", "can't", "malware", "damaged", "unidentified developer", "open anyway",
                     "permission", "password", "privacy", "will harm"]
    guard !forbidden.contains(where: { lower.contains($0) }), names.contains(where: { name in
        ["an app", "an application"].contains(where: { kind in
            message.range(of: "\"\(name)\" is \(kind) downloaded from the Internet. Are you sure you want to open it?",
                          options: .caseInsensitive) != nil
        })
    }) else { return .unexpectedMessage }
    return .eligible
}
func automaticConfirmationAllowed(environment: [String: String], runID: String,
                                  baselineWindowCount: Int, candidates: Int) -> Bool {
    environment["GITHUB_ACTIONS"] == "true" && environment["RUNNER_ENVIRONMENT"] == "github-hosted"
        && environment["GITHUB_RUN_ID"] == runID && baselineWindowCount == 0 && candidates == 1
}
func runPolicyTests() {
    let names: Set<String> = ["UPS Monitor", "UPS Monitor Verification-123"]
    let ordinary = "“UPS Monitor” is an app downloaded from the Internet. Are you sure you want to open it?"
    func decision(_ text: String, _ buttons: [String] = ["Cancel", "Open"], _ complete: Bool = true) -> FirstOpenDecision {
        firstOpenDecision(labels: [text], buttons: buttons, complete: complete, names: names)
    }
    precondition(decision(ordinary) == .eligible, "bundle name must match despite renamed installation")
    precondition(decision(ordinary.replacingOccurrences(of: "Internet", with: "internet")) == .eligible)
    precondition(decision(ordinary.replacingOccurrences(of: "an app", with: "an application")) == .eligible)
    precondition(decision(ordinary.replacingOccurrences(of: "UPS Monitor", with: "UPS Monitor Verification-123")) == .eligible)
    precondition(decision(ordinary.replacingOccurrences(of: "UPS Monitor", with: "Other UPS Monitor")) == .unexpectedMessage)
    precondition(decision(ordinary.replacingOccurrences(of: "UPS Monitor", with: "UPS Monitor Helper")) == .unexpectedMessage)
    precondition(decision(ordinary, ["Cancel", "Open", "Open"]) == .unexpectedButtons)
    precondition(decision(ordinary, ["Cancel", "Open Anyway"]) == .unexpectedButtons)
    precondition(decision(ordinary + " Malware was detected.") == .unexpectedMessage)
    precondition(decision(ordinary, ["Cancel", "Open"], false) == .incompleteTree)
    let hosted = ["GITHUB_ACTIONS": "true", "RUNNER_ENVIRONMENT": "github-hosted", "GITHUB_RUN_ID": "123"]
    precondition(automaticConfirmationAllowed(environment: hosted, runID: "123", baselineWindowCount: 0, candidates: 1))
    precondition(!automaticConfirmationAllowed(environment: hosted, runID: "123", baselineWindowCount: 1, candidates: 1))
    precondition(!automaticConfirmationAllowed(environment: hosted, runID: "123", baselineWindowCount: 0, candidates: 2))
    precondition(!automaticConfirmationAllowed(environment: hosted, runID: "456", baselineWindowCount: 0, candidates: 1))
    precondition(!automaticConfirmationAllowed(environment: [:], runID: "123", baselineWindowCount: 0, candidates: 1))
    print("PASS: 15 synthetic first-open policy checks; no UI or app launch performed.")
}
if CommandLine.arguments == [CommandLine.arguments[0], "--self-test"] {
    runPolicyTests()
    exit(0)
}
let args = CommandLine.arguments
guard args.count == 3, args[2].range(of: "^[0-9]+$", options: .regularExpression) != nil else {
    fputs("Usage: verify-installed-download.swift APP NUMERIC_RUN_ID | --self-test\n", stderr)
    exit(2)
}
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
guard let gui = CGSessionCopyCurrentDictionary() as? [String: Any] else {
    fputs("GUI_SESSION_UNAVAILABLE: static mounted-app checks passed; install and launch were not verified.\n", stderr)
    exit(20)
}
func sessionFlag(_ key: String) -> String {
    guard let flag = gui[key] as? Bool else { return "unknown" }
    return String(flag)
}
print("GUI on console=\(sessionFlag("kCGSSessionOnConsoleKey")), login complete=\(sessionFlag("kCGSessionLoginDoneKey")), screen locked=\(sessionFlag("CGSSessionScreenIsLocked")).")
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
// Only the ordinary first-open prompt for this assessed download is eligible.
// Unknown app, malware, developer override and permission dialogs are left intact.
func attribute(_ element: AXUIElement, _ key: CFString) -> CFTypeRef? {
    var value: CFTypeRef?
    AXUIElementCopyAttributeValue(element, key, &value)
    return value
}
let clock = ContinuousClock()
// Only these Apple UI services are eligible to host the confirmation.
// Bundle identifiers alone are insufficient: require an Apple-signed sender too.
let promptOwners = ["com.apple.CoreServicesUIAgent", "com.apple.UserNotificationCenter", "com.apple.SecurityAgent"]
func trustedPromptOwner(_ service: NSRunningApplication) -> Bool {
    guard let identifier = service.bundleIdentifier, promptOwners.contains(identifier) else { return false }
    var code: SecCode?
    var requirement: SecRequirement?
    let attributes = [kSecGuestAttributePid as String: NSNumber(value: service.processIdentifier)] as CFDictionary
    guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess,
          let code,
          SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess,
          let requirement else { return false }
    return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
}
struct PromptWindow {
    let pid: pid_t
    let window: AXUIElement
    let labels: [String]
    let buttons: [(String, AXUIElement)]
    let complete: Bool
}
struct PromptScan {
    var windows = [PromptWindow]()
    var complete = true
    var owners = [String]()
}
func childElements(_ element: AXUIElement, _ key: CFString) -> (elements: [AXUIElement], complete: Bool) {
    var value: CFTypeRef?
    let status = AXUIElementCopyAttributeValue(element, key, &value)
    if status == .noValue { return ([], true) }
    if status == .attributeUnsupported && key == kAXChildrenAttribute as CFString { return ([], true) }
    guard status == .success, let elements = value as? [AXUIElement] else { return ([], false) }
    return (elements, true)
}
func scanPromptWindows(until deadline: ContinuousClock.Instant) -> PromptScan {
    var result = PromptScan()
    guard AXIsProcessTrusted() else { result.complete = false; return result }
    for service in NSWorkspace.shared.runningApplications where promptOwners.contains(service.bundleIdentifier ?? "") {
        guard clock.now < deadline else { result.complete = false; break }
        guard trustedPromptOwner(service) else { result.complete = false; continue }
        result.owners.append(service.bundleIdentifier!)
        let ax = AXUIElementCreateApplication(service.processIdentifier)
        AXUIElementSetMessagingTimeout(ax, 0.1)
        let windows = childElements(ax, kAXWindowsAttribute as CFString)
        guard windows.complete else {
            result.complete = false; continue
        }
        for window in windows.elements {
            var pending: [(AXUIElement, Int?)] = [(window, nil)]
            var seen = [AXUIElement]()
            var labels = [String]()
            var buttons = [(String, AXUIElement)]()
            var complete = true
            while let (element, inheritedButton) = pending.popLast() {
                if seen.contains(where: { CFEqual($0, element) }) { continue }
                guard clock.now < deadline, seen.count < 160 else { complete = false; break }
                seen.append(element)
                AXUIElementSetMessagingTimeout(element, 0.1)
                var owner: pid_t = 0
                guard AXUIElementGetPid(element, &owner) == .success, owner == service.processIdentifier else {
                    complete = false; break
                }
                let title = attribute(element, kAXTitleAttribute as CFString) as? String ?? ""
                let role = attribute(element, kAXRoleAttribute as CFString) as? String
                let value = attribute(element, kAXValueAttribute as CFString) as? String ?? ""
                let description = attribute(element, kAXDescriptionAttribute as CFString) as? String ?? ""
                var buttonIndex = inheritedButton
                if role == "AXButton" {
                    buttonIndex = buttons.count
                    buttons.append((title.isEmpty ? description : title, element))
                } else if let index = inheritedButton {
                    // Some AX trees put a button's label in a nested static text node.
                    if buttons[index].0.isEmpty {
                        buttons[index].0 = title.isEmpty ? value : title
                    }
                } else {
                    labels.append(contentsOf: [title, value, description].filter { !$0.isEmpty })
                }
                let children = childElements(element, kAXChildrenAttribute as CFString)
                if !children.complete { complete = false; break }
                pending.append(contentsOf: children.elements.reversed().map { ($0, buttonIndex) })
            }
            result.windows.append(PromptWindow(pid: service.processIdentifier, window: window,
                                               labels: labels, buttons: buttons, complete: complete))
            if !complete { result.complete = false }
        }
    }
    return result
}
var acceptedNames: Set<String> = [destination.deletingPathExtension().lastPathComponent, destination.lastPathComponent]
for key in ["CFBundleDisplayName", "CFBundleName"] {
    if let name = bundle.object(forInfoDictionaryKey: key) as? String, !name.isEmpty {
        acceptedNames.insert(name)
        acceptedNames.insert(name + ".app")
    }
}
let baseline = scanPromptWindows(until: clock.now.advanced(by: .seconds(5)))
let baselineCount = baseline.complete ? baseline.windows.count : -1
let bundleNameDiffers = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String != destination.deletingPathExtension().lastPathComponent
let hostedConfirmation = automaticConfirmationAllowed(environment: ProcessInfo.processInfo.environment, runID: runID,
                                                      baselineWindowCount: baselineCount, candidates: 1)
print("First-open baseline: AX=\(AXIsProcessTrusted()), complete=\(baseline.complete), owner-windows=\(baseline.windows.count), bundle-name-differs-from-install=\(bundleNameDiffers), hosted-confirmation=\(hostedConfirmation).")
// NSWorkspace is the normal LaunchServices path; no direct executable launch or override flags.
var launchCompleted = false
var launchFailed = false
var completionApp: NSRunningApplication?
var launchError = "none"
print("Starting normal LaunchServices open on the quarantined, verified installation.")
let openConfiguration = NSWorkspace.OpenConfiguration()
openConfiguration.allowsRunningApplicationSubstitution = false
NSWorkspace.shared.openApplication(at: destination, configuration: openConfiguration) { app, error in
    // AppKit calls completion on a concurrent queue; keep all observed state on main.
    DispatchQueue.main.async {
        completionApp = app
        launchFailed = error != nil || app == nil
        if let error = error as NSError? {
            let domain = error.domain == NSOSStatusErrorDomain ? "OSStatus" : (error.domain == NSCocoaErrorDomain ? "Cocoa" : "other")
            launchError = "\(domain):\(error.code)"
        }
        launchCompleted = true
    }
}
var launched: NSRunningApplication?
let launchDeadline = clock.now.advanced(by: .seconds(60))
var confirmed = false
var confirmationAttempted = false
var lastDiagnostic = ""
while (launched == nil || !launchCompleted) && clock.now < launchDeadline {
    launched = NSRunningApplication.runningApplications(withBundleIdentifier: appID)
        .first { $0.isFinishedLaunching && $0.bundleURL?.standardizedFileURL == destination.standardizedFileURL }
    if launchCompleted && launchFailed { failInstalled("LaunchServices returned an error (\(launchError))") }
    if !confirmationAttempted {
        let scan = scanPromptWindows(until: min(launchDeadline, clock.now.advanced(by: .seconds(3))))
        let decisions = scan.windows.map {
            firstOpenDecision(labels: $0.labels, buttons: $0.buttons.map { $0.0 }, complete: $0.complete, names: acceptedNames)
        }
        let eligible = scan.windows.indices.filter { decisions[$0] == .eligible }
        // Log only policy categories, counts and fixed Apple identifiers. Never AX text or paths.
        let diagnostic = "owners=\(scan.owners.sorted().joined(separator: ",")), windows=\(scan.windows.count), complete=\(scan.complete), decisions=\(decisions.map { $0.rawValue }.joined(separator: ","))"
        if diagnostic != lastDiagnostic { print("First-open observation: " + diagnostic); lastDiagnostic = diagnostic }
        if scan.complete, scan.windows.count == 1,
           automaticConfirmationAllowed(environment: ProcessInfo.processInfo.environment, runID: runID,
                                        baselineWindowCount: baselineCount, candidates: eligible.count),
           let index = eligible.first {
            let candidate = scan.windows[index]
            // Re-read the same window and button immediately before the single action.
            let fresh = scanPromptWindows(until: min(launchDeadline, clock.now.advanced(by: .seconds(3))))
            if fresh.complete, fresh.windows.count == 1, let current = fresh.windows.first,
               current.pid == candidate.pid, CFEqual(current.window, candidate.window),
               firstOpenDecision(labels: current.labels, buttons: current.buttons.map { $0.0 },
                                 complete: current.complete, names: acceptedNames) == .eligible,
               let sender = NSRunningApplication(processIdentifier: current.pid), trustedPromptOwner(sender),
               let open = current.buttons.first(where: { $0.0 == "Open" }),
               candidate.buttons.contains(where: { $0.0 == "Open" && CFEqual($0.1, open.1) }) {
                confirmationAttempted = true
                confirmed = AXUIElementPerformAction(open.1, kAXPressAction as CFString) == .success
            }
        }
    }
    tick(0.25)
}
let runningMatches = NSRunningApplication.runningApplications(withBundleIdentifier: appID)
let exactMatches = runningMatches.filter { $0.bundleURL?.standardizedFileURL == destination.standardizedFileURL }
print("Launch observation: normal first-open dialog confirmed=\(confirmed), confirmation-attempted=\(confirmationAttempted), Accessibility available=\(AXIsProcessTrusted()), LaunchServices completion=\(launchCompleted), error=\(launchError), matching-bundle-processes=\(runningMatches.count), exact-path-processes=\(exactMatches.count), exact-path-finished=\(exactMatches.filter { $0.isFinishedLaunching }.count).")
guard launchCompleted, !launchFailed,
      completionApp?.bundleURL?.standardizedFileURL == destination.standardizedFileURL,
      completionApp?.processIdentifier == launched?.processIdentifier else {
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
