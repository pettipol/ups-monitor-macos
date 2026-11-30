import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import Security
import WidgetKit

// Pure policy is also exercised by --self-test, without inspecting or changing the UI.
enum FirstOpenDecision: String {
    case eligible, incompleteTree, unexpectedMessage, unexpectedButtons
}
func canonicalAppleIdentifier(_ value: String) -> String { value.lowercased() }
func safeWindowClassification(labels: [String], buttons: [String]) -> String {
    let text = (labels + buttons).joined(separator: " ").lowercased()
    if ["app group", "application group", "access data from other apps"].contains(where: text.contains) { return "app-group-access" }
    if ["privacy", "permission", "allow", "don't allow", "deny", "access files", "app management"].contains(where: text.contains) { return "permission-or-privacy" }
    if ["malware", "will harm", "damaged", "cannot be opened"].contains(where: text.contains) { return "security-rejection" }
    if text.contains("downloaded from the internet"), buttons.contains("Open") { return "internet-open-question" }
    return "unclassified"
}
func sampleCategories(_ text: String) -> [String] {
    // Whitelist only fixed symbols/categories. Never emit a frame, path or sample header.
    // Merely loading a library is not evidence that a thread called it.
    guard let graphStart = text.range(of: "Call graph:\n") else { return [] }
    let graph = text[graphStart.upperBound...].components(separatedBy: "\nBinary Images:").first ?? ""
    let categories = [
        ("appkit-event-loop", ["-[NSApplication run]", "_DPSNextEvent"]),
        ("application-launch", ["finishLaunching", "_finishLaunching", "applicationDidFinishLaunching"]),
        ("app-group-container", ["containerURLForSecurityApplicationGroupIdentifier", "container_create_or_lookup", "libsystem_containermanager"]),
        ("security-or-permission", ["TCCAccess", "SecCodeCheckValidity", "SecTrustEvaluate"]),
        ("synchronous-ipc", ["xpc_connection_send_message_with_reply_sync", "__NSXPCCONNECTION_IS_WAITING_FOR_A_SYNCHRONOUS_REPLY__"]),
        ("modal-ui", ["runModalForWindow", "CFUserNotificationReceiveResponse"])
    ]
    return categories.compactMap { name, symbols in symbols.contains(where: graph.contains) ? name : nil }
}
func readOnlyControlCategories(_ labels: [String]) -> [String] {
    let text = Set(labels.map { canonicalText($0).lowercased() })
    let controls = [("backend", ["backend", "backend:"]), ("refresh", ["refresh"]),
                    ("apple", ["apple", "apple power sources"]), ("managed", ["managed", "managed reader"])]
    return controls.compactMap { name, expected in expected.contains(where: text.contains) ? name : nil }
}
func canonicalText(_ text: String) -> String {
    text.replacingOccurrences(of: "“", with: "\"")
        .replacingOccurrences(of: "”", with: "\"")
        .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
}
// English native strings: CoreServicesUIAgent.app/Contents/Resources/Quarantine.loctable.
// These accessories are classified only and are never pressed.
let informationalButtons: Set<String> = ["Show Disk Image", "Show in Finder", "Show Source", "Show Application", "Show Web Page", "Help"]
let notarizedDetail = "Apple checked it for malicious software and none was detected."
func ordinaryHeadlinePresent(labels: [String], names: Set<String>) -> Bool {
    let message = canonicalText(labels.joined(separator: " "))
    return names.contains { name in
        ["an app", "an application"].contains { kind in
            [" downloaded", " that was downloaded"].contains { variant in
                message.range(of: "\"\(name)\" is \(kind)\(variant) from the Internet. Are you sure you want to open it?", options: .caseInsensitive) != nil
            }
        }
    }
}
func chromeButton(subrole: String?, label: String) -> Bool {
    let labels: [String: Set<String>] = ["AXCloseButton": ["", "close", "close button"],
        "AXMinimizeButton": ["", "minimize", "minimize button"], "AXZoomButton": ["", "zoom", "zoom button"],
        "AXFullScreenButton": ["", "full screen", "enter full screen", "exit full screen"]]
    return labels[subrole ?? ""]?.contains(label.lowercased()) == true
}
func safeButtonDiagnostic(_ buttons: [String]) -> String {
    let allowed = informationalButtons.union(["Open", "Cancel", "Move to Trash", "Open Anyway", "Allow", "Don't Allow", "Deny", "OK"])
    let counts = Dictionary(buttons.map { (allowed.contains($0) ? $0 : ($0.isEmpty ? "empty" : "unknown"), 1) }, uniquingKeysWith: +)
    return counts.keys.sorted().map { "\($0)=\(counts[$0]!)" }.joined(separator: ",")
}
func firstOpenDecision(labels: [String], buttons: [String], complete: Bool,
                       names: Set<String>, verifiedNotarizedDownload: Bool = false) -> FirstOpenDecision {
    guard complete else { return .incompleteTree }
    guard buttons.filter({ $0 == "Open" }).count == 1, buttons.filter({ $0 == "Cancel" }).count == 1,
          Set(buttons).count == buttons.count,
          Set(buttons).subtracting(["Open", "Cancel"]).isSubset(of: informationalButtons) else { return .unexpectedButtons }
    let message = canonicalText(labels.joined(separator: " "))
    let lower = message.lowercased()
    let forbidden = ["cannot", "can't", "malware", "damaged", "unidentified developer", "open anyway",
                     "permission", "password", "privacy", "will harm", "administrator", "app group", "access data", "override", "not verified",
                     "not able to verify", "could not verify", "malicious software was detected", "malicious software detected",
                     "app management", "full disk access", "allow access", "wants to access", "would like to access", "authentication"]
    guard !forbidden.contains(where: { lower.contains($0) }), ordinaryHeadlinePresent(labels: labels, names: names) else { return .unexpectedMessage }
    if buttons.count > 2 {
        guard verifiedNotarizedDownload, message.contains(notarizedDetail) else { return .unexpectedMessage }
    }
    return .eligible
}
func automaticConfirmationAllowed(environment: [String: String], runID: String,
                                  baselineWindowCount: Int, candidates: Int) -> Bool {
    environment["GITHUB_ACTIONS"] == "true" && environment["RUNNER_ENVIRONMENT"] == "github-hosted"
        && environment["GITHUB_RUN_ID"] == runID && baselineWindowCount == 0 && candidates == 1
}
// URL equality includes representation details. Bind acceptance to the verified
// directory and executable resources instead; never accept only a bundle ID/name.
struct ResourceIdentity: Equatable {
    let device: dev_t
    let inode: ino_t
}
struct LaunchReceipt {
    let app: NSRunningApplication?
    let failed: Bool
    let error: String
    let callbackOnMain: Bool
}
final class LaunchResult: @unchecked Sendable {
    private let lock = NSLock()
    private var receipt: LaunchReceipt?
    func record(app: NSRunningApplication?, error: Error?) {
        var classification = "none"
        if let error = error as NSError? {
            let domain = error.domain == NSOSStatusErrorDomain ? "OSStatus" : (error.domain == NSCocoaErrorDomain ? "Cocoa" : "other")
            classification = "\(domain):\(error.code)"
        }
        let value = LaunchReceipt(app: app, failed: error != nil || app == nil,
                                  error: classification, callbackOnMain: Thread.isMainThread)
        lock.lock()
        receipt = value
        lock.unlock()
    }
    func snapshot() -> LaunchReceipt? {
        lock.lock()
        defer { lock.unlock() }
        return receipt
    }
}
func resourceIdentity(_ url: URL?, directory: Bool) -> ResourceIdentity? {
    guard let url, url.isFileURL else { return nil }
    var status = stat()
    guard lstat(url.path, &status) == 0,
          status.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG) else { return nil }
    return ResourceIdentity(device: status.st_dev, inode: status.st_ino)
}
func sameResource(_ url: URL?, as identity: ResourceIdentity?, directory: Bool) -> Bool {
    guard let identity else { return false }
    return resourceIdentity(url, directory: directory) == identity
}
func runResourceTests() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("ups-identity-fixture-" + UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: root) }
    let beforeCreation = root.appendingPathComponent("Synthetic.app")
    try fm.createDirectory(at: beforeCreation, withIntermediateDirectories: false)
    let withDirectoryHint = URL(fileURLWithPath: beforeCreation.path, isDirectory: true)
    let withoutDirectoryHint = URL(fileURLWithPath: beforeCreation.path, isDirectory: false)
    let identity = resourceIdentity(beforeCreation, directory: true)
    precondition(identity != nil)
    precondition(sameResource(withDirectoryHint, as: identity, directory: true))
    precondition(sameResource(withoutDirectoryHint, as: identity, directory: true))
    precondition(withoutDirectoryHint.standardizedFileURL != withDirectoryHint.standardizedFileURL,
                 "fixture must exercise unequal URL representations for the same directory")
    let other = root.appendingPathComponent("Wrong.app", isDirectory: true)
    try fm.createDirectory(at: other, withIntermediateDirectories: false)
    precondition(!sameResource(other, as: identity, directory: true))
    let link = root.appendingPathComponent("Link.app", isDirectory: false)
    try fm.createSymbolicLink(at: link, withDestinationURL: beforeCreation)
    precondition(!sameResource(link, as: identity, directory: true), "final-component symlinks must be rejected")
    precondition(!sameResource(URL(fileURLWithPath: link.path, isDirectory: true), as: identity, directory: true))
    precondition(!sameResource(root.appendingPathComponent("Missing.app"), as: identity, directory: true))
    let executable = root.appendingPathComponent("inert-file")
    try Data("synthetic, never executed".utf8).write(to: executable)
    precondition(!sameResource(executable, as: identity, directory: true))
    try fm.moveItem(at: beforeCreation, to: root.appendingPathComponent("Retained.app", isDirectory: true))
    try fm.createDirectory(at: beforeCreation, withIntermediateDirectories: false)
    precondition(!sameResource(beforeCreation, as: identity, directory: true), "same path with a replaced directory must fail")
    print("PASS: 10 synthetic resource-identity checks; disposable directories and inert files only.")
}
func runLaunchReceiptTests() {
    let result = LaunchResult()
    let ready = DispatchSemaphore(value: 0)
    precondition(result.snapshot() == nil)
    DispatchQueue.global().async {
        result.record(app: nil, error: NSError(domain: NSOSStatusErrorDomain, code: -50,
                                               userInfo: [NSLocalizedDescriptionKey: "synthetic private detail"]))
        ready.signal()
    }
    precondition(ready.wait(timeout: .now() + 2) == .success, "concurrent callback must not need main-queue draining")
    precondition(result.snapshot()?.error == "OSStatus:-50", "receipt must retain only safe error classification")
    precondition(result.snapshot()?.callbackOnMain == false)
    print("PASS: 4 concurrent launch-receipt checks; no UI or app launch performed.")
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
func runAccessoryPolicyTests() {
    let names: Set<String> = ["Synthetic App"]
    let headline = "“Synthetic App” is an app that was downloaded from the Internet. Are you sure you want to open it?"
    let labels = [headline, notarizedDetail]
    func decide(_ texts: [String] = [], _ buttons: [String] = ["Cancel", "Open"], verified: Bool = false) -> FirstOpenDecision {
        firstOpenDecision(labels: texts.isEmpty ? labels : texts, buttons: buttons, complete: true, names: names, verifiedNotarizedDownload: verified)
    }
    precondition(decide() == .eligible)
    for extra in informationalButtons {
        precondition(decide([], ["Cancel", "Open", extra]) == .unexpectedMessage, "accessories must be disabled by default")
        precondition(decide([], ["Cancel", "Open", extra], verified: true) == .eligible)
    }
    precondition(decide([headline], ["Cancel", "Open", "Help"], verified: true) == .unexpectedMessage)
    precondition(decide([], ["Cancel", "Open", "Open"], verified: true) == .unexpectedButtons)
    precondition(decide([], ["Cancel", "Open", "Help", "Help"], verified: true) == .unexpectedButtons)
    for extra in ["Open Anyway", "Move to Trash", "Allow", "OK", "", "Unknown"] {
        precondition(decide([], ["Cancel", "Open", extra], verified: true) == .unexpectedButtons)
    }
    for adverse in ["Privacy permission", "Administrator password", "App group access data", "Malware detected", "Override security"] {
        precondition(decide(labels + [adverse], verified: true) == .unexpectedMessage)
    }
    precondition(decide([headline.replacingOccurrences(of: "Synthetic App", with: "Other App"), notarizedDetail], verified: true) == .unexpectedMessage)
    precondition(chromeButton(subrole: "AXCloseButton", label: "close"))
    precondition(!chromeButton(subrole: "AXCloseButton", label: "Allow"))
    precondition(!chromeButton(subrole: "AXUnknownButton", label: ""))
    precondition(safeButtonDiagnostic(["Open", "sensitive text", ""]) == "Open=1,empty=1,unknown=1")
    print("PASS: 32 synthetic native-dialog accessory, chrome, adverse-prompt and redaction checks.")
}
if CommandLine.arguments == [CommandLine.arguments[0], "--self-test"] {
    precondition(canonicalAppleIdentifier("com.apple.CoreServices.UIAgent") == "com.apple.coreservices.uiagent")
    precondition(safeWindowClassification(labels: ["Synthetic app group access"], buttons: []) == "app-group-access")
    precondition(safeWindowClassification(labels: ["Privacy permission"], buttons: ["Don't Allow"]) == "permission-or-privacy")
    precondition(safeWindowClassification(labels: ["Synthetic downloaded from the Internet"], buttons: ["Cancel", "Open"]) == "internet-open-question")
    precondition(safeWindowClassification(labels: ["private arbitrary text"], buttons: []) == "unclassified")
    precondition(sampleCategories("Call graph:\n containerURLForSecurityApplicationGroupIdentifier xpc_connection_send_message_with_reply_sync\nBinary Images:\n TCCAccess") == ["app-group-container", "synchronous-ipc"])
    precondition(sampleCategories("private arbitrary detail").isEmpty)
    precondition(readOnlyControlCategories(["Backend", "Refresh", "private-path"]) == ["backend", "refresh"])
    precondition(readOnlyControlCategories(["Refresh secret unrelated sentence"]).isEmpty)
    print("PASS: 9 synthetic diagnostic redaction/classification checks; no UI or process inspection.")
    runPolicyTests()
    runAccessoryPolicyTests()
    runLaunchReceiptTests()
    do { try runResourceTests() }
    catch { fputs("FAIL: could not complete disposable resource-identity fixtures.\n", stderr); exit(1) }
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
let runDirectory = manager.homeDirectoryForCurrentUser
    .appendingPathComponent("Applications/UPS Monitor Verification-\(runID)", isDirectory: true)
let destination = runDirectory.appendingPathComponent("UPS Monitor.app", isDirectory: true)
let sourceDirectoryIdentity = resourceIdentity(source, directory: true)
let sourceExecutableIdentity = resourceIdentity(bundle.executableURL, directory: false)
var installedDirectoryIdentity: ResourceIdentity?
var installedExecutableIdentity: ResourceIdentity?
func isExactInstalledApp(_ app: NSRunningApplication) -> Bool {
    app.bundleIdentifier == appID
        && sameResource(app.bundleURL, as: installedDirectoryIdentity, directory: true)
        && sameResource(app.executableURL, as: installedExecutableIdentity, directory: false)
}
func locationClass(_ url: URL?, directory: Bool = true) -> String {
    guard let url else { return "missing" }
    if sameResource(url, as: directory ? installedDirectoryIdentity : installedExecutableIdentity, directory: directory) { return "installed-resource" }
    if sameResource(url, as: directory ? sourceDirectoryIdentity : sourceExecutableIdentity, directory: directory) { return "mounted-source-resource" }
    if url.path.contains("/AppTranslocation/") { return "translocation-unverified" }
    return manager.fileExists(atPath: url.path) ? "other" : "missing"
}
do { try manager.createDirectory(at: runDirectory.deletingLastPathComponent(), withIntermediateDirectories: true) }
catch { fputs("FAIL: could not create the unique installation directory.\n", stderr); exit(1) }
guard mkdir(runDirectory.path, 0o700) == 0,
      let ownedParent = resourceIdentity(runDirectory, directory: true) else {
    fputs("FAIL: could not reserve an unused test directory.\n", stderr); exit(1)
}
func removeRunInstallation() {
    guard sameResource(runDirectory, as: ownedParent, directory: true) else { return }
    if sameResource(destination, as: installedDirectoryIdentity, directory: true) {
        try? manager.removeItem(at: destination)
    }
    let metadata = runDirectory.appendingPathComponent(".DS_Store", isDirectory: false)
    if resourceIdentity(metadata, directory: false) != nil { _ = unlink(metadata.path) }
    if rmdir(runDirectory.path) != 0 {
        fputs("CLEANUP_INCOMPLETE: residual files retained for disposable runner teardown.\n", stderr)
    }
}
func failInstalled(_ message: String, app explicitApp: NSRunningApplication? = nil) -> Never {
    fputs("FAIL: \(message)\n", stderr)
    let matches = NSRunningApplication.runningApplications(withBundleIdentifier: appID)
    if matches.contains(where: { !$0.isTerminated && !isExactInstalledApp($0) }) {
        fputs("CLEANUP_INCOMPLETE: a process of unverified origin was left for hosted runner teardown.\n", stderr)
    }
    let app = explicitApp.flatMap { isExactInstalledApp($0) ? $0 : nil }
        ?? matches.first(where: isExactInstalledApp)
    if let app, !app.isTerminated {
        _ = app.terminate()
        let deadline = Date().addingTimeInterval(10)
        while !app.isTerminated && Date() < deadline { tick() }
    }
    if app == nil || app!.isTerminated { removeRunInstallation() }
    exit(1)
}
func runTool(_ process: Process, failure: String, timeout: TimeInterval = 90,
             unavailableStatus: Int32? = nil) {
    do { try process.run() }
    catch { failInstalled(failure) }
    let deadline = Date().addingTimeInterval(timeout)
    guard finishTool(process, by: deadline) else { failInstalled("timeout: " + failure) }
    if let unavailableStatus, process.terminationStatus == unavailableStatus {
        print("Visible GUI at installation boundary: " + visibleWindowDiagnostic())
        removeRunInstallation()
        fputs("INSTALLATION_UNAVAILABLE: normal Finder transfer was unavailable; product launch was not tested.\n", stderr)
        exit(unavailableStatus)
    }
    guard process.terminationStatus == 0 else { failInstalled(failure + " (tool status \(process.terminationStatus))") }
}
let finderCopy = Process()
finderCopy.executableURL = URL(fileURLWithPath: "/usr/bin/swift")
finderCopy.arguments = ["scripts/finder-copy-verified-app.swift", source.path, destination.path, runID]
runTool(finderCopy, failure: "Finder could not install the verified app copy", timeout: 90, unavailableStatus: 21)
installedDirectoryIdentity = resourceIdentity(destination, directory: true)
// Finder must preserve download provenance. Do not rewrite its quarantine flags:
// doing so would change the recipient installation semantics under observation.
let quarantineLength = getxattr(destination.path, "com.apple.quarantine", nil, 0, 0, XATTR_NOFOLLOW)
guard quarantineLength > 0, quarantineLength <= 4096 else {
    failInstalled("Finder-installed app does not expose bounded download quarantine metadata")
}
var quarantineBytes = [UInt8](repeating: 0, count: quarantineLength)
let quarantineRead = quarantineBytes.withUnsafeMutableBytes {
    getxattr(destination.path, "com.apple.quarantine", $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
}
guard quarantineRead == quarantineLength,
      let quarantineText = String(bytes: quarantineBytes, encoding: .utf8),
      let flagText = quarantineText.split(separator: ";").first,
      flagText.count == 4, let quarantineFlags = UInt16(flagText, radix: 16), quarantineFlags & 1 == 1 else {
    failInstalled("Finder-installed app download quarantine metadata is invalid")
}
guard quarantineFlags & 0x0040 == 0 else {
    print("Finder transfer returned an app already marked approved (flags=\(flagText)).")
    failInstalled("unapproved first launch could not be exercised")
}
print("PASS: Finder-installed app retains unapproved download quarantine (flags=\(flagText)).")
let verifier = Process()
verifier.executableURL = URL(fileURLWithPath: "/bin/bash")
verifier.arguments = ["scripts/verify-distribution-app.sh", "--in-notarized-dmg", destination.path]
runTool(verifier, failure: "installed app signature, inventory or Gatekeeper verification failed")
installedDirectoryIdentity = resourceIdentity(destination, directory: true)
installedExecutableIdentity = resourceIdentity(Bundle(url: destination)?.executableURL, directory: false)
guard installedDirectoryIdentity != nil, installedExecutableIdentity != nil else {
    failInstalled("verified installed directory or executable resource identity is unavailable")
}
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
let promptOwners = ["com.apple.coreservices.uiagent", "com.apple.usernotificationcenter", "com.apple.securityagent"]
func isAppleSigned(_ service: NSRunningApplication) -> Bool {
    var code: SecCode?
    var requirement: SecRequirement?
    let attributes = [kSecGuestAttributePid as String: NSNumber(value: service.processIdentifier)] as CFDictionary
    guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess,
          let code,
          SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess,
          let requirement else { return false }
    return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
}
func trustedPromptOwner(_ service: NSRunningApplication) -> Bool {
    guard let identifier = service.bundleIdentifier, promptOwners.contains(canonicalAppleIdentifier(identifier)) else { return false }
    return isAppleSigned(service)
}
func visibleWindowDiagnostic() -> String {
    let knownOwners = ["com.apple.finder"] + promptOwners
    let frontmost = NSWorkspace.shared.frontmostApplication
    let category: String
    if let frontmost, let id = frontmost.bundleIdentifier, id.lowercased().hasPrefix("com.apple."), isAppleSigned(frontmost) {
        category = canonicalAppleIdentifier(id)
    } else { category = frontmost == nil ? "none" : "other" }
    guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
        return "frontmost=\(category), visible-window-count=unknown"
    }
    var counts = Dictionary(uniqueKeysWithValues: knownOwners.map { ($0, 0) })
    var other = 0
    var owners = [String: Int]()
    for window in windows {
        if let pid = window[kCGWindowOwnerPID as String] as? pid_t {
            let app = NSRunningApplication(processIdentifier: pid)
            let identifier = app?.bundleIdentifier.map(canonicalAppleIdentifier)
            let label: String
            if let app, let identifier, identifier.hasPrefix("com.apple."), isAppleSigned(app) { label = identifier }
            else if let app, isExactInstalledApp(app) { label = "exact-target" }
            else { label = "other" }
            owners["pid=\(pid):\(label)", default: 0] += 1
        }
        guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
              let owner = NSRunningApplication(processIdentifier: pid), let id = owner.bundleIdentifier,
              knownOwners.contains(canonicalAppleIdentifier(id)), isAppleSigned(owner) else { other += 1; continue }
        counts[canonicalAppleIdentifier(id), default: 0] += 1
    }
    return "frontmost=\(category), visible-window-count=\(windows.count), known-owner-counts=\(knownOwners.map { "\($0):\(counts[$0, default: 0])" }.joined(separator: ",")), other-owner-count=\(other), owners=\(owners.keys.sorted().map { "\($0):\(owners[$0]!)" }.joined(separator: ";"))"
}
func discoveredApplications() -> [NSRunningApplication] {
    var apps = Dictionary(NSWorkspace.shared.runningApplications.map { ($0.processIdentifier, $0) }, uniquingKeysWith: { first, _ in first })
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    for window in windows {
        if let pid = window[kCGWindowOwnerPID as String] as? pid_t, let app = NSRunningApplication(processIdentifier: pid) { apps[pid] = app }
    }
    return apps.values.sorted { $0.processIdentifier < $1.processIdentifier }
}
struct PromptWindow {
    let pid: pid_t
    let window: AXUIElement
    let labels: [String]
    let buttons: [(String, AXUIElement)]
    let complete: Bool
    let chromeButtonCount: Int
    let helpSubroleCount: Int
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
func scanPromptWindows(until deadline: ContinuousClock.Instant, diagnosticOnly: Bool = false) -> PromptScan {
    var result = PromptScan()
    guard AXIsProcessTrusted() else { result.complete = false; return result }
    let services = discoveredApplications().sorted {
        if diagnosticOnly && isExactInstalledApp($0) != isExactInstalledApp($1) { return isExactInstalledApp($0) }
        return $0.processIdentifier < $1.processIdentifier
    }
    for service in services {
        let isPromptOwner = promptOwners.contains(canonicalAppleIdentifier(service.bundleIdentifier ?? ""))
        let isDiagnosticOwner = diagnosticOnly && (isExactInstalledApp(service) ||
            (service.bundleIdentifier?.lowercased().hasPrefix("com.apple.") == true && isAppleSigned(service)))
        guard isPromptOwner || isDiagnosticOwner else { continue }
        guard clock.now < deadline else { result.complete = false; break }
        guard isDiagnosticOwner || trustedPromptOwner(service) else { result.complete = false; continue }
        result.owners.append(isExactInstalledApp(service) ? "exact-target" : canonicalAppleIdentifier(service.bundleIdentifier ?? "unknown"))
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
            var chromeButtonCount = 0
            var helpSubroleCount = 0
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
                let subrole = attribute(element, kAXSubroleAttribute as CFString) as? String
                if ["AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXComboBox"].contains(role ?? "") {
                    // Fail closed on forms or consent controls; never read secure/form values.
                    buttons.append(("unsupported-interactive-control", element))
                    continue
                }
                let value = attribute(element, kAXValueAttribute as CFString) as? String ?? ""
                let description = attribute(element, kAXDescriptionAttribute as CFString) as? String ?? ""
                var buttonIndex = inheritedButton
                if role == "AXButton" {
                    let label = title.isEmpty ? description : title
                    if chromeButton(subrole: subrole, label: label) {
                        chromeButtonCount += 1
                        // Chrome contributes neither action candidates nor message labels.
                        continue
                    }
                    buttonIndex = buttons.count
                    if subrole == "AXHelpButton" { helpSubroleCount += 1 }
                    let helpLabel = subrole == "AXHelpButton" && ["", "help", "help button"].contains(label.lowercased())
                    buttons.append((helpLabel ? "Help" : label, element))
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
                                               labels: labels, buttons: buttons, complete: complete,
                                               chromeButtonCount: chromeButtonCount, helpSubroleCount: helpSubroleCount))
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
print("Visible GUI baseline: " + visibleWindowDiagnostic())
// NSWorkspace is the normal LaunchServices path; no direct executable launch or override flags.
let launchResult = LaunchResult()
print("Starting normal LaunchServices open on the quarantined, verified installation.")
let openConfiguration = NSWorkspace.OpenConfiguration()
openConfiguration.allowsRunningApplicationSubstitution = false
NSWorkspace.shared.openApplication(at: destination, configuration: openConfiguration) { app, error in
    // Capture on AppKit's concurrent callback queue, without depending on main-queue scheduling.
    launchResult.record(app: app, error: error)
}
var launched: NSRunningApplication?
let launchDeadline = clock.now.advanced(by: .seconds(60))
var confirmed = false
var confirmationAttempted = false
var lastDiagnostic = ""
var lastProcessDiagnostic = ""
var observedCallback = false
func callbackDiagnostic(_ receipt: LaunchReceipt) -> String {
    "app-present=\(receipt.app != nil), pid=\(receipt.app?.processIdentifier ?? 0), location=\(locationClass(receipt.app?.bundleURL)), executable=\(locationClass(receipt.app?.executableURL, directory: false)), finished=\(receipt.app?.isFinishedLaunching ?? false), callback-on-main=\(receipt.callbackOnMain), error=\(receipt.error)"
}
while (launched == nil || launchResult.snapshot() == nil) && clock.now < launchDeadline {
    let processes = NSRunningApplication.runningApplications(withBundleIdentifier: appID)
    launched = processes.first { $0.isFinishedLaunching && isExactInstalledApp($0) }
    let processDiagnostic = processes.map { app in
        "pid=\(app.processIdentifier), bundle=\(locationClass(app.bundleURL)), executable=\(locationClass(app.executableURL, directory: false)), finished=\(app.isFinishedLaunching), activation-policy=\(app.activationPolicy.rawValue), active=\(app.isActive), hidden=\(app.isHidden), terminated=\(app.isTerminated)"
    }.sorted().joined(separator: "; ")
    if processDiagnostic != lastProcessDiagnostic {
        print("Matching process observation: " + processDiagnostic)
        lastProcessDiagnostic = processDiagnostic
    }
    if let receipt = launchResult.snapshot(), !observedCallback {
        observedCallback = true
        print("LaunchServices callback: " + callbackDiagnostic(receipt))
        if receipt.failed { failInstalled("LaunchServices returned an error (\(receipt.error))") }
    }
    if !confirmationAttempted {
        let scan = scanPromptWindows(until: min(launchDeadline, clock.now.advanced(by: .seconds(3))))
        let decisions = scan.windows.map {
            firstOpenDecision(labels: $0.labels, buttons: $0.buttons.map { $0.0 }, complete: $0.complete, names: acceptedNames, verifiedNotarizedDownload: true)
        }
        let eligible = scan.windows.indices.filter { decisions[$0] == .eligible }
        // Log only policy categories, counts and fixed Apple identifiers. Never AX text or paths.
        let facts = scan.windows.map { window in
            "buttons={\(safeButtonDiagnostic(window.buttons.map { $0.0 }))}:chrome-count=\(window.chromeButtonCount):help-subrole-count=\(window.helpSubroleCount):ordinary-exact-name-headline=\(ordinaryHeadlinePresent(labels: window.labels, names: acceptedNames)):positive-apple-notarized-detail=\(canonicalText(window.labels.joined(separator: " ")).contains(notarizedDetail))"
        }.joined(separator: ";")
        let diagnostic = "owners=\(scan.owners.sorted().joined(separator: ",")), windows=\(scan.windows.count), complete=\(scan.complete), decisions=\(decisions.map { $0.rawValue }.joined(separator: ",")), facts=\(facts)"
        if diagnostic != lastDiagnostic { print("First-open observation: " + diagnostic); lastDiagnostic = diagnostic }
        let confirmationTargets = NSRunningApplication.runningApplications(withBundleIdentifier: appID)
        if scan.complete, scan.windows.count == 1,
           confirmationTargets.count == 1, let confirmationTarget = confirmationTargets.first, isExactInstalledApp(confirmationTarget),
           automaticConfirmationAllowed(environment: ProcessInfo.processInfo.environment, runID: runID,
                                        baselineWindowCount: baselineCount, candidates: eligible.count),
           let index = eligible.first {
            let candidate = scan.windows[index]
            // Re-read the same window and button immediately before the single action.
            let fresh = scanPromptWindows(until: min(launchDeadline, clock.now.advanced(by: .seconds(3))))
            if fresh.complete, fresh.windows.count == 1, let current = fresh.windows.first,
               isExactInstalledApp(confirmationTarget), !confirmationTarget.isTerminated,
               current.pid == candidate.pid, CFEqual(current.window, candidate.window),
               firstOpenDecision(labels: current.labels, buttons: current.buttons.map { $0.0 },
                                 complete: current.complete, names: acceptedNames, verifiedNotarizedDownload: true) == .eligible,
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
let exactMatches = runningMatches.filter { isExactInstalledApp($0) }
let receipt = launchResult.snapshot()
if let receipt, !observedCallback { print("LaunchServices callback: " + callbackDiagnostic(receipt)) }
print("Visible GUI final: " + visibleWindowDiagnostic())
if receipt == nil || exactMatches.contains(where: { !$0.isFinishedLaunching }) {
    // Read-only, bounded diagnosis. These windows are never fed to the press policy.
    let diagnostic = scanPromptWindows(until: clock.now.advanced(by: .seconds(5)), diagnosticOnly: true)
    let windowClasses = diagnostic.windows.map { window in
        "pid=\(window.pid):\(safeWindowClassification(labels: window.labels, buttons: window.buttons.map { $0.0 })):complete=\(window.complete)"
    }
    let targetPIDs = Set(exactMatches.map { $0.processIdentifier })
    print("Stalled launch AX: complete=\(diagnostic.complete), target-window-count=\(diagnostic.windows.filter { targetPIDs.contains($0.pid) }.count), owners=\(diagnostic.owners.joined(separator: ",")), windows=\(windowClasses.joined(separator: ";"))")
    if ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"] == "github-hosted",
       ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
       exactMatches.count == 1, let target = exactMatches.first, isExactInstalledApp(target), !target.isTerminated {
        // The raw sample stays in a private disposable directory, never in CI artifacts/logs.
        let directory = manager.temporaryDirectory.appendingPathComponent("ups-launch-sample-" + UUID().uuidString)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            defer { try? manager.removeItem(at: directory) }
            let output = directory.appendingPathComponent("sample.txt")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
            process.arguments = [String(target.processIdentifier), "1", "10", "-file", output.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            // Revalidate the exact verified process immediately before sampling it.
            guard isExactInstalledApp(target), !target.isTerminated else { throw CocoaError(.fileReadNoSuchFile) }
            try process.run()
            let completed = finishTool(process, by: Date().addingTimeInterval(5))
            if completed, process.terminationStatus == 0,
               let size = (try? manager.attributesOfItem(atPath: output.path)[.size]) as? NSNumber,
               size.intValue <= 2_000_000, let text = try? String(contentsOf: output, encoding: .utf8) {
                print("Stalled exact-target sample: categories=\(sampleCategories(text).joined(separator: ",")); categories are observations, not a causal diagnosis.")
            } else { print("Stalled exact-target sample: unavailable-or-bounded-out.") }
        } catch { print("Stalled exact-target sample: unavailable.") }
    }
}
print("Launch observation: normal first-open dialog confirmed=\(confirmed), confirmation-attempted=\(confirmationAttempted), Accessibility available=\(AXIsProcessTrusted()), LaunchServices completion=\(receipt != nil), error=\(receipt?.error ?? "none"), matching-bundle-processes=\(runningMatches.count), exact-resource-processes=\(exactMatches.count), exact-resource-finished=\(exactMatches.filter { $0.isFinishedLaunching }.count).")
guard let receipt, !receipt.failed, let completionApp = receipt.app,
      isExactInstalledApp(completionApp), completionApp.processIdentifier == launched?.processIdentifier else {
    failInstalled("normal LaunchServices open did not complete successfully", app: launched)
}
guard let app = launched, app.bundleIdentifier == appID,
      isExactInstalledApp(app),
      app.processIdentifier > 0 else {
    failInstalled("normal launch did not yield the exact installed app PID")
}
print("PASS: normal launch observed for exact installed bundle; PID \(app.processIdentifier).")
// Additional observation, not an acceptance gate: no control is clicked.
let windowObservationDeadline = clock.now.advanced(by: .seconds(5))
var targetWindows = [PromptWindow]()
var targetScanComplete = false
repeat {
    let scan = scanPromptWindows(until: min(windowObservationDeadline, clock.now.advanced(by: .seconds(2))), diagnosticOnly: true)
    targetWindows = scan.windows.filter { $0.pid == app.processIdentifier }
    targetScanComplete = scan.complete
    if !targetWindows.isEmpty { break }
    tick(0.2)
} while clock.now < windowObservationDeadline
let visibleTargetWindows = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).filter {
    ($0[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier
}.count
let exposedControls = readOnlyControlCategories(targetWindows.flatMap { $0.labels + $0.buttons.map { $0.0 } })
let unexposedControls = ["backend", "refresh", "apple", "managed"].filter { !exposedControls.contains($0) }
print("Launched exact-target UI observation: visible-CG-window-count=\(visibleTargetWindows), AX-window-count=\(targetWindows.count), AX-scan-complete=\(targetScanComplete), exposed-read-only-control-categories=\(exposedControls.joined(separator: ",")), not-exposed-categories=\(unexposedControls.joined(separator: ",")); rendering/usability beyond these observations is not established.")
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
removeRunInstallation()
guard !manager.fileExists(atPath: runDirectory.path) else {
    fputs("FAIL: run-specific installation cleanup was incomplete.\n", stderr); exit(1)
}
print("PASS: app quit normally and the run-specific installation was removed.")
