import Foundation
import XCTest
import UPSEnergy
import UPSModel
import UPSWidgetData
import UPSWidgetBridge
import UPSHistory
import UPSMonitorUI
@testable import UPSRuntime
@testable import UPSAppHost

@MainActor
final class ManagedOperationalEnergyTests: XCTestCase {
    func testManagedHistoryOptInUsesCurrentMeasurementAndClearDoesNotResurrectIt() async throws {
        let fixture = try ManagedEnergyFixture()
        defer { fixture.remove() }
        let controller = ManagedSyntheticSessionController(root: { fixture.sessionsRoot }, makeProcess: { ManagedEnergyProcess() })
        let model = makeModel(fixture: fixture, controller: controller, launchManaged: false)
        await model.startIfNeeded()
        await model.selectManagedOperationalMode()
        await model.startManagedSession()
        await waitUntil { model.selected != nil }
        XCTAssertFalse(model.recordsHistory)
        await model.setHistoryRecording(true)
        model.refresh()
        await waitUntil { model.history?.count == 1 }
        // Opt-in deliberately includes the current fresh measurement, never backfills earlier samples.
        XCTAssertEqual(model.history?.first?.capturedAt, model.selected?.capturedAt)
        await model.clearHistory()
        model.refresh()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.history?.count, 0, "A cached poll must not recreate explicitly cleared history")
        fixture.advance(by: 5)
        model.refresh()
        await waitUntil { model.history?.count == 1 }
        await model.useAppleBackend()
        XCTAssertEqual(model.backend, .apple)
        XCTAssertFalse(model.recordsHistory, "Managed opt-in must not silently enable Apple archival")
        await model.stop()
    }
    func testRealOperationalDecoderFeedsHistoryAcrossSamplesAndControlStop() async throws {
        let fixture = try ManagedEnergyFixture()
        defer { fixture.remove() }
        let controller = ManagedSyntheticSessionController(root: { fixture.sessionsRoot }, makeProcess: { ManagedEnergyProcess() })
        let model = makeModel(fixture: fixture, controller: controller, wireSamples: true)
        await model.setHistoryRecording(true)
        await model.startManagedSession()
        await waitUntil { model.history?.count == 1 }
        let directory = try XCTUnwrap(controller.workspace?.feedDirectoryURL)
        for delta in [5.0, 10.0] {
            fixture.advance(by: delta)
            try fixture.publishOperationalSample(to: directory)
            model.refresh()
            let expected = delta == 5 ? 2 : 3
            await waitUntil { model.history?.count == expected }
        }
        let stored = try XCTUnwrap(model.history)
        XCTAssertEqual(stored.map { $0.metrics.first { $0.id == .upsRealPower }?.provenance },
                       [.driverDerived, .driverDerived, .driverDerived])
        XCTAssertEqual(stored.last?.historyBreakBefore, true)
        XCTAssertEqual(Set(stored.map { $0.source.sessionID }).count, 1)
        let stopResult = await model.stopManagedSession()
        XCTAssertTrue(stopResult)
        await model.openHistoryBrowser()
        XCTAssertEqual(model.historyBrowser?.page?.records.count, 3, "Stop receipts and capture reports are not measurements")
        await model.stop()
        await model.openHistoryBrowser()
        XCTAssertEqual(model.historyBrowser?.page?.records, stored, "The same source history survives database close and reopen")
        model.historyBrowser?.close()
    }
    func testManagedHistoryArchivesOnlyDistinctOperationalSamplesAndReopensAfterStop() async throws {
        let fixture = try ManagedEnergyFixture()
        defer { fixture.remove() }
        let controller = ManagedSyntheticSessionController(root: { fixture.sessionsRoot }, makeProcess: { ManagedEnergyProcess() })
        let model = makeModel(fixture: fixture, controller: controller)
        XCTAssertTrue(model.canBrowseHistory)
        await model.setHistoryRecording(true)
        await model.startManagedSession()
        await waitUntil { model.history?.count == 1 }
        model.refresh()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.history?.count, 1, "Polling an unchanged source sample must not manufacture history")
        fixture.advance(by: 5)
        model.refresh()
        await waitUntil { model.history?.count == 2 }
        fixture.advance(by: 10)
        model.refresh()
        await waitUntil { model.history?.count == 3 }
        let snapshots = try XCTUnwrap(model.history)
        XCTAssertEqual(snapshots.last?.historyBreakBefore, true, "Skipped slots must split even a short plot interval")
        let plot = try HistoryPlotBuilder.build(snapshots: snapshots, source: snapshots[0].source,
                                               metric: .upsRealPower, maximumGap: 20)
        XCTAssertEqual(plot.points.map(\.segment), [0, 0, 1])
        let stopped = await model.stopManagedSession()
        XCTAssertTrue(stopped)
        await model.stop()
        await model.openHistoryBrowser()
        XCTAssertEqual(model.historyBrowser?.page?.records.count, 3, "Browsing a stopped reader must reopen only the local database")
        XCTAssertFalse(model.canRecordHistory)
        let data = try XCTUnwrap(model.historyBrowser).exportData(.json)
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(text.contains(fixture.container.path), "Archive export must not contain local evidence paths")
        XCTAssertFalse(text.contains("fixture-reader"), "Launch and control data must not enter measurement history")
        model.historyBrowser?.close()
    }

    func testManagedWidgetFixtureCannotCreateHistoryStorage() async throws {
        let fixture = try ManagedEnergyFixture()
        defer { fixture.remove() }
        let controller = ManagedSyntheticSessionController(root: { fixture.sessionsRoot }, makeProcess: { ManagedEnergyProcess() })
        let model = makeModel(fixture: fixture, controller: controller, widgetFixtureMode: .enabled)
        await model.setHistoryRecording(true)
        await model.openHistoryBrowser()
        XCTAssertFalse(model.recordsHistory)
        XCTAssertFalse(model.canBrowseHistory)
        XCTAssertNil(model.historyBrowser)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixture.container.appendingPathComponent("history").path))
        await model.stop()
    }
    func testOperationalEnergyUsesObservedWTimeAndBreaksOnSequenceGapOrRegression() async throws {
        let fixture = try ManagedEnergyFixture()
        defer { fixture.remove() }
        let process = ManagedEnergyProcess()
        let controller = ManagedSyntheticSessionController(root: { fixture.sessionsRoot }, makeProcess: { process })
        fixture.setOperationalTiming(sequence: 1, slot: 0, missedSlots: 0,
                                     elapsedMilliseconds: 4_200, powerObservedMilliseconds: 4_200)
        fixture.advance(by: 5.24)
        let model = makeModel(fixture: fixture, controller: controller, sessionID: "energy-source-timing")

        await model.startManagedSession()
        await waitUntil { model.energyEstimates.count > 1 && model.energyEstimates[1].state == .collecting }

        fixture.advance(by: 5.24)
        fixture.setOperationalTiming(sequence: 2, slot: 1, missedSlots: 0,
                                     elapsedMilliseconds: 8_400, powerObservedMilliseconds: 8_400)
        model.refresh()
        await waitUntil { model.selected?.capturedAt == fixture.date }
        XCTAssertEqual(try upsEstimate(model).coveredDurationSeconds, 4.2, accuracy: 1e-9,
                       "Energy coverage follows the 4.2 s source interval, not the 5.24 s app poll")

        fixture.advance(by: 5.24)
        fixture.setOperationalTiming(sequence: 3, slot: 2, missedSlots: 0,
                                     elapsedMilliseconds: 14_600, powerObservedMilliseconds: 14_600)
        model.refresh()
        await waitUntil { model.selected?.capturedAt == fixture.date }
        XCTAssertEqual(try upsEstimate(model).coveredDurationSeconds, 10.4, accuracy: 1e-9,
                       "The next interval follows the 6.2 s observed source interval")
        XCTAssertEqual(try XCTUnwrap(upsEstimate(model).energyWh), 10.4, accuracy: 1e-9)

        fixture.advance(by: 5.24)
        fixture.setOperationalTiming(sequence: 5, slot: 4, missedSlots: 0,
                                     elapsedMilliseconds: 20_000, powerObservedMilliseconds: 20_000)
        model.refresh()
        await waitUntil { model.selected?.capturedAt == fixture.date }
        XCTAssertEqual(try upsEstimate(model).coveredDurationSeconds, 10.4, accuracy: 1e-9,
                       "A skipped sample sequence must not add the intervening interval")

        fixture.advance(by: 5.24)
        fixture.setOperationalTiming(sequence: 6, slot: 5, missedSlots: 0,
                                     elapsedMilliseconds: 25_000, powerObservedMilliseconds: 25_000)
        model.refresh()
        await waitUntil { model.selected?.capturedAt == fixture.date }
        XCTAssertEqual(try upsEstimate(model).coveredDurationSeconds, 15.4, accuracy: 1e-9)

        fixture.advance(by: 5.24)
        fixture.setOperationalTiming(sequence: 4, slot: 3, missedSlots: 0,
                                     elapsedMilliseconds: 16_000, powerObservedMilliseconds: 16_000)
        model.refresh()
        await waitUntil { model.selected?.capturedAt == fixture.date }
        XCTAssertEqual(try upsEstimate(model).coveredDurationSeconds, 15.4, accuracy: 1e-9,
                       "A regressing sequence is rejected and contributes no coverage")
        await model.stopManagedSession()
        await model.stop()
    }

    func testFreshOperationalSamplesAccumulateAndGapAddsNoCoverage() async throws {
        let fixture = try ManagedEnergyFixture()
        defer { fixture.remove() }
        let widgetStore = try WidgetSnapshotStore(directoryURL: fixture.container.appendingPathComponent("widget"),
                                                  mode: .readWrite)
        let publisher = WidgetSnapshotPublisher(store: widgetStore, reload: {})
        let process = ManagedEnergyProcess()
        let controller = ManagedSyntheticSessionController(root: { fixture.sessionsRoot }, makeProcess: { process })
        let model = makeModel(fixture: fixture, controller: controller, widgetPublisher: publisher,
                              sessionID: "energy-session-one")

        await model.startManagedSession()
        await waitUntil { model.energyEstimates.count > 1 && model.energyEstimates[1].state == .collecting }
        XCTAssertEqual(model.energyEstimates.count, 2)
        XCTAssertFalse(model.recordsHistory)
        XCTAssertFalse(model.canExportEnergy)

        fixture.advance(by: 5)
        model.refresh()
        await waitUntil { model.energyEstimates.count > 1 && model.energyEstimates[1].coveredDurationSeconds == 5 }
        XCTAssertEqual(try XCTUnwrap(upsEstimate(model).energyWh), 5, accuracy: 1e-9)
        await waitForWidgetEnergy(widgetStore, energyWh: 5, coverageSeconds: 5, now: fixture.date)
        let activeWidgetValue = try await widgetStore.read(now: fixture.date)
        let activeWidget = try XCTUnwrap(activeWidgetValue)
        XCTAssertEqual(activeWidget.estimatedEnergyWh, 5)
        XCTAssertEqual(activeWidget.energyCoverageSeconds, 5)

        fixture.advance(by: 16)
        model.refresh()
        await waitUntil { model.selected?.capturedAt == fixture.date }
        XCTAssertEqual(try upsEstimate(model).coveredDurationSeconds, 5,
                       "A gap beyond the tracker limit must not add estimated coverage")
        XCTAssertEqual(try XCTUnwrap(upsEstimate(model).energyWh), 5, accuracy: 1e-9)
        XCTAssertEqual(try upsEstimate(model).gapOrBreakCount, 1)

        fixture.advance(by: 4)
        model.refresh()
        await waitUntil { model.energyEstimates.count > 1 && model.energyEstimates[1].coveredDurationSeconds == 10 }
        XCTAssertEqual(try XCTUnwrap(upsEstimate(model).energyWh), 10, accuracy: 1e-9)
        await model.stopManagedSession()
        XCTAssertEqual(try upsEstimate(model).state, .paused)
        XCTAssertEqual(try XCTUnwrap(upsEstimate(model).energyWh), 10, accuracy: 1e-9)
        XCTAssertEqual(try upsEstimate(model).coveredDurationSeconds, 10)
        XCTAssertFalse(model.canExportEnergy)
        await waitForWidgetEnergy(widgetStore, energyWh: 10, coverageSeconds: 10, now: fixture.date)
        let stoppedWidgetValue = try await widgetStore.read(now: fixture.date)
        let stoppedWidget = try XCTUnwrap(stoppedWidgetValue)
        XCTAssertEqual(stoppedWidget.estimatedEnergyWh, 10)
        await model.stop()
    }

    func testNewManagedRunStartsWithoutBorrowingPriorSessionCoverage() async throws {
        let fixture = try ManagedEnergyFixture()
        defer { fixture.remove() }

        let firstProcess = ManagedEnergyProcess()
        let firstController = ManagedSyntheticSessionController(root: { fixture.sessionsRoot }, makeProcess: { firstProcess })
        let firstModel = makeModel(fixture: fixture, controller: firstController, sessionID: "energy-session-one")
        await firstModel.setHistoryRecording(true)
        await firstModel.startManagedSession()
        await waitUntil { firstModel.energyEstimates.count > 1 && firstModel.energyEstimates[1].state == .collecting }
        fixture.advance(by: 5)
        firstModel.refresh()
        await waitUntil { firstModel.energyEstimates.count > 1 && firstModel.energyEstimates[1].coveredDurationSeconds == 5 }
        await firstModel.stopManagedSession()
        XCTAssertEqual(try XCTUnwrap(upsEstimate(firstModel).energyWh), 5, accuracy: 1e-9)
        await firstModel.stop()

        fixture.advance(by: 100)
        let secondProcess = ManagedEnergyProcess()
        let secondController = ManagedSyntheticSessionController(root: { fixture.sessionsRoot }, makeProcess: { secondProcess })
        let secondModel = makeModel(fixture: fixture, controller: secondController, sessionID: "energy-session-two")
        await secondModel.setHistoryRecording(true)
        await secondModel.startManagedSession()
        await waitUntil { secondModel.energyEstimates.count > 1 && secondModel.energyEstimates[1].state == .collecting }
        XCTAssertNil(try upsEstimate(secondModel).energyWh,
                     "A new run starts with no prior-session energy total")
        XCTAssertEqual(try upsEstimate(secondModel).coveredDurationSeconds, 0)
        await secondModel.stopManagedSession()
        await secondModel.openHistoryBrowser()
        XCTAssertEqual(secondModel.historyBrowser?.sessions.count, 2, "Managed runs keep their original, distinct source sessions")
        await secondModel.stop()
    }

    private func makeModel(fixture: ManagedEnergyFixture,
                           controller: ManagedSyntheticSessionController,
                           widgetPublisher: WidgetSnapshotPublisher? = nil,
                           sessionID: String = "energy-session-one",
                           widgetFixtureMode: WidgetFixtureMode = .disabled,
                           wireSamples: Bool = false,
                           launchManaged: Bool = true) -> MonitorAppModel {
        let reader: @Sendable (URL) async throws -> MonitorCoordinator.ReadWithPresentation = { _ in
            {
                let timing = fixture.operationalTiming
                return fixture.read(sessionID: sessionID).map {
                    MonitorReading(snapshot: $0, operationalSampleTiming: timing)
                }
            }
        }
        let wireReader: @Sendable (URL) async throws -> MonitorCoordinator.ReadWithPresentation = { directory in
            let decoder = try await NUTOperationalSampleReader.connect(directoryURL: directory,
                clock: { fixture.date }, monotonicClock: { fixture.uptime })
            return { try await decoder.readWithTiming() }
        }
        let start: @MainActor (ManagedSyntheticSessionController) throws -> URL = { target in
            let directory = try target.start(profile: ManagedRuntimeProfile.operational) { _, launchID in
                ManagedSyntheticLaunch(executableURL: fixture.root.appendingPathComponent("fixture-reader"),
                                       arguments: ["fixture-reader", launchID])
            }
            if wireSamples { try fixture.publishOperationalSample(to: directory) }
            return directory
        }
        return MonitorAppModel(read: { [] }, clock: { fixture.date }, monotonicClock: { fixture.uptime },
            historyDirectoryURL: fixture.container.appendingPathComponent("history"),
            observesWorkspace: false, isPreview: false, widgetFixtureMode: widgetFixtureMode,
            widgetPublisher: widgetPublisher,
            widgetSharingBootstrap: .init(directoryURL: { throw ManagedSyntheticError.configuration }, reload: {}),
            launchArguments: launchManaged ? ["app", "--managed-operational-session"] : ["app"],
            managedSyntheticController: controller,
            operationalSessionReadFactory: wireSamples ? wireReader : reader,
            operationalStart: start)
    }

    private func waitUntil(_ predicate: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<300 {
            if predicate() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Managed energy state did not reach the expected value", file: file, line: line)
    }

    private func upsEstimate(_ model: MonitorAppModel, file: StaticString = #filePath,
                             line: UInt = #line) throws -> MonitorEnergyEstimate {
        try XCTUnwrap(model.energyEstimates.first(where: { $0.channel == .ups }), file: file, line: line)
    }

    private func waitForWidgetEnergy(_ store: WidgetSnapshotStore, energyWh: Double,
                                     coverageSeconds: Double, now: Date) async {
        for _ in 0..<300 {
            if let value = try? await store.read(now: now),
               value.estimatedEnergyWh == energyWh,
               value.energyCoverageSeconds == coverageSeconds { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Widget did not publish the expected estimated energy and coverage")
    }
}

private final class ManagedEnergyFixture: @unchecked Sendable {
    private let lock = NSLock()
    private var monotonic: TimeInterval = 100
    private let origin = Date(timeIntervalSince1970: 1_800_000_000)
    let container: URL
    let sessionsRoot: URL
    private var timingOverride: MonitorOperationalSampleTiming?
    var root: URL { container }

    init() throws {
        container = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        sessionsRoot = container.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionsRoot, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    var uptime: TimeInterval { lock.withLock { monotonic } }
    var date: Date { origin.addingTimeInterval(uptime - 100) }
    var operationalTiming: MonitorOperationalSampleTiming {
        lock.withLock {
            if let timingOverride { return timingOverride }
            let elapsed = max(0, Int(((monotonic - 100) / 5).rounded(.down)) * 5_000)
            let slot = elapsed / 5_000
            return MonitorOperationalSampleTiming(sequence: slot + 1, slot: slot, missedSlots: 0,
                                                 elapsedMilliseconds: elapsed,
                                                 upsRealPowerObservedElapsedMilliseconds: elapsed,
                                                 upsRealPowerObservedAt: origin.addingTimeInterval(Double(elapsed) / 1_000))!
        }
    }
    func setOperationalTiming(sequence: Int, slot: Int, missedSlots: Int,
                               elapsedMilliseconds: Int, powerObservedMilliseconds: Int) {
        lock.withLock {
            timingOverride = MonitorOperationalSampleTiming(
                sequence: sequence, slot: slot, missedSlots: missedSlots,
                elapsedMilliseconds: elapsedMilliseconds,
                upsRealPowerObservedElapsedMilliseconds: powerObservedMilliseconds,
                upsRealPowerObservedAt: origin.addingTimeInterval(Double(powerObservedMilliseconds) / 1_000))!
        }
    }
    func advance(by amount: TimeInterval) { lock.withLock { monotonic += amount } }

    func read(sessionID: String) -> [MonitorSnapshot] {
        let captured = date
        return [MonitorSnapshot(source: MonitorSource(provider: .nut, id: "apcmicrolink-hidapi-operational",
                                                       sessionID: sessionID, identityStability: .configured),
            capturedAt: captured, status: MonitorStatus(lineState: .onLine, quality: .available),
            metrics: [MonitorMetric(id: .upsRealPower, value: 3_600, unit: .watts,
                                    quality: .available, provenance: .reported)])]
    }

    func publishOperationalSample(to directory: URL) throws {
        let timing = operationalTiming
        let ms = timing.elapsedMilliseconds
        let reported = ["ups.status", "battery.charge", "battery.runtime", "battery.voltage", "battery.temperature",
                        "ups.temperature", "input.voltage", "input.frequency", "output.voltage", "output.current",
                        "output.frequency", "ups.load", "experimental.ups.load.apparent"]
        let values = ["ups.status": "OL", "battery.charge": "80", "ups.realpower": "240", "ups.power": "300",
                      "ups.load": "24", "experimental.ups.load.apparent": "20",
                      "ups.realpower.nominal": "1000", "ups.power.nominal": "1500"]
        var fields: [String: [String: Any]] = [:]
        for (kind, names) in [("reported", reported), ("static", ["ups.realpower.nominal", "ups.power.nominal"]),
                              ("driverDerived", ["ups.realpower", "ups.power"])] {
            for key in names {
                if let value = values[key] {
                    fields[key] = ["kind": kind, "state": "observed", "value": value, "observed_ms": kind == "static" ? 0 : ms]
                } else {
                    fields[key] = ["kind": kind, "state": "unavailable", "value": NSNull(), "observed_ms": NSNull()]
                }
            }
        }
        let proto = "ups-monitor.continuous.v2"
        let sample: [String: Any] = ["protocol": proto, "schema_version": 2, "type": "sample",
            "sequence": timing.sequence, "slot": timing.slot, "elapsed_ms": ms, "missed_slots": timing.missedSlots,
            "fields": fields]
        let started = Int64(origin.timeIntervalSince1970 * 1000)
        let envelope: [String: Any] = ["protocol": proto, "schema_version": 2, "source_id": "operational-source",
            "session_id": "0123456789abcdef0123456789abcdef", "state": "active", "started_at_unix_ms": started,
            "published_at_unix_ms": started + Int64(ms), "terminal_reason": NSNull(), "sample": sample]
        let url = directory.appendingPathComponent("sample.json")
        try JSONSerialization.data(withJSONObject: envelope).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func remove() { try? FileManager.default.removeItem(at: container) }
}

@MainActor
private final class ManagedEnergyProcess: ManagedSyntheticProcessHandle {
    private var receive: (@MainActor (ManagedSyntheticProcessEvent) -> Void)?
    private var launchID = ""
    private var finished = false

    func start(_ launch: ManagedSyntheticLaunch,
               receive: @escaping @MainActor (ManagedSyntheticProcessEvent) -> Void) throws {
        launchID = launch.arguments.last ?? ""
        self.receive = receive
    }

    func requestStop() {
        guard !finished else { return }
        finished = true
        let runner: [String: Any] = ["trigger": "cancelled", "returncode": 0,
            "stdout_bytes": 0, "stderr_bytes": 0,
            "stdout_sha256": String(repeating: "a", count: 64), "stderr_sha256": String(repeating: "b", count: 64),
            "leader_reaped": true, "group_absent": true, "stdout_eof": true,
            "stderr_eof": true, "consumer_quiesced": true]
        let capture: [String: Any] = ["schema_version": 2, "protocol": "ups-monitor.continuous.v2",
            "state": "stopped", "terminal_reason": "cancelled", "first_error": NSNull(),
            "publication_error": NSNull(), "source_id": "apcmicrolink-hidapi-operational",
            "session_id": String(repeating: "a", count: 32), "started_at_unix_ms": 1_000,
            "published_at_unix_ms": 2_000, "sample_count": 1, "end_reason": "cancelled",
            "runner_result": runner, "consumer_quiesced": true, "publisher_quiesced": true,
            "publisher_closed": true, "terminal_published": true, "ownership_resolved": true]
        let adapter: [String: Any] = ["capture_result": capture, "control_reason": "stop",
            "adapter_error": NSNull(), "watcher_quiesced": true, "ownership_resolved": true]
        let envelope: [String: Any] = ["protocol": "ups-monitor.managed-operational.v2",
            "schema_version": 2, "launch_id": launchID, "adapter": adapter]
        let data = (try? JSONSerialization.data(withJSONObject: envelope)).map { $0 + Data([10]) } ?? Data()
        receive?(.finished(.init(returnCode: 0, receipt: data, outputWithinBounds: true)))
    }
}
