import AppKit
import Foundation
import XCTest
import UPSModel
import UPSMonitorUI
@testable import UPSRuntime
import UPSWidgetBridge
import UPSWidgetData
@testable import UPSAppHost

@MainActor
final class WorkspaceSleepWakeRecoveryTests: XCTestCase {
    func testWorkspaceSleepAndWakeRefreshesSelectedSourceAndWidget() async throws {
        let directory = try makePrivateDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let clock = WakeTestClock(start: Date(timeIntervalSince1970: 1_800_000_000))
        let feed = WakeTestFeed(sourceIDs: ["ups-a", "ups-b"], provider: .apple)
        let store = try WidgetSnapshotStore(directoryURL: directory.appendingPathComponent("widget"), mode: .readWrite)
        let model = MonitorAppModel(
            readWithPresentation: { await feed.read(at: clock.date) },
            clock: { clock.date }, monotonicClock: { clock.uptime },
            observesWorkspace: true, isPreview: false, widgetFixtureMode: .disabled,
            widgetPublisher: WidgetSnapshotPublisher(store: store, reload: {}),
            launchArguments: ["ups-monitor-sleep-wake-test"]
        )

        do {
            await model.startIfNeeded()
            try await waitUntil("normal startup") { model.readState == .ready && model.sources.count == 2 }
            let selectedSource = try XCTUnwrap(model.sources.first { $0.source.id == "ups-b" })
            model.select(UPSMonitorFormatters.sourceKey(for: selectedSource))
            try await waitUntil("selected source") { model.selected?.source.id == "ups-b" }
            _ = try await waitForWidget(store, now: clock.date) {
                $0.acquisition == .active && $0.snapshot?.source.id == "ups-b"
            }
            let beforeSleep = try XCTUnwrap(model.selected)
            let beforeSleepCharge = try XCTUnwrap(beforeSleep.metrics.first { $0.id == .batteryCharge }?.value)
            let readsBeforeSleep = await feed.readCount()

            clock.advance(seconds: 3_600)
            let center = NSWorkspace.shared.notificationCenter
            center.post(name: NSWorkspace.willSleepNotification, object: nil)
            try await waitUntil("sleep stops polling and marks widget stopped") {
                guard model.readState == .stopped else { return false }
                return (try? await store.read(now: clock.date))?.acquisition == .stopped
            }
            let stalePayload = try await store.read(now: clock.date)
            let staleDuringSleep = try XCTUnwrap(stalePayload)
            XCTAssertEqual(model.selected?.source.id, "ups-b")
            XCTAssertEqual(model.selected?.capturedAt, beforeSleep.capturedAt)
            XCTAssertFalse(model.acquisitionSucceeded)
            XCTAssertEqual(model.menuTitle, "UPS ?")
            XCTAssertTrue(staleDuringSleep.isStale(at: clock.date))
            XCTAssertEqual(staleDuringSleep.snapshot?.capturedAt, beforeSleep.capturedAt)
            let readsWhileSleeping = await feed.readCount()
            XCTAssertEqual(readsWhileSleeping, readsBeforeSleep, "Sleep must suspend polling")

            center.post(name: NSWorkspace.didWakeNotification, object: nil)
            try await waitUntil("wake captures selected source") {
                model.readState == .ready && model.selected?.source.id == "ups-b"
                    && model.selected?.capturedAt == clock.date
            }
            let afterWake = try XCTUnwrap(model.selected)
            let activeAfterWake = try await waitForWidget(store, now: clock.date) {
                $0.acquisition == .active && $0.snapshot?.capturedAt == clock.date
            }
            XCTAssertEqual(afterWake.source.id, "ups-b", "Wake must retain the selected UPS source")
            XCTAssertGreaterThan(afterWake.capturedAt, beforeSleep.capturedAt)
            let readsAfterWake = await feed.readCount()
            XCTAssertEqual(activeAfterWake.snapshot?.source.id, "ups-b")
            XCTAssertEqual(activeAfterWake.snapshot?.capturedAt, clock.date)
            XCTAssertFalse(activeAfterWake.isStale(at: clock.date))
            let afterWakeCharge = try XCTUnwrap(afterWake.metrics.first { $0.id == .batteryCharge }?.value)
            let widgetCharge = try XCTUnwrap(activeAfterWake.snapshot?.metrics.first { $0.id == .batteryCharge }?.value)
            XCTAssertGreaterThan(afterWakeCharge, beforeSleepCharge)
            XCTAssertEqual(widgetCharge, afterWakeCharge)
            XCTAssertGreaterThan(readsAfterWake, readsBeforeSleep)
        } catch {
            await model.stop()
            throw error
        }
        await model.stop()
    }

