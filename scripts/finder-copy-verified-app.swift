import AppKit
import ApplicationServices
import Darwin
import Foundation
import Security

// The caller verifies the mounted app and owns the new parent and its cleanup.
// Only Finder's ordinary Paste Item is exercised; no filesystem-copy fallback,
// keyboard events, Apple Events, TCC requests or security-setting changes.
var failureCleanup: (() -> Void)?
func fail(_ category: String, _ code: Int32) -> Never {
    failureCleanup?()
    fputs("\(category): native Finder copy not qualified; repeat on a clean Mac with a human GUI if access is unavailable.\n", stderr)
    exit(code)
}
struct Identity: Equatable { let device: dev_t; let inode: ino_t }
func resourceIdentity(_ path: String, kind: mode_t) -> Identity? {
    var status = stat()
    guard lstat(path, &status) == 0, status.st_mode & S_IFMT == kind else { return nil }
    return Identity(device: status.st_dev, inode: status.st_ino)
}
func directoryIdentity(_ path: String) -> Identity? { resourceIdentity(path, kind: S_IFDIR) }
func fileURL(_ value: CFTypeRef?) -> URL? {
    guard let value else { return nil }
    // Finder exposes AXURL as CFURL, not always the AXDocument string used by
    // document apps. Never treat a remote URL or arbitrary text as a file URL.
    let url: URL?
    if CFGetTypeID(value) == CFURLGetTypeID() { url = value as? URL }
    else if let text = value as? String { url = URL(string: text) }
    else { return nil }
    guard let url, url.isFileURL, url.host == nil || url.host == "localhost" else { return nil }
    return url
}
func urlIdentifies(_ value: CFTypeRef?, expected: URL, identity: Identity?, kind: mode_t) -> Bool {
    guard let identity, let url = fileURL(value),
          url.resolvingSymlinksInPath().path == expected.resolvingSymlinksInPath().path else { return false }
    return resourceIdentity(url.path, kind: kind) == identity
}
func sameDocument(_ value: String, _ expected: URL) -> Bool {
    guard let url = URL(string: value), url.isFileURL, url.host == nil || url.host == "localhost" else { return false }
    return url.standardizedFileURL.path == expected.standardizedFileURL.path
}
func ordinaryPaste(_ title: String) -> Bool { ["Paste Item", "Paste 1 Item"].contains(title) }
func attribute(_ element: AXUIElement, _ key: CFString) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key, &value) == .success else { return nil }
    return value
}
func axElement(_ value: CFTypeRef?) -> AXUIElement? {
    guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return unsafeBitCast(value, to: AXUIElement.self)
}
func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement] ?? []
}
func boundedDescendants(_ element: AXUIElement, deadline: Date) -> [AXUIElement] {
    var result = [element]
    var index = 0
    var depths = [0]
    while index < result.count && result.count < 400 && Date() < deadline {
        let current = result[index]
        let depth = depths[index]
        index += 1
        guard depth < 8 else { continue }
        for child in children(current) {
            guard result.count < 400, Date() < deadline else { break }
            if !result.contains(where: { CFEqual($0, child) }) {
                result.append(child); depths.append(depth + 1)
            }
        }
    }
    return result
}
// Finder does not consistently expose AXDocument. Real Finder observation shows
// AXURL/CFURL on the folder's path-bar descendant instead. Bind that URL to the
// expected directory inode and exact window title. If the path bar is hidden,
// accept only a positively selected unique, run-owned inert marker in this folder.
func selectedMarkerInWindow(_ window: AXUIElement, parent: URL, identity: Identity?,
                            marker: URL, markerIdentity: Identity?) -> Bool {
    guard attribute(window, kAXTitleAttribute as CFString) as? String == parent.lastPathComponent,
          let identity, directoryIdentity(parent.path) == identity,
          let markerIdentity,
          resourceIdentity(marker.path, kind: S_IFREG) == markerIdentity else { return false }
    let deadline = Date().addingTimeInterval(1)
    let nodes = boundedDescendants(window, deadline: deadline)
    func isMarker(_ node: AXUIElement) -> Bool {
        guard Date() < deadline else { return false }
        return urlIdentifies(attribute(node, "AXURL" as CFString), expected: marker, identity: markerIdentity, kind: S_IFREG)
            || ["AXTitle", "AXValue", "AXDescription"].contains {
                Date() < deadline && attribute(node, $0 as CFString) as? String == marker.lastPathComponent
            }
    }
    for node in nodes where Date() < deadline {
        if attribute(node, kAXSelectedAttribute as CFString) as? Bool == true && isMarker(node) { return true }
        for selected in attribute(node, kAXSelectedChildrenAttribute as CFString) as? [AXUIElement] ?? [] {
            if boundedDescendants(selected, deadline: deadline).contains(where: isMarker) { return true }
        }
    }
    return false
}
func folderWindowMatches(_ window: AXUIElement, parent: URL, identity: Identity?,
                         marker: URL? = nil, markerIdentity: Identity? = nil) -> Bool {
    guard attribute(window, kAXTitleAttribute as CFString) as? String == parent.lastPathComponent,
          let identity, directoryIdentity(parent.path) == identity else { return false }
    for key in ["AXDocument", "AXURL"] {
        if urlIdentifies(attribute(window, key as CFString), expected: parent, identity: identity, kind: S_IFDIR) { return true }
    }
    let deadline = Date().addingTimeInterval(1)
    let nodes = boundedDescendants(window, deadline: deadline)
    for node in nodes where Date() < deadline {
        if urlIdentifies(attribute(node, "AXURL" as CFString), expected: parent, identity: identity, kind: S_IFDIR) { return true }
    }
    guard let marker else { return false }
    return selectedMarkerInWindow(window, parent: parent, identity: identity, marker: marker, markerIdentity: markerIdentity)
}
// Poll content shape rather than assuming directory creation means copy complete.
// Sealed-content/signature verification remains mandatory in the caller.
func treeShape(_ root: URL) throws -> [String: String] {
    let fm = FileManager.default
    var result: [String: String] = [:]
    func visit(_ directory: URL, _ relative: String) throws {
        for item in try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            let key = relative + item.lastPathComponent
            var status = stat()
            guard lstat(item.path, &status) == 0 else { throw CocoaError(.fileReadUnknown) }
            switch status.st_mode & S_IFMT {
            case S_IFDIR:
                result[key] = "directory"
                try visit(item, key + "/")
            case S_IFREG: result[key] = "file:\(status.st_size)"
            case S_IFLNK: result[key] = "symlink:" + (try fm.destinationOfSymbolicLink(atPath: item.path))
            default: throw CocoaError(.fileReadUnknown)
            }
        }
    }
    try visit(root, "")
    return result
}
if CommandLine.arguments.dropFirst() == ["--self-test"] {
    let target = URL(fileURLWithPath: "/synthetic/UPS Monitor Verification-123")
    precondition(sameDocument("file:///synthetic/UPS%20Monitor%20Verification-123/", target))
    precondition(!sameDocument("file:///synthetic/UPS%20Monitor%20Verification-123-other/", target))
    precondition(!sameDocument("https://example.invalid/synthetic/UPS%20Monitor%20Verification-123", target))
    precondition(!sameDocument("file://other/synthetic/UPS%20Monitor%20Verification-123", target))
    precondition(ordinaryPaste("Paste Item") && ordinaryPaste("Paste 1 Item"))
    precondition(!ordinaryPaste("Move Item Here") && !ordinaryPaste("Paste 2 Items"))
    do {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ups-finder-shape-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        try Data("inert".utf8).write(to: root.appendingPathComponent("fixture.txt"))
        try fm.createSymbolicLink(atPath: root.appendingPathComponent("link").path, withDestinationPath: "fixture.txt")
        let before = try treeShape(root)
        precondition(before == ["fixture.txt": "file:5", "link": "symlink:fixture.txt"])
        try Data("changed".utf8).write(to: root.appendingPathComponent("fixture.txt"))
        let after = try treeShape(root)
        precondition(after["fixture.txt"] == "file:7")
        let identity = directoryIdentity(root.path)
        precondition(urlIdentifies(root as CFURL, expected: root, identity: identity, kind: S_IFDIR))
        precondition(urlIdentifies(root.absoluteString as CFString, expected: root, identity: identity, kind: S_IFDIR))
        precondition(!urlIdentifies(root as CFURL, expected: root, identity: Identity(device: 0, inode: 0), kind: S_IFDIR))
        precondition(!urlIdentifies(root.appendingPathComponent("link") as CFURL, expected: root, identity: identity, kind: S_IFDIR))
        precondition(fileURL("https://example.invalid/fixture" as CFString) == nil)
        precondition(fileURL("file://other/synthetic/fixture" as CFString) == nil)
    } catch { fail("FINDER_FIXTURE_FAILED", 1) }
    print("PASS: fourteen Finder policy/tree-shape/CFURL-inode checks with inert temporary text; no UI, clipboard, copy or launch.")
    exit(0)
}
let args = CommandLine.arguments
let env = ProcessInfo.processInfo.environment
guard args.count == 4, args[3].range(of: "^[0-9]+$", options: .regularExpression) != nil,
      env["GITHUB_ACTIONS"] == "true", env["RUNNER_ENVIRONMENT"] == "github-hosted",
      env["GITHUB_RUN_ID"] == args[3], let mount = env["MOUNT"] else {
    fail("FINDER_COPY_SCOPE_REJECTED", 22)
}
let fm = FileManager.default
let source = URL(fileURLWithPath: args[1]).standardizedFileURL
let destination = URL(fileURLWithPath: args[2]).standardizedFileURL
let parent = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/UPS Monitor Verification-\(args[3])")
let expectedSource = URL(fileURLWithPath: mount).appendingPathComponent("UPS Monitor.app").standardizedFileURL
let sourceID = directoryIdentity(source.path)
let parentID = directoryIdentity(parent.path)
let marker = parent.appendingPathComponent("UPS-Inert-Verification-Marker-" + UUID().uuidString + ".txt")
var markerID: Identity?
func ownedMarker() -> Bool {
    guard let markerID else { return false }
    return resourceIdentity(marker.path, kind: S_IFREG) == markerID
}
@discardableResult
func removeOwnedMarker() -> Bool {
    guard markerID != nil else { return true }
    guard ownedMarker() else { return false }
    do { try fm.removeItem(at: marker) }
    catch { return false }
    guard !fm.fileExists(atPath: marker.path) else { return false }
    markerID = nil
    return true
}
failureCleanup = {
    if !removeOwnedMarker() { fputs("CLEANUP_INCOMPLETE: owned inert marker could not be removed safely.\n", stderr) }
}
func expectedParentContents(appAllowed: Bool) -> Bool {
    guard let names = try? fm.contentsOfDirectory(atPath: parent.path) else { return false }
    var allowed: Set<String> = appAllowed ? ["UPS Monitor.app", ".DS_Store"] : [".DS_Store"]
    if ownedMarker() { allowed.insert(marker.lastPathComponent) }
    guard Set(names).isSubset(of: allowed) else { return false }
    if names.contains(".DS_Store") {
        var status = stat()
        guard lstat(parent.appendingPathComponent(".DS_Store").path, &status) == 0,
              status.st_mode & S_IFMT == S_IFREG else { return false }
    }
    return !appAllowed || names.contains("UPS Monitor.app")
}
func validResources() -> Bool {
    source.path == expectedSource.path && source.resolvingSymlinksInPath().path == source.path
        && destination.path == parent.appendingPathComponent("UPS Monitor.app").path
        && parent.resolvingSymlinksInPath().path == parent.path
        && sourceID != nil && parentID != nil
        && directoryIdentity(source.path) == sourceID && directoryIdentity(parent.path) == parentID
        && expectedParentContents(appAllowed: false)
        && !fm.fileExists(atPath: destination.path)
}
guard validResources() else { fail("FINDER_COPY_SCOPE_REJECTED", 22) }
guard let sourceShape = try? treeShape(source), !sourceShape.isEmpty else { fail("FINDER_COPY_SOURCE_UNAVAILABLE", 22) }
guard AXIsProcessTrusted() else { fail("FINDER_GUI_ACCESS_UNAVAILABLE", 21) }
func appleSigned(_ app: NSRunningApplication) -> Bool {
    var code: SecCode?
    var requirement: SecRequirement?
    guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributePid as String: NSNumber(value: app.processIdentifier)] as CFDictionary, [], &code) == errSecSuccess,
          let code, SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess,
          let requirement else { return false }
    return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
}
guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first,
      appleSigned(finder) else { fail("FINDER_GUI_ACCESS_UNAVAILABLE", 21) }
