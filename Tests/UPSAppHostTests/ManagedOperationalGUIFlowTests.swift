import XCTest
import UPSWidgetBridge
import UPSWidgetData
import UPSModel
@testable import UPSRuntime
@testable import UPSAppHost

final class ManagedOperationalGUIFlowTests: XCTestCase {
    @MainActor
    func testNormalUIOptInIsIdleUntilStartAndMissingBundleFailsClosed() async {
        let reads = GUIFlowReadCounter()
        let process = GUIFlowProcess()
        let controller = ManagedSyntheticSessionController(makeProcess: { process })
        let model = MonitorAppModel(
            read: { await reads.apple(); return [] },
            observesWorkspace: false,
            isPreview: false,
            widgetFixtureMode: .disabled,
            widgetSharingBootstrap: .init(directoryURL: { throw ManagedSyntheticError.configuration }, reload: {}),
            launchArguments: ["app"],
            managedSyntheticController: controller,
            operationalSessionReadFactory: { _ in await reads.operational(); return { [] } },
            nutReadFactory: { _ in await reads.nut(); return { [] } },
            supervisedSessionReadFactory: { _ in await reads.supervised(); return { [] } }
        )

        await model.startIfNeeded()
        XCTAssertEqual(model.backend, .apple)
        XCTAssertFalse(model.isManagedMode)

        await model.selectManagedOperationalMode()
        XCTAssertEqual(model.backend, .managedOperational)
        XCTAssertTrue(model.isManagedMode)
        XCTAssertTrue(model.isManagedOperationalMode)
        XCTAssertEqual(model.readState, .stopped)
        XCTAssertFalse(controller.attempted, "Choosing Managed must not launch the helper")
        XCTAssertEqual(process.starts, 0)

        await model.startManagedSession()
        XCTAssertEqual(model.readState, .failed, "A missing bundled helper or release pin must fail closed")
        XCTAssertEqual(process.starts, 0)
        XCTAssertFalse(controller.attempted)
        let count = await reads.snapshot()
        XCTAssertEqual(count.operational, 0)
        XCTAssertEqual(count.nut, 0)
        XCTAssertEqual(count.supervised, 0)

        let stopped = await model.stopManagedSession()
        XCTAssertTrue(stopped)
        XCTAssertEqual(process.starts, 0)
    }