    func testSleepWakeAfterManagedOperationalStartKeepsOwnedReaderAndPublishesNewSample() async throws {
        let directory = try makePrivateDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sessions = directory.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o700])
        let clock = WakeTestClock(start: Date(timeIntervalSince1970: 1_800_100_000))
        let appleFeed = WakeTestFeed(sourceIDs: ["apple-ups"], provider: .apple)
        let managedFeed = WakeTestFeed(sourceIDs: ["managed-ups"], provider: .nut)
        let process = WorkspaceWakeFakeProcess()
        let controller = ManagedSyntheticSessionController(root: { sessions }, makeProcess: { process })
        let store = try WidgetSnapshotStore(directoryURL: directory.appendingPathComponent("widget"), mode: .readWrite)
        let frozen = ManagedFrozenOperationalRuntimeConfiguration(
            contentsURL: directory, expectedManifestSHA256: String(repeating: "c", count: 64),
            hostAdmissionForTesting: true
        )
        let model = MonitorAppModel(
            readWithPresentation: { await appleFeed.read(at: clock.date) },
            clock: { clock.date }, monotonicClock: { clock.uptime },
            observesWorkspace: true, isPreview: false, widgetFixtureMode: .disabled,
            widgetPublisher: WidgetSnapshotPublisher(store: store, reload: {}),
            launchArguments: ["ups-monitor-managed-sleep-wake-test"],
            managedSyntheticController: controller,
            managedFrozenOperationalConfiguration: frozen,
            operationalSessionReadFactory: { _ in { await managedFeed.read(at: clock.date) } },
            operationalStart: { owner in
                try owner.start(profile: .operational) { workspace, launchID in
                    ManagedSyntheticLaunch(executableURL: directory.appendingPathComponent("inert-helper"),
                                           arguments: ["--launch-id", launchID,
                                                       "--workspace", workspace.sessionDirectoryURL.path])
                }
            }
        )

        do {
            await model.startIfNeeded()
            try await waitUntil("normal Apple startup before Managed transition") {
                model.readState == .ready && model.selected?.source.id == "apple-ups"
            }
            await model.selectManagedOperationalMode()
            XCTAssertTrue(model.isManagedOperationalMode)
            XCTAssertEqual(process.startCount, 0, "Choosing Managed must not start a helper")
            await model.startManagedSession()
            try await waitUntil("Managed Start produces operational sample") {
                model.readState == .ready && model.selected?.source.id == "managed-ups"
            }
            let beforeSleep = try XCTUnwrap(model.selected)
            let beforeSleepCharge = try XCTUnwrap(beforeSleep.metrics.first { $0.id == .batteryCharge }?.value)
            let readsBeforeSleep = await managedFeed.readCount()
            let center = NSWorkspace.shared.notificationCenter

            clock.advance(seconds: 3_600)
            center.post(name: NSWorkspace.willSleepNotification, object: nil)
            try await waitUntil("Managed sleep stops polling and marks widget stopped") {
                guard model.readState == .stopped else { return false }
                return (try? await store.read(now: clock.date))?.acquisition == .stopped
            }
            let stoppedPayload = try await store.read(now: clock.date)
            let stoppedWidget = try XCTUnwrap(stoppedPayload)
            XCTAssertEqual(stoppedWidget.snapshot?.source.id, "managed-ups")
            XCTAssertEqual(stoppedWidget.snapshot?.capturedAt, beforeSleep.capturedAt,
                           "Sleep must retain the last successful Managed capture")
            XCTAssertEqual(stoppedWidget.snapshot?.metrics.first { $0.id == .batteryCharge }?.value,
                           beforeSleepCharge, "Sleep must retain the last successful charge")
            XCTAssertTrue(stoppedWidget.isStale(at: clock.date))
            XCTAssertEqual(process.startCount, 1)
            XCTAssertEqual(process.stopCount, 0, "Workspace sleep must not fabricate a helper exit")
            let readsWhileSleeping = await managedFeed.readCount()
            XCTAssertEqual(readsWhileSleeping, readsBeforeSleep, "Sleep must suspend app-side polling")

            center.post(name: NSWorkspace.didWakeNotification, object: nil)
            try await waitUntil("Managed wake captures a new operational sample") {
                model.readState == .ready && model.selected?.source.id == "managed-ups"
                    && model.selected?.capturedAt == clock.date
            }
            let afterWake = try XCTUnwrap(model.selected)
            let activeWidget = try await waitForWidget(store, now: clock.date) {
                $0.acquisition == .active && $0.snapshot?.capturedAt == clock.date
            }
            XCTAssertEqual(afterWake.source.id, "managed-ups")
            XCTAssertEqual(afterWake.capturedAt, clock.date)
            let readsAfterWake = await managedFeed.readCount()
            XCTAssertEqual(activeWidget.snapshot?.source.id, "managed-ups")
            XCTAssertFalse(activeWidget.isStale(at: clock.date))
            XCTAssertEqual(afterWake.source.sessionID, beforeSleep.source.sessionID,
                           "Wake must continue the owned Managed source session")
            let afterWakeCharge = try XCTUnwrap(afterWake.metrics.first { $0.id == .batteryCharge }?.value)
            let widgetCharge = try XCTUnwrap(activeWidget.snapshot?.metrics.first { $0.id == .batteryCharge }?.value)
            XCTAssertGreaterThan(afterWakeCharge, beforeSleepCharge)
            XCTAssertEqual(widgetCharge, afterWakeCharge)
            XCTAssertEqual(process.startCount, 1, "Wake must resume reads without launching a second helper")
            XCTAssertEqual(process.stopCount, 0)
            XCTAssertGreaterThan(readsAfterWake, readsBeforeSleep)
            XCTAssertGreaterThan(afterWake.capturedAt, beforeSleep.capturedAt)
        } catch {
            _ = await model.stopManagedSession()
            await model.stop()
            throw error
        }
        let stopResolved = await model.stopManagedSession()
        XCTAssertTrue(stopResolved)
        await model.stop()
        XCTAssertEqual(process.stopCount, 1)
    }

    private func makePrivateDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ups-workspace-sleep-wake-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        return url
    }

    private func waitUntil(_ label: String, timeout: Duration = .seconds(5),
                           condition: @escaping @MainActor () async -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("\(label) did not occur within \(timeout)")
        throw WorkspaceWakeTimeout.expired(label)
    }

    private func waitForWidget(_ store: WidgetSnapshotStore, now: Date,
                               condition: (WidgetSnapshot) -> Bool) async throws -> WidgetSnapshot {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while clock.now < deadline {
            if let value = try? await store.read(now: now), condition(value) { return value }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("Widget snapshot did not reach the expected lifecycle state")
        throw WorkspaceWakeTimeout.expired("widget lifecycle state")
    }
}

