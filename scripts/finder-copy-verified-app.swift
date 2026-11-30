import AppKit
import ApplicationServices
import Darwin
import Foundation
import Security

// The caller verifies the mounted app and owns the new parent and its cleanup.
// Only Finder's ordinary Paste Item is exercised; no filesystem-copy fallback,
// keyboard events, Apple Events, TCC requests or security-setting changes.
func fail(_ category: String, _ code: Int32) -> Never {
    fputs("\(category): native Finder copy not qualified; repeat on a clean Mac with a human GUI if access is unavailable.\n", stderr)
    exit(code)
}
struct Identity: Equatable { let device: dev_t; let inode: ino_t }
func directoryIdentity(_ path: String) -> Identity? {
    var status = stat()
    guard lstat(path, &status) == 0, status.st_mode & S_IFMT == S_IFDIR else { return nil }
    return Identity(device: status.st_dev, inode: status.st_ino)
}
func sameDocument(_ value: String, _ expected: URL) -> Bool {
    guard let url = URL(string: value), url.isFileURL, url.host == nil || url.host == "localhost" else { return false }
    return url.standardizedFileURL.path == expected.standardizedFileURL.path
}
func ordinaryPaste(_ title: String) -> Bool { ["Paste Item", "Paste 1 Item"].contains(title) }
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
    } catch { fail("FINDER_FIXTURE_FAILED", 1) }
    print("PASS: eight Finder policy/tree-shape checks with inert temporary text; no UI, clipboard, copy or launch.")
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
func expectedParentContents(appAllowed: Bool) -> Bool {
    guard let names = try? fm.contentsOfDirectory(atPath: parent.path) else { return false }
    let allowed: Set<String> = appAllowed ? ["UPS Monitor.app", ".DS_Store"] : [".DS_Store"]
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
func attribute(_ element: AXUIElement, _ key: CFString) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, key, &value) == .success else { return nil }
    return value
}
func children(_ element: AXUIElement) -> [AXUIElement] {
    attribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement] ?? []
}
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
func focusedDestination() -> Bool {
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == finder.processIdentifier,
          let value = attribute(finderAX, kAXFocusedWindowAttribute as CFString),
          CFGetTypeID(value) == AXUIElementGetTypeID() else { return false }
    let window = unsafeBitCast(value, to: AXUIElement.self)
    guard let document = attribute(window, kAXDocumentAttribute as CFString) as? String else { return false }
    return sameDocument(document, parent)
}
func tick() { RunLoop.current.run(until: Date().addingTimeInterval(0.1)) }
guard NSWorkspace.shared.open(parent) else { fail("FINDER_GUI_ACCESS_UNAVAILABLE", 21) }
let focusDeadline = Date().addingTimeInterval(10)
while !focusedDestination() && Date() < focusDeadline { tick() }
guard focusedDestination(), validResources() else { fail("FINDER_DESTINATION_WINDOW_UNAVAILABLE", 21) }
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
print("PASS: native Finder Paste Item initiated the verified app copy to the unique recipient destination; complete content/quarantine verification follows.")