    @MainActor
    func testPreOwnerValidationFailureIsRetrySafeButAmbiguousOwnerStartIsNot() async throws {
        let fixture = try GUIFlowFixture()
        defer { try? FileManager.default.removeItem(at: fixture.container) }
        let retryable = ManagedSyntheticSessionController(root: { fixture.root }, makeProcess: { GUIFlowProcess() })
        XCTAssertThrowsError(try retryable.start(profile: .operational) { _, _ in
            throw ManagedSyntheticError.configuration
        })
        XCTAssertTrue(retryable.cleanupResolved)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("active-owner.json").path))

        let ambiguousProcess = GUIFlowProcess(failStart: true)
        let ambiguous = ManagedSyntheticSessionController(root: { fixture.root }, makeProcess: { ambiguousProcess })
        XCTAssertThrowsError(try ambiguous.start(profile: .operational) { workspace, launchID in
            ManagedSyntheticLaunch(executableURL: fixture.container.appendingPathComponent("inert-helper"),
                                   arguments: ["--workspace", workspace.sessionDirectoryURL.path,
                                               "--launch-id", launchID])
        })
        XCTAssertFalse(ambiguous.cleanupResolved)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("active-owner.json").path))
        let ambiguousStop = await ambiguous.stopAndWait()
        XCTAssertFalse(ambiguousStop)
    }

    @MainActor
    func testOperationalStopThenStartUsesFreshWorkspaceAndWaitsForCleanup() async throws {
        let fixture = try GUIFlowFixture()
        defer { try? FileManager.default.removeItem(at: fixture.container) }
        var processes: [GUIFlowProcess] = []
        var factoryCount = 0
        let frozen = ManagedFrozenOperationalRuntimeConfiguration(
            contentsURL: fixture.container,
            expectedManifestSHA256: String(repeating: "a", count: 64),
            hostAdmissionForTesting: true
        )
        let model = MonitorAppModel(
            read: { [] }, observesWorkspace: false, isPreview: false, widgetFixtureMode: .disabled,
            widgetSharingBootstrap: .init(directoryURL: { throw ManagedSyntheticError.configuration }, reload: {}),
            launchArguments: ["app"],
            managedSessionControllerFactory: {
                factoryCount += 1
                let process = GUIFlowProcess(); processes.append(process)
                return ManagedSyntheticSessionController(root: { fixture.root }, makeProcess: { process })
            },
            managedFrozenOperationalConfiguration: frozen,
            operationalSessionReadFactory: { _ in
                let sample = MonitorSnapshot(
                    source: MonitorSource(provider: .nut, id: "fixture-ups", sessionID: "fixture-session",
                                          identityStability: .configured),
                    capturedAt: Date(), status: MonitorStatus(lineState: .onLine, quality: .available), metrics: [])
                return { [MonitorReading(snapshot: sample)] }
            },
            operationalStart: { controller in
                try controller.start(profile: .operational) { workspace, launchID in
                    ManagedSyntheticLaunch(executableURL: fixture.container.appendingPathComponent("inert-helper"),
                        arguments: ["--workspace", workspace.sessionDirectoryURL.path,
                                    "--launch-id", launchID, "--duration-seconds", "30"])
                }
            }
        )

        await model.startIfNeeded()
        await model.selectManagedOperationalMode()
        XCTAssertTrue(model.canStartManagedOperationalSession)
        await model.startManagedSession()
        let first: ManagedSessionWorkspace = try XCTUnwrap(model.managedSession.workspace)
        XCTAssertEqual(processes.count, 1)
        XCTAssertEqual(factoryCount, 1)
        XCTAssertTrue(processes[0].arguments.contains("30"))

        let firstStopped = await model.stopManagedSession()
        XCTAssertTrue(firstStopped)
        XCTAssertTrue(model.managedSession.cleanupResolved)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("active-owner.json").path))
        XCTAssertTrue(model.canStartManagedOperationalSession)

        await model.startManagedSession()
        let second: ManagedSessionWorkspace = try XCTUnwrap(model.managedSession.workspace)
        XCTAssertEqual(processes.count, 2)
        XCTAssertEqual(factoryCount, 2)
        XCTAssertNotEqual(first.sessionDirectoryURL, second.sessionDirectoryURL)
        XCTAssertNotEqual(processes[0].launchID, processes[1].launchID)
        XCTAssertFalse(processes[0].launchID.isEmpty)
        XCTAssertFalse(model.managedSessionTitle.contains(processes[1].launchID))

        let secondStopped = await model.stopManagedSession()
        XCTAssertTrue(secondStopped)
        XCTAssertTrue(model.managedSession.cleanupResolved)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("active-owner.json").path))
        await model.useAppleBackend()
        XCTAssertEqual(model.backend, .apple)
        XCTAssertFalse(model.isManagedMode)
        XCTAssertEqual(processes.count, 2, "Returning to Apple must not launch another managed reader")
    }

    @MainActor
    func testStartIsBlockedThroughAppLevelStopAndQuit() async throws {
        let fixture = try GUIFlowFixture()
        defer { try? FileManager.default.removeItem(at: fixture.container) }
        let barrier = GUIFlowBarrier()
        let widgetDirectory = fixture.container.appendingPathComponent("widget", isDirectory: true)
        try FileManager.default.createDirectory(at: widgetDirectory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let store = try WidgetSnapshotStore(directoryURL: widgetDirectory, mode: .readWrite)
        let publisher = WidgetSnapshotPublisher(store: store, reload: { await barrier.pauseIfArmed() })
        var factoryCount = 0
        let process = GUIFlowProcess()
        let frozen = ManagedFrozenOperationalRuntimeConfiguration(
            contentsURL: fixture.container, expectedManifestSHA256: String(repeating: "b", count: 64),
            hostAdmissionForTesting: true)
        let model = MonitorAppModel(
            read: { [] }, observesWorkspace: false, isPreview: false, widgetFixtureMode: .disabled,
            widgetPublisher: publisher,
            widgetSharingBootstrap: .init(directoryURL: { throw ManagedSyntheticError.configuration }, reload: {}),
            launchArguments: ["app"],
            managedSessionControllerFactory: {
                factoryCount += 1
                return ManagedSyntheticSessionController(root: { fixture.root }, makeProcess: { process })
            },
            managedFrozenOperationalConfiguration: frozen,
            operationalSessionReadFactory: { _ in
                let sample = MonitorSnapshot(
                    source: MonitorSource(provider: .nut, id: "fixture-ups", sessionID: "fixture-session",
                                          identityStability: .configured),
                    capturedAt: Date(), status: MonitorStatus(lineState: .onLine, quality: .available), metrics: [])
                return { [MonitorReading(snapshot: sample)] }
            },
            operationalStart: { controller in
                try controller.start(profile: .operational) { workspace, launchID in
                    ManagedSyntheticLaunch(executableURL: fixture.container.appendingPathComponent("inert-helper"),
                        arguments: ["--workspace", workspace.sessionDirectoryURL.path, "--launch-id", launchID])
                }
            }
        )
        await model.startIfNeeded()
        await model.selectManagedOperationalMode()
        await model.startManagedSession()
        XCTAssertEqual(factoryCount, 1)
        for _ in 0..<200 {
            if (try? await store.read(now: Date()))?.acquisition == .active { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        let activeSnapshot = try await store.read(now: Date())
        XCTAssertEqual(activeSnapshot?.acquisition, .active)

        await barrier.arm()
        let stopTask = Task { await model.stopManagedSession() }
        let entered = await barrier.waitUntilEntered()
        XCTAssertTrue(entered, "Stop should reach the widget completion barrier")
        if !entered { await barrier.release(); _ = await stopTask.value; return }
        XCTAssertFalse(model.canStartManagedOperationalSession, "The model must include app-level widget cleanup in its stop lock")
        await model.startManagedSession()
        XCTAssertEqual(factoryCount, 1, "Start cannot replace a controller while stop is suspended")

        let quitTask = Task { await model.prepareToQuit() }
        await Task.yield()
        await barrier.release()
        let stopResolved = await stopTask.value
        let quitResolved = await quitTask.value
        XCTAssertTrue(stopResolved)
        XCTAssertTrue(quitResolved)
        XCTAssertEqual(factoryCount, 1, "Quit must not race a fresh owner into existence")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("active-owner.json").path))
        await model.startManagedSession()
        XCTAssertEqual(factoryCount, 1, "A closed app model cannot start another session")
    }
}

