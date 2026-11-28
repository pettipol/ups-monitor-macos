import Foundation
import XCTest
import UPSModel
import UPSWidgetBridge
import UPSWidgetData
import UPSRuntime
@testable import UPSAppHost

@MainActor
final class ContinuousUseSimulationTests: XCTestCase {
    func testSyntheticFeedAndWidgetRemainLiveBeyondNinetySecondsThenStopCleanly() async throws {
        guard let root = ProcessInfo.processInfo.environment["UPS_CONTINUITY_SIM_ROOT"] else {
            throw XCTSkip("Set UPS_CONTINUITY_SIM_ROOT to run the bounded, real-time continuity simulation")
        }

        let rootURL = URL(fileURLWithPath: root, isDirectory: true).standardizedFileURL
        let runURL = rootURL.appendingPathComponent("run-" + UUID().uuidString, isDirectory: true)
        let feedURL = runURL.appendingPathComponent("feed", isDirectory: true)
        let widgetURL = runURL.appendingPathComponent("widget", isDirectory: true)
        try FileManager.default.createDirectory(at: runURL, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: runURL) }
        try FileManager.default.createDirectory(at: feedURL, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])

        let feed = TimedSyntheticFeed()
        let store = try WidgetSnapshotStore(directoryURL: widgetURL, mode: .readWrite)
        let publisher = WidgetSnapshotPublisher(store: store, reload: {})
        let appleCalls = SyntheticCallCounter()
        let model = MonitorAppModel(
            read: { await appleCalls.increment(); return [] },
            observesWorkspace: false,
            isPreview: false,
            widgetFixtureMode: .disabled,
            widgetPublisher: publisher,
            launchArguments: ["ups-monitor-test", "--synthetic-session-feed", feedURL.path],
            supervisedSessionReadFactory: { _ in
                { try await feed.read() }
            }
        )

        let monotonic = ContinuousClock()
        let startedAt = monotonic.now
        let afterThreshold = startedAt.advanced(by: .seconds(90))
        do {
            await model.startIfNeeded()
            try await waitUntil(timeout: .seconds(10)) { model.readState == .ready }
            let first = try XCTUnwrap(model.selected)
            XCTAssertEqual(first.metrics.first(where: { $0.id == .batteryCharge })?.value, 81)
            let firstWidget = try await waitForWidget(store, acquisition: .active, timeout: .seconds(10))
            XCTAssertEqual(firstWidget?.snapshot?.source.id, "continuity-simulation")
            XCTAssertEqual(model.backend, .supervisedSession)
            XCTAssertFalse(model.recordsHistory)
            XCTAssertFalse(model.alerts.isEnabled)

            try await waitUntil(timeout: .seconds(115)) {
                guard monotonic.now >= afterThreshold else { return false }
                guard let matching = await feed.capture(matching: model.selected?.capturedAt) else { return false }
                return matching.instant >= afterThreshold
            }
            let samples = await feed.captureRecords()
            XCTAssertTrue(samples.contains(where: { $0.instant < afterThreshold }),
                          "At least one fresh sample must arrive before 90 seconds")
            XCTAssertTrue(samples.contains(where: { $0.instant >= afterThreshold }),
                          "A fresh sample must arrive after 90 seconds")
            let latestBeforeFailure = try XCTUnwrap(model.selected)
            var currentWidget: WidgetSnapshot?
            try await waitUntil(timeout: .seconds(10)) {
                currentWidget = try? await store.read(now: Date())
                guard let payload = currentWidget, payload.acquisition == .active,
                      let captured = payload.snapshot else { return false }
                return captured.source == latestBeforeFailure.source
                    && captured.capturedAt >= latestBeforeFailure.capturedAt
            }

            await feed.failFutureReads()
            model.refresh()
            try await waitUntil(timeout: .seconds(10)) { model.readState == .failed }
            let readFailed = try await waitForWidget(store, acquisition: .readFailed, timeout: .seconds(10))
            let retained = try XCTUnwrap(readFailed?.snapshot)
            let lastActive = try XCTUnwrap(currentWidget?.snapshot)
            XCTAssertEqual(retained.source, lastActive.source)
            XCTAssertGreaterThanOrEqual(retained.capturedAt, lastActive.capturedAt)
            let retainedCapture = await feed.capture(matching: retained.capturedAt)
            XCTAssertNotNil(retainedCapture, "Failure must retain an actual sample from the fixture")
            XCTAssertTrue(readFailed?.isStale(at: Date()) == true,
                          "Read failure must mark the retained snapshot stale immediately")

            await model.stop()
            XCTAssertEqual(model.readState, .stopped)
            let stoppedWidget = try await store.read(now: Date())
            XCTAssertEqual(stoppedWidget?.acquisition, .stopped)
            XCTAssertTrue(stoppedWidget?.isStale(at: Date()) == true,
                          "Stop must publish the retained snapshot as stale")

            let attemptsAtStop = await feed.attemptCount()
            try await Task.sleep(for: .seconds(6))
            let attemptsAfterStop = await feed.attemptCount()
            XCTAssertEqual(attemptsAfterStop, attemptsAtStop, "Stop must leave no polling attempts active")
            let quitAllowed = await model.prepareToQuit()
            XCTAssertTrue(quitAllowed, "Quit should complete after the model has stopped")
            let appleReadCount = await appleCalls.value()
            XCTAssertEqual(appleReadCount, 0, "The simulation must never call Apple power-source enumeration")
        } catch {
            await model.stop()
            throw error
        }

        try FileManager.default.removeItem(at: runURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: runURL.path), "The owned feed and widget fixture must be removed")
    }

    private func waitUntil(timeout: Duration,
                           condition: @escaping @MainActor () async -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while clock.now < deadline {
            if await condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("Condition did not become true within \(timeout)")
        throw SimulationTimeout.expired
    }

    private func waitForWidget(_ store: WidgetSnapshotStore, acquisition: WidgetAcquisition,
                               timeout: Duration) async throws -> WidgetSnapshot? {
        var found: WidgetSnapshot?
        try await waitUntil(timeout: timeout) {
            found = try? await store.read(now: Date())
            return found?.acquisition == acquisition
        }
        return found
    }
}

