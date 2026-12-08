import Foundation
import XCTest
import UPSModel
import UPSMonitorUI
@testable import UPSRuntime
import UPSWidgetBridge
import UPSWidgetData
@testable import UPSAppHost

final class ManagedFrozenOperationalAppTests: XCTestCase {
    @MainActor
    func testFrozenModeRequiresExplicitStartAndNeverEnumeratesProviders() async throws {
        let historyRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: historyRoot) }
        let reads = FrozenAppReadCounter()
        var factories = 0
        let controller = ManagedSyntheticSessionController(makeProcess: {
            factories += 1
            return FrozenAppProcess()
        })
        let model = makeModel(arguments: ["app", "--managed-frozen-operational-session"],
                              controller: controller, reads: reads, historyDirectoryURL: historyRoot)
        await model.startIfNeeded()
        XCTAssertTrue(model.isManagedOperationalMode)
        XCTAssertTrue(model.isSupervisedSession)
        XCTAssertFalse(model.isSyntheticMode)
        XCTAssertEqual(model.managedSessionTitle, "Operational session · unqualified · macOS 27+ arm64")
        XCTAssertEqual(model.managedSessionStartTitle, "Start operational session")
        XCTAssertEqual(model.syntheticModeTitle, "Operational session · unqualified · macOS 27+ arm64")
        XCTAssertFalse(controller.attempted)
        XCTAssertEqual(factories, 0)
        await model.useAppleBackend()
        await model.connectNUT()
        await model.setHistoryRecording(true)
        await model.setAlertsEnabled(true)
        XCTAssertTrue(model.recordsHistory, "Recording is an explicit opt-in and does not start the reader")
        XCTAssertTrue(model.energyEstimates.isEmpty)
        XCTAssertFalse(model.canExport)
        let count = await reads.count
        XCTAssertEqual(count, 0)
        let quit = await model.prepareToQuit()
        XCTAssertTrue(quit)
        XCTAssertEqual(factories, 0)
    }

    @MainActor
    func testWidgetFixtureFrozenSessionUsesOperationalReaderAndPublishesSyntheticPresentation() async throws {
        let parent = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath().appendingPathComponent("frozen-widget-fixture-" + UUID().uuidString,
                                                              isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: parent) }

        let widgetDirectory = parent.appendingPathComponent("widget-fixture", isDirectory: true)
        let widgetStore = try WidgetSnapshotStore(directoryURL: widgetDirectory, mode: .readWrite)
        let publisher = WidgetSnapshotPublisher(store: widgetStore, reload: {})
        let sessionRoot = parent.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionRoot, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let first = frozenSnapshot(at: now, charge: 41)
        let second = frozenSnapshot(at: now, charge: 42)
        let feed = FrozenOperationalFeed(readings: [first, second])
        let counters = FrozenFixtureReaderCounters()
        let process = FrozenFixtureOperationalProcess()
        let controller = ManagedSyntheticSessionController(root: { sessionRoot }, makeProcess: { process })
        let model = MonitorAppModel(
            read: { await counters.appleRead(); return [] }, clock: { now },
            observesWorkspace: false, isPreview: false, widgetFixtureMode: .enabled,
            widgetPublisher: publisher,
            launchArguments: ["app", "--managed-frozen-operational-session"],
            managedSyntheticController: controller,
            operationalSessionReadFactory: { directory in
                await counters.operationalFactory(directory)
                return { await feed.read() }
            },
            operationalStart: { target in
                try target.start(profile: .operational) { _, launchID in
                    ManagedSyntheticLaunch(executableURL: parent.appendingPathComponent("never-executed"),
                                           arguments: ["inert-test-fixture", launchID])
                }
            },
            nutReadFactory: { _ in await counters.nutRead(); return { [] } }
        )

        XCTAssertTrue(model.isWidgetFixture)
        XCTAssertTrue(model.isManagedOperationalMode)
        XCTAssertEqual(model.managedSessionTitle, "Synthetic frozen operational candidate · Unqualified")
        XCTAssertEqual(model.managedSessionStartTitle, "Start synthetic frozen operational session")
        XCTAssertEqual(model.syntheticModeTitle, "Synthetic frozen operational candidate · Unqualified")
        await model.startIfNeeded()
        XCTAssertFalse(controller.attempted, "The managed mode must remain explicit-start even with widget fixtures enabled")
        let readsBeforeStart = await counters.snapshot()
        XCTAssertEqual(readsBeforeStart.apple, 0)
        XCTAssertEqual(readsBeforeStart.nut, 0)

        await model.startManagedSession()
        await waitForWidget(widgetStore, charge: 41, now: now)
        await waitForWidget(widgetStore, charge: 42, now: now)

        let factoryState = await counters.snapshot()
        XCTAssertEqual(factoryState.apple, 0, "The Apple reader must not be selected in frozen operational mode")
        XCTAssertEqual(factoryState.nut, 0, "The built-in NUT reader must not be selected in frozen operational mode")
        XCTAssertEqual(factoryState.operationalFactory, 1)
        XCTAssertEqual(factoryState.directory?.deletingLastPathComponent().deletingLastPathComponent(), sessionRoot)
        XCTAssertEqual(model.selected, second)
        XCTAssertEqual(model.presentationNamesBySourceKey[UPSMonitorFormatters.sourceKey(for: second)],
                       "Synthetic frozen operational candidate · Unqualified")

        let beforeStop = try await widgetStore.read(now: now)
        XCTAssertEqual(beforeStop?.acquisition, .active)
        XCTAssertEqual(beforeStop?.snapshot, second)
        XCTAssertEqual(beforeStop?.presentationName, "Synthetic frozen operational candidate · Unqualified")
        let mayQuit = await model.prepareToQuit()
        XCTAssertTrue(mayQuit)
        let afterStop = try await widgetStore.read(now: now)
        XCTAssertEqual(afterStop?.acquisition, .stopped)
        XCTAssertEqual(afterStop?.snapshot, second, "Stop must publish a stale state while retaining the last fixture capture")
        XCTAssertEqual(afterStop?.isStale(at: now), true)
        XCTAssertEqual(afterStop?.presentationName, "Synthetic frozen operational candidate · Unqualified")
        XCTAssertEqual(controller.state, .stopped)
        XCTAssertEqual(process.stopRequests, 1)
    }

    @MainActor
    func testFailedOperationalCapturePublishesReadFailureThroughStopAndQuit() async throws {
        let parent = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("frozen-widget-failure-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: parent) }
        let store = try WidgetSnapshotStore(directoryURL: parent.appendingPathComponent("widget"), mode: .readWrite)
        let publisher = WidgetSnapshotPublisher(store: store, reload: {})
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let captured = frozenSnapshot(at: now, charge: 55)
        let feed = FrozenOperationalFeed(readings: [captured])
        let process = FrozenFixtureOperationalProcess(failOnStop: true)
        let controller = ManagedSyntheticSessionController(root: { parent.appendingPathComponent("sessions") },
                                                            makeProcess: { process })
        let nextController: @MainActor () -> ManagedSyntheticSessionController = {
            ManagedSyntheticSessionController(root: { parent.appendingPathComponent("sessions") },
                                              makeProcess: { FrozenFixtureOperationalProcess(failOnStop: true) })
        }
        try FileManager.default.createDirectory(at: parent.appendingPathComponent("sessions"),
                                                withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let model = MonitorAppModel(clock: { now }, observesWorkspace: false, isPreview: false,
                                   widgetFixtureMode: .disabled, widgetPublisher: publisher,
                                   launchArguments: ["app", "--managed-frozen-operational-session"],
                                   managedSyntheticController: controller,
                                   managedSessionControllerFactory: nextController,
                                   operationalSessionReadFactory: { _ in { await feed.read() } },
                                   operationalStart: { target in
                                       try target.start(profile: .operational) { _, launchID in
                                           ManagedSyntheticLaunch(executableURL: parent.appendingPathComponent("inert"),
                                                                  arguments: ["test", launchID])
                                       }
                                   })
        await model.startIfNeeded()
        await model.startManagedSession()
        await waitForWidget(store, charge: 55, now: now)
        XCTAssertEqual(model.readState, .ready)
        let stopped = await model.stopManagedSession()
        XCTAssertTrue(stopped)
        let afterStop = try await store.read(now: now)
        XCTAssertEqual(afterStop?.acquisition, .readFailed)
        XCTAssertEqual(afterStop?.snapshot, captured)
        model.select(UPSMonitorFormatters.sourceKey(for: captured))
        try await Task.sleep(for: .milliseconds(50))
        let afterSelection = try await store.read(now: now)
        XCTAssertEqual(afterSelection?.acquisition, .readFailed,
                       "Changing selection after Stop must not restore the stale active acquisition")

        await model.startManagedSession()
        await waitForWidget(store, charge: 55, now: now)
        XCTAssertEqual(model.readState, .ready, "A new operational session must clear the prior session's failure status")
        let mayQuit = await model.prepareToQuit()
        XCTAssertTrue(mayQuit)
        let afterQuit = try await store.read(now: now)
        XCTAssertEqual(afterQuit?.acquisition, .readFailed)
        XCTAssertEqual(afterQuit?.snapshot, captured, "A terminal failure retains the last captured UPS values")
        XCTAssertEqual(model.readState, .failed)
    }

    @MainActor
    func testOperationalStartFailureSurvivesResolvedStopAndQuit() async throws {
        let parent = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("frozen-widget-start-failure-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: parent) }
        let sessionRoot = parent.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionRoot, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let store = try WidgetSnapshotStore(directoryURL: parent.appendingPathComponent("widget"), mode: .readWrite)
        let publisher = WidgetSnapshotPublisher(store: store, reload: {})
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let process = FrozenFixtureOperationalProcess()
        let controller = ManagedSyntheticSessionController(root: { sessionRoot }, makeProcess: { process })
        let model = MonitorAppModel(clock: { now }, observesWorkspace: false, isPreview: false,
                                   widgetFixtureMode: .enabled, widgetPublisher: publisher,
                                   launchArguments: ["app", "--managed-frozen-operational-session"],
                                   managedSyntheticController: controller,
                                   operationalStart: { _ in throw ManagedSyntheticError.configuration })
        await model.startIfNeeded()
        await model.startManagedSession()
        XCTAssertEqual(model.readState, .failed)
        XCTAssertFalse(controller.launchInvoked)
        let mayQuit = await model.prepareToQuit()
        XCTAssertTrue(mayQuit)
        XCTAssertEqual(model.readState, .failed,
                       "Resolved cleanup must preserve the operational start failure in the app projection")
        let afterQuit = try await store.read(now: now)
        XCTAssertEqual(afterQuit?.acquisition, .readFailed)
    }

    @MainActor
    func testAppleReturnAfterOperationalStartFailureQuitsAsStopped() async throws {
        let parent = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("frozen-widget-apple-return-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: parent) }
        let store = try WidgetSnapshotStore(directoryURL: parent.appendingPathComponent("widget"), mode: .readWrite)
        let publisher = WidgetSnapshotPublisher(store: store, reload: {})
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let appleSample = frozenSnapshot(at: now, charge: 77)
        let sessionRoot = parent.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionRoot, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let controller = ManagedSyntheticSessionController(root: { sessionRoot }, makeProcess: { FrozenAppProcess() })
        let model = MonitorAppModel(read: { [appleSample] }, clock: { now },
                                   observesWorkspace: false, isPreview: false, widgetFixtureMode: .disabled,
                                   widgetPublisher: publisher,
                                   launchArguments: ["app"], managedSyntheticController: controller,
                                   operationalStart: { _ in throw ManagedSyntheticError.configuration })
        await model.startIfNeeded()
        await model.selectManagedOperationalMode()
        await model.startManagedSession()
        XCTAssertEqual(model.readState, .failed)
        let readFailed = try await store.read(now: now)
        XCTAssertEqual(readFailed?.acquisition, .readFailed)

        await model.useAppleBackend()
        XCTAssertFalse(model.isManagedMode)
        await waitForWidget(store, charge: 77, now: now)
        let mayQuit = await model.prepareToQuit()
        XCTAssertTrue(mayQuit)
        let afterQuit = try await store.read(now: now)
        XCTAssertEqual(afterQuit?.acquisition, .stopped,
                       "A prior operational start failure must not contaminate a healthy Apple session")
        XCTAssertEqual(afterQuit?.snapshot, appleSample)
    }

    @MainActor
    func testSpontaneousOperationalCaptureFailurePublishesAndSurvivesQuit() async throws {
        let parent = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("frozen-widget-spontaneous-failure-" + UUID().uuidString,
                                    isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: parent) }
        let sessionRoot = parent.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionRoot, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let store = try WidgetSnapshotStore(directoryURL: parent.appendingPathComponent("widget"), mode: .readWrite)
        let publisher = WidgetSnapshotPublisher(store: store, reload: {})
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let captured = frozenSnapshot(at: now, charge: 58)
        let feed = FrozenOperationalFeed(readings: [captured])
        let process = FrozenFixtureOperationalProcess(failAfterStart: true)
        let controller = ManagedSyntheticSessionController(root: { sessionRoot }, makeProcess: { process })
        let model = MonitorAppModel(clock: { now }, observesWorkspace: false, isPreview: false,
                                   widgetFixtureMode: .enabled, widgetPublisher: publisher,
                                   launchArguments: ["app", "--managed-frozen-operational-session"],
                                   managedSyntheticController: controller,
                                   operationalSessionReadFactory: { _ in { await feed.read() } },
                                   operationalStart: { target in
                                       try target.start(profile: .operational) { _, launchID in
                                           ManagedSyntheticLaunch(executableURL: parent.appendingPathComponent("inert"),
                                                                  arguments: ["test", launchID])
                                       }
                                   })
        await model.startIfNeeded()
        await model.startManagedSession()
        await waitForWidget(store, charge: 58, now: now)
        await waitForWidgetReadFailure(store, charge: 58, now: now)
        XCTAssertEqual(model.readState, .failed)
        XCTAssertEqual(process.stopRequests, 0, "The failure must arrive before any Stop or Quit action")
        let spontaneousFailure = try await store.read(now: now)
        XCTAssertEqual(spontaneousFailure?.acquisition, .readFailed)
        XCTAssertEqual(spontaneousFailure?.snapshot, captured)

        let mayQuit = await model.prepareToQuit()
        XCTAssertTrue(mayQuit)
        let afterQuit = try await store.read(now: now)
        XCTAssertEqual(afterQuit?.acquisition, .readFailed)
        XCTAssertEqual(afterQuit?.snapshot, captured)
    }

    @MainActor
    func testCleanOperationalStopReplacesTransientWidgetReadFailure() async throws {
        let parent = FileManager.default.temporaryDirectory
            .resolvingSymlinksInPath()
            .appendingPathComponent("frozen-widget-transient-failure-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: parent) }
        let sessionRoot = parent.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionRoot, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let store = try WidgetSnapshotStore(directoryURL: parent.appendingPathComponent("widget"), mode: .readWrite)
        let publisher = WidgetSnapshotPublisher(store: store, reload: {})
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let captured = frozenSnapshot(at: now, charge: 56)
        let feed = GatedOperationalFeed(snapshot: captured)
        let process = FrozenFixtureOperationalProcess()
        let controller = ManagedSyntheticSessionController(root: { sessionRoot }, makeProcess: { process })
        let model = MonitorAppModel(clock: { now }, observesWorkspace: false, isPreview: false,
                                   widgetFixtureMode: .enabled, widgetPublisher: publisher,
                                   launchArguments: ["app", "--managed-frozen-operational-session"],
                                   managedSyntheticController: controller,
                                   operationalSessionReadFactory: { _ in { try await feed.read() } },
                                   operationalStart: { target in
                                       try target.start(profile: .operational) { _, launchID in
                                           ManagedSyntheticLaunch(executableURL: parent.appendingPathComponent("inert"),
                                                                  arguments: ["test", launchID])
                                       }
                                   })
        await model.startIfNeeded()
        await model.startManagedSession()
        await waitForWidget(store, charge: 56, now: now)
        await feed.armFailure()
        for _ in 0..<900 {
            if let value = try? await store.read(now: now), value.acquisition == .readFailed { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        let failedWidget = try await store.read(now: now)
        XCTAssertEqual(failedWidget?.acquisition, .readFailed)
        let stopped = await model.stopManagedSession()
        XCTAssertTrue(stopped)
        let afterQuit = try await store.read(now: now)
        XCTAssertEqual(afterQuit?.acquisition, .stopped,
                       "A successful managed cleanup is authoritative over a transient poll failure")
        XCTAssertEqual(afterQuit?.snapshot, captured)
    }

    @MainActor
    func testPublicNilPinFailsStartWithoutProcessOrFallback() async throws {
        let reads = FrozenAppReadCounter()
        var factories = 0
        let controller = ManagedSyntheticSessionController(makeProcess: {
            factories += 1
            return FrozenAppProcess()
        })
        let model = makeModel(arguments: ["app", "--managed-frozen-operational-session"],
                              controller: controller, reads: reads)
        await model.startIfNeeded()
        await model.startManagedSession()
        XCTAssertEqual(model.readState, .failed)
        XCTAssertEqual(factories, 0)
        XCTAssertFalse(controller.launchInvoked)
        let count = await reads.count
        XCTAssertEqual(count, 0)
        let quit = await model.prepareToQuit()
        XCTAssertTrue(quit)
    }

    @MainActor
    func testFrozenFlagRejectsMixedRepeatedAndUnknownArguments() async {
        for suffix in [["--managed-frozen-operational-session"], ["--managed-bundled-operational-session"],
                       ["--managed-operational-session"], ["--managed-native-session"],
                       ["--synthetic-preview"], ["--unknown"]] {
            let reads = FrozenAppReadCounter()
            var factories = 0
            let controller = ManagedSyntheticSessionController(makeProcess: {
                factories += 1
                return FrozenAppProcess()
            })
            let model = makeModel(arguments: ["app", "--managed-frozen-operational-session"] + suffix,
                                  controller: controller, reads: reads)
            await model.startIfNeeded()
            await model.startManagedSession()
            XCTAssertEqual(model.readState, .failed)
            XCTAssertFalse(controller.attempted)
            XCTAssertEqual(factories, 0)
            let count = await reads.count
            XCTAssertEqual(count, 0)
        }
    }

    @MainActor
    private func makeModel(arguments: [String], controller: ManagedSyntheticSessionController,
                           reads: FrozenAppReadCounter, historyDirectoryURL: URL? = nil) -> MonitorAppModel {
        MonitorAppModel(read: { await reads.increment(); return [] },
            historyDirectoryURL: historyDirectoryURL,
            observesWorkspace: false, isPreview: false, widgetFixtureMode: .disabled,
            widgetSharingBootstrap: .init(directoryURL: { throw ManagedSyntheticError.configuration }, reload: {}),
            launchArguments: arguments, managedSyntheticController: controller,
            operationalSessionReadFactory: { _ in await reads.increment(); return { [] } },
            nutReadFactory: { _ in await reads.increment(); return { [] } },
            supervisedSessionReadFactory: { _ in await reads.increment(); return { [] } })
    }
}

@MainActor private final class FrozenAppProcess: ManagedSyntheticProcessHandle {
    func start(_ launch: ManagedSyntheticLaunch,
               receive: @escaping @MainActor (ManagedSyntheticProcessEvent) -> Void) throws {
        XCTFail("unadmitted frozen runtime must not launch")
    }
    func requestStop() { XCTFail("unadmitted frozen runtime has no process to stop") }
}

private actor FrozenAppReadCounter {
    private(set) var count = 0
    func increment() { count += 1 }
}

@MainActor
private func waitForWidget(_ store: WidgetSnapshotStore, charge: Double, now: Date,
                           file: StaticString = #filePath, line: UInt = #line) async {
    for _ in 0..<900 {
        if let value = try? await store.read(now: now),
           value.acquisition == .active,
           value.snapshot?.metrics.first(where: { $0.id == .batteryCharge })?.value == charge { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("Expected frozen operational widget charge \(charge)", file: file, line: line)
}

@MainActor
private func waitForWidgetReadFailure(_ store: WidgetSnapshotStore, charge: Double, now: Date,
                                      file: StaticString = #filePath, line: UInt = #line) async {
    for _ in 0..<900 {
        if let value = try? await store.read(now: now),
           value.acquisition == .readFailed,
           value.snapshot?.metrics.first(where: { $0.id == .batteryCharge })?.value == charge { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
    XCTFail("Expected terminal operational read failure for charge \(charge)", file: file, line: line)
}

private func frozenSnapshot(at date: Date, charge: Double) -> MonitorSnapshot {
    let source = MonitorSource(provider: .nut, id: "frozen-operational-fixture", sessionID: "fixture-session",
                               identityStability: .configured)
    let metric = MonitorMetric(id: .batteryCharge, value: charge, unit: .percent,
                               quality: .available, provenance: .reported)
    return MonitorSnapshot(source: source, capturedAt: date,
                           status: MonitorStatus(lineState: .onLine, quality: .available), metrics: [metric])
}

private actor FrozenOperationalFeed {
    private let readings: [MonitorSnapshot]
    private var index = 0
    init(readings: [MonitorSnapshot]) { self.readings = readings }
    func read() -> [MonitorReading] {
        let snapshot = readings[min(index, readings.count - 1)]
        index += 1
        return [MonitorReading(snapshot: snapshot)]
    }
}

private actor GatedOperationalFeed {
    private let snapshot: MonitorSnapshot
    private var shouldFail = false
    init(snapshot: MonitorSnapshot) { self.snapshot = snapshot }
    func read() throws -> [MonitorReading] {
        guard !shouldFail else { throw ManagedSyntheticError.configuration }
        return [MonitorReading(snapshot: snapshot)]
    }
    func armFailure() { shouldFail = true }
}

private actor FrozenFixtureReaderCounters {
    private(set) var apple = 0
    private(set) var nut = 0
    private(set) var operationalFactory = 0
    private(set) var directory: URL?
    func appleRead() { apple += 1 }
    func nutRead() { nut += 1 }
    func operationalFactory(_ value: URL) { operationalFactory += 1; directory = value }
    func snapshot() -> (apple: Int, nut: Int, operationalFactory: Int, directory: URL?) {
        (apple, nut, operationalFactory, directory)
    }
}

@MainActor
private final class FrozenFixtureOperationalProcess: ManagedSyntheticProcessHandle {
    private let failOnStop: Bool
    private let failAfterStart: Bool
    private var receive: (@MainActor (ManagedSyntheticProcessEvent) -> Void)?
    private var launchID = ""
    private(set) var stopRequests = 0

    init(failOnStop: Bool = false, failAfterStart: Bool = false) {
        self.failOnStop = failOnStop
        self.failAfterStart = failAfterStart
    }

    func start(_ launch: ManagedSyntheticLaunch,
               receive: @escaping @MainActor (ManagedSyntheticProcessEvent) -> Void) throws {
        launchID = launch.arguments.last ?? ""
        self.receive = receive
        if failAfterStart {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                self?.finish(failed: true)
            }
        }
    }

    func requestStop() {
        stopRequests += 1
        finish(failed: failOnStop)
    }

    private func finish(failed: Bool) {
        let runner: [String: Any] = [
            "trigger": "cancelled", "returncode": 0, "stdout_bytes": 0, "stderr_bytes": 0,
            "stdout_sha256": String(repeating: "a", count: 64), "stderr_sha256": String(repeating: "b", count: 64),
            "leader_reaped": true, "group_absent": true, "stdout_eof": true, "stderr_eof": true,
            "consumer_quiesced": true,
        ]
        let capture: [String: Any] = [
            "schema_version": 2, "protocol": "ups-monitor.continuous.v2", "state": failed ? "failed" : "stopped",
            "terminal_reason": failed ? "io_error" : "cancelled",
            "first_error": failed ? "terminal_publication_failed" as Any : NSNull(),
            "publication_error": failed ? "terminal_publication_failed" as Any : NSNull(),
            "source_id": "apcmicrolink-hidapi-operational", "session_id": String(repeating: "a", count: 32),
            "started_at_unix_ms": 1_000, "published_at_unix_ms": failed ? NSNull() as Any : 2_000 as Any, "sample_count": 2,
            "end_reason": failed ? NSNull() as Any : "cancelled" as Any, "runner_result": runner, "consumer_quiesced": true,
            "publisher_quiesced": true, "publisher_closed": true, "terminal_published": !failed,
            "ownership_resolved": true,
        ]
        let adapter: [String: Any] = ["capture_result": capture, "control_reason": "stop",
                                      "adapter_error": NSNull(), "watcher_quiesced": true,
                                      "ownership_resolved": true]
        let receipt: [String: Any] = ["protocol": "ups-monitor.managed-operational.v2", "schema_version": 2,
                                      "launch_id": launchID, "adapter": adapter]
        let data = (try? JSONSerialization.data(withJSONObject: receipt)).map { $0 + Data([10]) } ?? Data()
        receive?(.finished(.init(returnCode: 0, receipt: data, outputWithinBounds: true)))
    }
}