let finderAX = AXUIElementCreateApplication(finder.processIdentifier)
AXUIElementSetMessagingTimeout(finderAX, 1)
var validatedWindow: AXUIElement?
var menuTracking = false
func focusedDestination() -> Bool {
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == finder.processIdentifier else { return false }
    let focused = axElement(attribute(finderAX, kAXFocusedWindowAttribute as CFString))
    if let focused, folderWindowMatches(focused, parent: parent, identity: parentID,
                                       marker: marker, markerIdentity: markerID) {
        validatedWindow = focused
        return true
    }
    // A tracking Edit menu may temporarily remove focusedWindow. Use only the
    // same positively identified main window, with the folder anchor rechecked.
    guard focused == nil, menuTracking, let validatedWindow,
          let main = axElement(attribute(finderAX, kAXMainWindowAttribute as CFString)),
          CFEqual(main, validatedWindow) else { return false }
    return folderWindowMatches(main, parent: parent, identity: parentID,
                               marker: marker, markerIdentity: markerID)
}
func tick() { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
guard NSWorkspace.shared.open(parent) else { fail("FINDER_GUI_ACCESS_UNAVAILABLE", 21) }
let focusDeadline = Date().addingTimeInterval(10)
while !focusedDestination() && Date() < focusDeadline { tick() }
if !focusedDestination(), validResources() {
    do { try Data("Inert Finder destination identity marker. Never executed.".utf8).write(to: marker, options: .withoutOverwriting) }
    catch { fail("FINDER_MARKER_UNAVAILABLE", 21) }
    markerID = resourceIdentity(marker.path, kind: S_IFREG)
    guard ownedMarker() else { fail("FINDER_MARKER_UNAVAILABLE", 21) }
    NSWorkspace.shared.activateFileViewerSelecting([marker])
    let markerDeadline = Date().addingTimeInterval(10)
    while !focusedDestination() && Date() < markerDeadline { tick() }
}
guard focusedDestination(), validResources() else { fail("FINDER_DESTINATION_WINDOW_UNAVAILABLE", 21) }
print("PASS: focused Finder destination bound to exact folder title and \(markerID == nil ? "file-URL/inode" : "owned inert marker/inode") anchor.")
let pasteboard = NSPasteboard.general
pasteboard.clearContents()
guard pasteboard.writeObjects([source as NSURL]) else { fail("FINDER_COPY_FAILED", 22) }
let ownClipboardChange = pasteboard.changeCount
// Clear only this helper's content. Never read or erase an intervening update.
func clearOwnClipboard() {
    if pasteboard.changeCount == ownClipboardChange { pasteboard.clearContents() }
}
guard let menuBarValue = attribute(finderAX, kAXMenuBarAttribute as CFString),
      CFGetTypeID(menuBarValue) == AXUIElementGetTypeID() else {
    clearOwnClipboard(); fail("FINDER_PASTE_UNAVAILABLE", 21)
}
let menuBar = unsafeBitCast(menuBarValue, to: AXUIElement.self)
let edits = children(menuBar).filter { attribute($0, kAXTitleAttribute as CFString) as? String == "Edit" }
guard edits.count == 1, focusedDestination(), validResources(),
      AXUIElementPerformAction(edits[0], kAXPressAction as CFString) == .success else {
    clearOwnClipboard(); fail("FINDER_PASTE_UNAVAILABLE", 21)
}
menuTracking = true
let menuDeadline = Date().addingTimeInterval(3)
var pasteItems: [AXUIElement] = []
repeat {
    pasteItems = children(edits[0]).flatMap { children($0) }.filter {
        ordinaryPaste(attribute($0, kAXTitleAttribute as CFString) as? String ?? "")
            && attribute($0, kAXEnabledAttribute as CFString) as? Bool == true
    }
    if pasteItems.count == 1 { break }
    tick()
} while Date() < menuDeadline
guard pasteItems.count == 1, focusedDestination(), validResources(),
      pasteboard.changeCount == ownClipboardChange,
      attribute(pasteItems[0], kAXEnabledAttribute as CFString) as? Bool == true,
      AXUIElementPerformAction(pasteItems[0], kAXPressAction as CFString) == .success else {
    clearOwnClipboard(); fail("FINDER_PASTE_UNAVAILABLE", 21)
}
menuTracking = false
let copyDeadline = Date().addingTimeInterval(45)
var shapeMatchedAt: Date?
var completed = false
while Date() < copyDeadline {
    if directoryIdentity(destination.path) != nil, (try? treeShape(destination)) == sourceShape {
        if shapeMatchedAt == nil { shapeMatchedAt = Date() }
        if Date().timeIntervalSince(shapeMatchedAt!) >= 1 { completed = true; break }
    } else { shapeMatchedAt = nil }
    tick()
}
clearOwnClipboard()
guard completed, directoryIdentity(source.path) == sourceID, directoryIdentity(parent.path) == parentID,
      directoryIdentity(destination.path) != nil,
      expectedParentContents(appAllowed: true) else {
    fail("FINDER_COPY_IDENTITY_MISMATCH", 23)
}
guard removeOwnedMarker(), expectedParentContents(appAllowed: true) else {
    fail("FINDER_MARKER_CLEANUP_INCOMPLETE", 23)
}
print("PASS: native Finder Paste Item initiated the verified app copy to the unique recipient destination; complete content/quarantine verification follows.")
