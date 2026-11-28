import Foundation
import XCTest
import UPSModel
import UPSWidgetData
@testable import UPSWidgetUI

final class ContinuousWidgetPresentationTests: XCTestCase {
    @MainActor
    func testStaleSyntheticSnapshotBuildsSmallAndMediumWidgetViews() {
        let capturedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let now = capturedAt.addingTimeInterval(91)
        let source = MonitorSource(provider: .nut, id: "continuity-simulation",
                                   sessionID: "synthetic-session", identityStability: .configured)
        let snapshot = MonitorSnapshot(
            source: source,
            capturedAt: capturedAt,
            status: MonitorStatus(lineState: .onLine, quality: .available),
            metrics: [
                MonitorMetric(id: .batteryCharge, value: 81, unit: .percent,
                              quality: .available, provenance: .reported),
                MonitorMetric(id: .upsRealPower, value: 180, unit: .watts,
                              quality: .available, provenance: .driverDerived),
                MonitorMetric(id: .upsApparentPower, value: 210, unit: .voltAmps,
                              quality: .available, provenance: .driverDerived),
            ]
        )
        let stalePayload = WidgetSnapshot(publishedAt: now, acquisition: .readFailed,
                                          maximumAge: 10, snapshot: snapshot,
                                          presentationName: "Synthetic UPS · Continuity")
        let activePayload = WidgetSnapshot(publishedAt: capturedAt, acquisition: .active,
                                           maximumAge: 10, snapshot: snapshot,
                                           presentationName: "Synthetic UPS · Continuity")

        XCTAssertTrue(stalePayload.isStale(at: now))
        XCTAssertFalse(activePayload.isStale(at: capturedAt.addingTimeInterval(10)),
                       "Freshness remains inclusive at the maximum age")
        XCTAssertTrue(activePayload.isStale(at: capturedAt.addingTimeInterval(11)),
                      "An active payload becomes stale after its maximum age elapses")
        XCTAssertEqual(UPSWidgetPresentation.stateLabel(payload: stalePayload, date: now), "Read failed · stale")
        XCTAssertEqual(UPSWidgetPresentation.chargeValue(snapshot), "81%")
        XCTAssertTrue(UPSWidgetPresentation.metricValue(.upsRealPower, in: snapshot).hasSuffix("W · Driver-derived"))
        XCTAssertTrue(UPSWidgetPresentation.metricValue(.upsApparentPower, in: snapshot).hasSuffix("VA · Driver-derived"))

        _ = UPSWidgetView(payload: stalePayload, date: now, isMedium: false)
        _ = UPSWidgetView(payload: stalePayload, date: now, isMedium: true)
    }
}
