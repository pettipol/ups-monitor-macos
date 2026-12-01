import AppKit
import ApplicationServices
import Foundation

private enum ProbeFailure: Error, CustomStringConvertible {
    case invalidArguments
    case invalidFixture(String)
    case axPermissionRequired
    case appNotRunning
    case ambiguousRunningApps
    case wrongRunningApp
    case axFailure(Int32)
    case noSingleWindow

    var description: String {
        switch self {
        case .invalidArguments: "invalid probe arguments"
        case let .invalidFixture(reason): "invalid synthetic fixture: \(reason)"
        case .axPermissionRequired: "Accessibility permission is required for window checks"
        case .appNotRunning: "the requested fixture process is not running"
        case .ambiguousRunningApps: "more than one process has the requested fixture bundle ID"
        case .wrongRunningApp: "the running process is not the requested fixture bundle or PID"
        case let .axFailure(code): "Accessibility API failed with code \(code)"
        case .noSingleWindow: "expected exactly one accessible window"
        }
    }
}

private struct FixtureIdentity {
    let bundleID: String
    let bundleURL: URL

    init(bundleID: String, path: String) throws {
        guard bundleID.hasSuffix(".synthetic"),
              bundleID.range(of: #"^[A-Za-z0-9]+(?:[.-][A-Za-z0-9]+)*\.synthetic$"#,
                             options: .regularExpression) != nil else {
            throw ProbeFailure.invalidFixture("bundle ID must have a valid .synthetic suffix")
        }
        let provided = URL(fileURLWithPath: path).standardizedFileURL
        let resolved = provided.resolvingSymlinksInPath()
        guard provided.path == resolved.path,
              provided.pathExtension == "app",
              FileManager.default.fileExists(atPath: resolved.path) else {
            throw ProbeFailure.invalidFixture("app path must be an existing canonical .app bundle")
        }
        let appInfo = try Self.readInfo(resolved.appendingPathComponent("Contents/Info.plist"))
        guard appInfo["CFBundlePackageType"] as? String == "APPL",
              appInfo["CFBundleIdentifier"] as? String == bundleID else {
            throw ProbeFailure.invalidFixture("app bundle ID or package type does not match input")
        }
        guard appInfo["UPSWidgetFixtureMode"] as? String == "YES" else {
            throw ProbeFailure.invalidFixture("app fixture mode is not YES")
        }
        let schemes = (appInfo["CFBundleURLTypes"] as? [[String: Any]] ?? [])
            .flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        guard schemes.contains(bundleID) else {
            throw ProbeFailure.invalidFixture("app URL scheme does not match its bundle ID")
        }
        guard let executableName = appInfo["CFBundleExecutable"] as? String,
              !executableName.isEmpty,
              FileManager.default.isExecutableFile(atPath: resolved
                .appendingPathComponent("Contents/MacOS/\(executableName)").path) else {
            throw ProbeFailure.invalidFixture("app executable is missing or not executable")
        }

        let widgetURL = resolved.appendingPathComponent("Contents/PlugIns/UPSMonitorWidget.appex")
        let widgetInfo = try Self.readInfo(widgetURL.appendingPathComponent("Contents/Info.plist"))
        guard widgetInfo["CFBundleIdentifier"] as? String == "\(bundleID).widget",
              widgetInfo["UPSWidgetFixtureMode"] as? String == "YES",
              (widgetInfo["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String
                == "com.apple.widgetkit-extension" else {
            throw ProbeFailure.invalidFixture("embedded widget must be the matching synthetic WidgetKit extension")
        }
        self.bundleID = bundleID
        self.bundleURL = resolved
    }

    private static func readInfo(_ url: URL) throws -> [String: Any] {
        let data = try Data(contentsOf: url)
        guard let object = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw ProbeFailure.invalidFixture("Info.plist is not a property list dictionary")
        }
        return object
    }
}

@MainActor
private func runningApps(bundleID: String) -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
}

@MainActor
private func app(identity: FixtureIdentity, pid: Int32? = nil) throws -> NSRunningApplication {
    let matches = runningApps(bundleID: identity.bundleID)
    guard !matches.isEmpty else { throw ProbeFailure.appNotRunning }
    guard matches.count == 1 else { throw ProbeFailure.ambiguousRunningApps }
    guard let candidate = matches.first,
          candidate.bundleURL?.resolvingSymlinksInPath() == identity.bundleURL,
          pid == nil || candidate.processIdentifier == pid else {
        throw ProbeFailure.wrongRunningApp
    }
    return candidate
}

private func axWindows(for app: NSRunningApplication) throws -> [AXUIElement] {
    let element = AXUIElementCreateApplication(app.processIdentifier)
    var value: CFTypeRef?
    let result = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value)
    guard result == .success else { throw ProbeFailure.axFailure(result.rawValue) }
    return value as? [AXUIElement] ?? []
}

private func axText(_ element: AXUIElement, attribute: String) -> String? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
    return value as? String
}