@MainActor
private final class GUIFlowProcess: ManagedSyntheticProcessHandle {
    private let failStart: Bool
    private(set) var starts = 0
    private(set) var arguments: [String] = []
    private(set) var launchID = ""
    private var receive: (@MainActor (ManagedSyntheticProcessEvent) -> Void)?
    init(failStart: Bool = false) { self.failStart = failStart }
    func start(_ launch: ManagedSyntheticLaunch, receive: @escaping @MainActor (ManagedSyntheticProcessEvent) -> Void) throws {
        starts += 1
        if failStart { throw ManagedSyntheticError.configuration }
        arguments = launch.arguments
        if let index = arguments.firstIndex(of: "--launch-id"), arguments.indices.contains(index + 1) {
            launchID = arguments[index + 1]
        }
        self.receive = receive
    }
    func requestStop() {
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

private struct GUIFlowFixture {
    let container: URL
    let root: URL
    init() throws {
        container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        root = container.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }
}

private actor GUIFlowBarrier {
    private var armed = false
    private var entered = false
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func arm() { armed = true; entered = false }
    func pauseIfArmed() async {
        guard armed else { return }
        armed = false
        entered = true
        await withCheckedContinuation { releaseWaiter = $0 }
    }
    func waitUntilEntered() async -> Bool {
        for _ in 0..<200 {
            if entered { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return entered
    }
    func release() { releaseWaiter?.resume(); releaseWaiter = nil }
}

private actor GUIFlowReadCounter {
    private(set) var counts = (operational: 0, nut: 0, supervised: 0)
    func apple() {}
    func operational() { counts.operational += 1 }
    func nut() { counts.nut += 1 }
    func supervised() { counts.supervised += 1 }
    func snapshot() -> (operational: Int, nut: Int, supervised: Int) { counts }
}