private final class WakeTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var dateValue: Date
    private var uptimeValue: TimeInterval = 10
    init(start: Date) { dateValue = start }
    var date: Date { lock.withLock { dateValue } }
    var uptime: TimeInterval { lock.withLock { uptimeValue } }
    func advance(seconds: TimeInterval) {
        lock.withLock { dateValue = dateValue.addingTimeInterval(seconds); uptimeValue += seconds }
    }
}

private actor WakeTestFeed {
    private let sourceIDs: [String]
    private let provider: MonitorProvider
    private var reads = 0
    init(sourceIDs: [String], provider: MonitorProvider) {
        self.sourceIDs = sourceIDs
        self.provider = provider
    }
    func read(at date: Date) -> [MonitorReading] {
        reads += 1
        return sourceIDs.map { id in
            let base = id == "ups-b" ? 60.0 : id == "managed-ups" ? 60.0 : 20.0
            let charge = base + Double(reads)
            let snapshot = MonitorSnapshot(
                source: MonitorSource(provider: provider, id: id, sessionID: "wake-session-\(id)",
                                      identityStability: provider == .apple ? .sessionLocal : .configured),
                capturedAt: date,
                status: MonitorStatus(lineState: .onLine, quality: .available),
                metrics: [MonitorMetric(id: .batteryCharge, value: charge, unit: .percent,
                                        quality: .available, provenance: .reported)]
            )
            return MonitorReading(snapshot: snapshot, presentationName: "Synthetic \(id)")
        }
    }
    func readCount() -> Int { reads }
}

