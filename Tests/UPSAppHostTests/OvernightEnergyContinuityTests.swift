import Foundation
import XCTest
import UPSModel
import UPSEnergy
import UPSWidgetData

final class OvernightEnergyContinuityTests: XCTestCase {
    func testLogicalOvernightEnergySkipsUnsupportedGapAndStartsFreshSession() async throws {
        // This is a deterministic logical timeline, not an eight-hour wall-clock run.
        let start = Date(timeIntervalSince1970: 1_800_050_400) // 22:00 UTC
        let source = MonitorSource(provider: .nut, id: "synthetic-ups", sessionID: "session-one",
                                   identityStability: .configured)
        var tracker = MonitorEnergyTracker()

        // Match the production coordinator's five-second cadence and the tracker's ten-second
        // continuity limit. Two covered hours precede midnight; UPS power is driver-derived.
        for elapsed in stride(from: 0.0, through: 7_200.0, by: 5.0) {
            observe(&tracker, source: source, start: start, elapsed: elapsed, input: 1_000, ups: 500)
        }

        // A known unsupported interval breaks coverage. Its duration must not enter either total.
        for elapsed in stride(from: 7_205.0, to: 14_400.0, by: 5.0) {
            observe(&tracker, source: source, start: start, elapsed: elapsed, input: nil, ups: nil)
        }
        let interrupted = try XCTUnwrap(tracker.summaries.first { $0.channel == .ups })
        XCTAssertEqual(interrupted.state, .paused)
        XCTAssertEqual(interrupted.coveredDurationSeconds, 7_200)
        XCTAssertEqual(interrupted.gapOrBreakCount, 1)

        // Four more covered hours after midnight. The first valid sample only primes recovery.
        for elapsed in stride(from: 14_400.0, through: 28_800.0, by: 5.0) {
            observe(&tracker, source: source, start: start, elapsed: elapsed, input: 2_000, ups: 800)
        }

        let input = try XCTUnwrap(tracker.summaries.first { $0.channel == .input })
        let ups = try XCTUnwrap(tracker.summaries.first { $0.channel == .ups })
        XCTAssertEqual(input.energyWh ?? -1, 10_000, accuracy: 1e-9)
        XCTAssertEqual(ups.energyWh ?? -1, 4_200, accuracy: 1e-9)
        XCTAssertEqual(input.coveredDurationSeconds, 21_600)
        XCTAssertEqual(ups.coveredDurationSeconds, 21_600)
        XCTAssertEqual(input.gapOrBreakCount, 1)
        XCTAssertEqual(ups.gapOrBreakCount, 1)
        XCTAssertEqual(input.powerProvenances, [.reported])
        XCTAssertEqual(ups.powerProvenances, [.driverDerived])

        // The serialized widget path carries the independently checked UPS summary.
        let finalDate = start.addingTimeInterval(28_800)
        let latest = snapshot(source: source, at: finalDate, input: 2_000, ups: 800)
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ups-overnight-widget-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try WidgetSnapshotStore(directoryURL: directory, mode: .readWrite)
        let payload = WidgetSnapshot(publishedAt: finalDate, acquisition: .active, maximumAge: 10,
                                     snapshot: latest, estimatedEnergyWh: ups.energyWh,
                                     energyCoverageSeconds: ups.coveredDurationSeconds)
        try await store.write(payload, now: finalDate)
        let decoded = try await store.read(now: finalDate)
        XCTAssertEqual(decoded?.estimatedEnergyWh ?? -1, 4_200, accuracy: 1e-9)
        XCTAssertEqual(decoded?.energyCoverageSeconds, 21_600)

        // Stop closes the current segment; a new session starts with no inherited total.
        tracker.pause()
        XCTAssertEqual(tracker.summaries.first { $0.channel == .ups }?.energyWh ?? -1, 4_200, accuracy: 1e-9)
        let nextSource = MonitorSource(provider: .nut, id: "synthetic-ups", sessionID: "session-two",
                                       identityStability: .configured)
        observe(&tracker, source: nextSource, start: start, elapsed: 32_400, input: 900, ups: 300)
        let newSessionUPS = try XCTUnwrap(tracker.summaries.first { $0.channel == .ups })
        XCTAssertEqual(newSessionUPS.source, nextSource)
        XCTAssertNil(newSessionUPS.energyWh)
        XCTAssertEqual(newSessionUPS.coveredDurationSeconds, 0)
        XCTAssertEqual(newSessionUPS.state, .collecting)
    }

    private func observe(_ tracker: inout MonitorEnergyTracker, source: MonitorSource, start: Date,
                        elapsed: TimeInterval, input: Double?, ups: Double?) {
        let date = start.addingTimeInterval(elapsed)
        tracker.observe(snapshot: snapshot(source: source, at: date, input: input, ups: ups),
                        acquisitionSucceeded: true, now: date, monotonicSeconds: elapsed)
    }

    private func snapshot(source: MonitorSource, at date: Date, input: Double?, ups: Double?) -> MonitorSnapshot {
        var metrics: [MonitorMetric] = []
        if let input {
            metrics.append(MonitorMetric(id: .inputRealPower, value: input, unit: .watts,
                                         quality: .available, provenance: .reported))
        }
        if let ups {
            metrics.append(MonitorMetric(id: .upsRealPower, value: ups, unit: .watts,
                                         quality: .available, provenance: .driverDerived))
        }
        return MonitorSnapshot(source: source, capturedAt: date,
                               status: MonitorStatus(lineState: .onLine, quality: .available), metrics: metrics)
    }
}