@MainActor
private func report(_ operation: String, identity: FixtureIdentity, pid: Int32? = nil) throws -> [String: Any] {
    let application = try app(identity: identity, pid: pid)
    let axTrusted = AXIsProcessTrusted()
    if operation == "close" && !axTrusted { throw ProbeFailure.axPermissionRequired }
    let windows = axTrusted ? try axWindows(for: application) : []
    let onScreenWindows = (CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? [])
        .filter {
            ($0[kCGWindowOwnerPID as String] as? Int32) == application.processIdentifier
                && ($0[kCGWindowLayer as String] as? Int) == 0
        }
        .map { $0[kCGWindowNumber as String] as? Int ?? 0 }

    if operation == "close" {
        guard windows.count == 1 else { throw ProbeFailure.noSingleWindow }
        var closeButton: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(windows[0], kAXCloseButtonAttribute as CFString, &closeButton)
        guard result == .success, let closeButton else { throw ProbeFailure.axFailure(result.rawValue) }
        let closeElement = unsafeBitCast(closeButton, to: AXUIElement.self)
        let closeResult = AXUIElementPerformAction(closeElement, kAXPressAction as CFString)
        guard closeResult == .success else { throw ProbeFailure.axFailure(closeResult.rawValue) }
        return ["status": "CLOSE_REQUESTED", "pid": application.processIdentifier]
    }

    guard operation == "inspect" else { throw ProbeFailure.invalidArguments }
    var labels = Set<String>()
    if axTrusted {
        var queue = windows
        for _ in 0..<900 {
            guard !queue.isEmpty else { break }
            let node = queue.removeFirst()
            for key in [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute,
                        kAXHelpAttribute, "AXValueDescription"] {
                if let text = axText(node, attribute: key), !text.isEmpty, text.count < 400 {
                    labels.insert(text)
                }
            }
            var children: CFTypeRef?
            if AXUIElementCopyAttributeValue(node, kAXChildrenAttribute as CFString, &children) == .success,
               let childElements = children as? [AXUIElement] {
                queue.append(contentsOf: childElements)
            }
        }
    }
    return [
        "status": "OK",
        "bundleID": identity.bundleID,
        "pid": application.processIdentifier,
        "active": application.isActive,
        "frontmost": NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier,
        "axTrusted": axTrusted,
        "windowCount": axTrusted ? windows.count : NSNull(),
        "windowIDs": onScreenWindows,
        "accessibilityLabels": labels.sorted(),
    ]
}

@MainActor
private func run() throws -> [String: Any] {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let operation = args.first else { throw ProbeFailure.invalidArguments }
    if operation == "trust" {
        return ["axTrusted": AXIsProcessTrusted()]
    }
    if operation == "running" {
        guard args.count == 2, args[1].hasSuffix(".synthetic") else { throw ProbeFailure.invalidArguments }
        let apps = runningApps(bundleID: args[1])
        return ["count": apps.count, "pids": apps.map(\.processIdentifier)]
    }
    if operation == "validate" {
        guard args.count == 3 else { throw ProbeFailure.invalidArguments }
        let identity = try FixtureIdentity(bundleID: args[1], path: args[2])
        return ["status": "VALID", "bundleID": identity.bundleID]
    }
    if operation == "handler" {
        guard args.count == 3 else { throw ProbeFailure.invalidArguments }
        let identity = try FixtureIdentity(bundleID: args[1], path: args[2])
        var components = URLComponents()
        components.scheme = identity.bundleID
        components.host = "widget"
        components.path = "/details"
        guard let url = components.url else { throw ProbeFailure.invalidArguments }
        let handler = NSWorkspace.shared.urlForApplication(toOpen: url)?.resolvingSymlinksInPath()
        return ["registered": handler != nil,
                "matchesFixture": handler == identity.bundleURL]
    }
    if operation == "terminate" {
        guard args.count == 4, let pid = Int32(args[3]) else { throw ProbeFailure.invalidArguments }
        let identity = try FixtureIdentity(bundleID: args[1], path: args[2])
        // The runner checks uniqueness and its owner token; app() rechecks this PID and bundle path.
        let application = try app(identity: identity, pid: pid)
        return ["status": application.terminate() ? "TERMINATION_REQUESTED" : "TERMINATION_NOT_ACCEPTED",
                "pid": pid]
    }
    if operation == "send-url" {
        guard args.count == 5, let pid = Int32(args[3]) else { throw ProbeFailure.invalidArguments }
        let identity = try FixtureIdentity(bundleID: args[1], path: args[2])
        let application = try app(identity: identity, pid: pid)
        // Address the existing PID directly: unlike `open`, this does not send
        // an app-reopen event before the URL reaches onOpenURL.
        let target = NSAppleEventDescriptor(processIdentifier: application.processIdentifier)
        let event = NSAppleEventDescriptor(eventClass: 0x4755524c, eventID: 0x4755524c,
                                          targetDescriptor: target, returnID: -1, transactionID: 0)
        event.setParam(NSAppleEventDescriptor(string: args[4]), forKeyword: 0x2d2d2d2d)
        _ = try event.sendEvent(options: [.waitForReply], timeout: 3)
        return ["status": "URL_SENT", "pid": pid]
    }
    guard ["inspect", "close", "process"].contains(operation), args.count == 4,
          let pid = Int32(args[3]) else { throw ProbeFailure.invalidArguments }
    let identity = try FixtureIdentity(bundleID: args[1], path: args[2])
    if operation == "process" {
        let application = try app(identity: identity, pid: pid)
        return ["pid": pid, "finishedLaunching": application.isFinishedLaunching]
    }
    return try report(operation, identity: identity, pid: pid)
}

do {
    let result = try MainActor.assumeIsolated { try run() }
    let data = try JSONSerialization.data(withJSONObject: result, options: [.sortedKeys])
    print(String(decoding: data, as: UTF8.self))
} catch ProbeFailure.axPermissionRequired {
    fputs("SKIP: Accessibility permission is not available.\n", stderr)
    exit(3)
} catch {
    fputs("REJECTED: \(error)\n", stderr)
    exit(2)
}