@MainActor
private final class WorkspaceWakeFakeProcess: ManagedSyntheticProcessHandle {
    private var receive: (@MainActor (ManagedSyntheticProcessEvent) -> Void)?
    private var launchID = ""
    private(set) var startCount = 0
    private(set) var stopCount = 0
    func start(_ launch: ManagedSyntheticLaunch,
               receive: @escaping @MainActor (ManagedSyntheticProcessEvent) -> Void) throws {
        startCount += 1
        self.receive = receive
        if let index = launch.arguments.firstIndex(of: "--launch-id"), launch.arguments.indices.contains(index + 1) {
            launchID = launch.arguments[index + 1]
        }
    }
    func requestStop() {
        stopCount += 1
        guard let receive else { return }
        self.receive = nil
        let runner: [String: Any] = [
            "trigger": "cancelled", "returncode": 0, "stdout_bytes": 0, "stderr_bytes": 0,
            "stdout_sha256": String(repeating: "a", count: 64), "stderr_sha256": String(repeating: "b", count: 64),
            "leader_reaped": true, "group_absent": true, "stdout_eof": true, "stderr_eof": true,
            "consumer_quiesced": true
        ]
        let capture: [String: Any] = [
            "schema_version": 2, "protocol": "ups-monitor.continuous.v2", "state": "stopped",
            "terminal_reason": "cancelled", "first_error": NSNull(), "publication_error": NSNull(),
            "source_id": "apcmicrolink-hidapi-operational", "session_id": String(repeating: "b", count: 32),
            "started_at_unix_ms": 1_000, "published_at_unix_ms": 2_000, "sample_count": 1,
            "end_reason": "cancelled", "runner_result": runner, "consumer_quiesced": true,
            "publisher_quiesced": true, "publisher_closed": true, "terminal_published": true,
            "ownership_resolved": true
        ]
        let adapter: [String: Any] = ["capture_result": capture, "control_reason": "stop",
                                      "adapter_error": NSNull(), "watcher_quiesced": true,
                                      "ownership_resolved": true]
        let envelope: [String: Any] = ["protocol": "ups-monitor.managed-operational.v2", "schema_version": 2,
                                       "launch_id": launchID, "adapter": adapter]
        let data = ((try? JSONSerialization.data(withJSONObject: envelope)) ?? Data()) + Data([10])
        receive(.finished(.init(returnCode: 0, receipt: data, outputWithinBounds: true)))
    }
}

private enum WorkspaceWakeTimeout: Error { case expired(String) }