private actor TimedSyntheticFeed {
    private var captureRecordsValue: [SyntheticCaptureRecord] = []
    private var attempts = 0
    private var isFailing = false

    func read() throws -> [MonitorReading] {
        attempts += 1
        guard !isFailing else { throw SyntheticFeedError.closed }
        let now = Date()
        let record = SyntheticCaptureRecord(date: now, instant: ContinuousClock.now)
        captureRecordsValue.append(record)
        let source = MonitorSource(provider: .nut, id: "continuity-simulation",
                                   sessionID: "synthetic-session", identityStability: .configured)
        let snapshot = MonitorSnapshot(
            source: source,
            capturedAt: now,
            status: MonitorStatus(lineState: .onLine, quality: .available),
            metrics: [MonitorMetric(id: .batteryCharge, value: 81, unit: .percent,
                                    quality: .available, provenance: .reported)]
        )
        return [MonitorReading(snapshot: snapshot, presentationName: "Synthetic UPS · Continuity")]
    }

    func failFutureReads() { isFailing = true }
    func captureRecords() -> [SyntheticCaptureRecord] { captureRecordsValue }
    func capture(matching date: Date?) -> SyntheticCaptureRecord? {
        guard let date else { return nil }
        return captureRecordsValue.first(where: { $0.date == date })
    }
    func attemptCount() -> Int { attempts }
}

private struct SyntheticCaptureRecord: Sendable {
    let date: Date
    let instant: ContinuousClock.Instant
}

private actor SyntheticCallCounter {
    private var calls = 0
    func increment() { calls += 1 }
    func value() -> Int { calls }
}

private enum SyntheticFeedError: Error { case closed }
private enum SimulationTimeout: Error { case expired }
