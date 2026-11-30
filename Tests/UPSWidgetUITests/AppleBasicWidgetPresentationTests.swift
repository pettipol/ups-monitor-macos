import AppKit
import SwiftUI
import UPSModel
import UPSWidgetData
import XCTest
@testable import UPSWidgetUI

final class AppleBasicWidgetPresentationTests: XCTestCase {
    private let captured = Date(timeIntervalSince1970: 1_800_000_000)

    func testAppleBasicRequiresAllSixFieldsAbsentOrUnavailable() {
        let absent = makeSnapshot()
        XCTAssertTrue(UPSWidgetPresentation.isAppleBasic(absent))
        XCTAssertEqual(UPSWidgetPresentation.visibleMediumMetricIDs(absent), [])
        let unavailable = makeSnapshot(metrics: UPSWidgetPresentation.mediumMetricIDs.map {
            MonitorMetric(id: $0, value: nil, unit: $0.allowedUnit, quality: .unavailable, provenance: .reported)
        })
        XCTAssertTrue(UPSWidgetPresentation.isAppleBasic(unavailable))
        XCTAssertFalse(UPSWidgetPresentation.isAppleBasic(makeSnapshot(provider: .nut)))
        XCTAssertEqual(UPSWidgetPresentation.visibleMediumMetricIDs(makeSnapshot(provider: .nut)),
                       UPSWidgetPresentation.mediumMetricIDs, "Managed/NUT presentation keeps its six fields")
    }

    func testApplePartialCoveragePreservesZeroUnitsAndDegradedFields() {
        for quality in [MonitorMetricQuality.available, .invalid, .calculating] {
            let snapshot = makeSnapshot(metrics: [
                MonitorMetric(id: .upsRealPower, value: quality == .available ? 0 : nil,
                              unit: .watts, quality: quality, provenance: .reported)
            ])
            XCTAssertFalse(UPSWidgetPresentation.isAppleBasic(snapshot))
            XCTAssertEqual(UPSWidgetPresentation.visibleMediumMetricIDs(snapshot), [.upsRealPower])
            XCTAssertNotEqual(UPSWidgetPresentation.metricValue(.upsRealPower, in: snapshot), "Not reported")
        }
        let sixErrors = makeSnapshot(metrics: UPSWidgetPresentation.mediumMetricIDs.map {
            MonitorMetric(id: $0, value: nil, unit: $0.allowedUnit, quality: .invalid, provenance: .reported)
        })
        XCTAssertFalse(UPSWidgetPresentation.isAppleBasic(sixErrors), "Six errors are not six absent fields")
        XCTAssertEqual(UPSWidgetPresentation.visibleMediumMetricIDs(sixErrors).count, 6)
        XCTAssertEqual(UPSWidgetPresentation.chargeValue(sixErrors), "0%")
    }

    func testCaptureStatusNeverClaimsCurrentProcessOrCurrentLineState() {
        let source = makeSnapshot()
        for acquisition in [WidgetAcquisition.active, .readFailed, .stopped] {
            let payload = WidgetSnapshot(publishedAt: captured, acquisition: acquisition,
                                         maximumAge: 10, snapshot: source)
            let text = UPSWidgetPresentation.statusLine(payload: payload, date: captured.addingTimeInterval(11))
            XCTAssertTrue(text.contains("stale"))
            XCTAssertTrue(text.contains("On line at capture"))
            XCTAssertFalse(text.lowercased().contains("running"))
            XCTAssertFalse(text.lowercased().contains("live"))
        }
        let fresh = WidgetSnapshot(publishedAt: captured, acquisition: .active, maximumAge: 10, snapshot: source)
        XCTAssertEqual(UPSWidgetPresentation.statusLine(payload: fresh, date: captured),
                       "Last read · On line at capture")
        for quality in [MonitorStatusQuality.unavailable, .invalid, .unqualified] {
            let degraded = WidgetSnapshot(publishedAt: captured, acquisition: .active, maximumAge: 10,
                                          snapshot: makeSnapshot(statusQuality: quality))
            XCTAssertFalse(UPSWidgetPresentation.statusLine(payload: degraded, date: captured)
                .contains("On line"), "Degraded line quality must not become a definite network claim")
        }
    }

    func testNoDataAndInvalidPayloadsStayExplicit() {
        XCTAssertEqual(UPSWidgetPresentation.statusLine(payload: nil, date: captured), "Widget data unavailable")
        for (state, expected) in [(WidgetAcquisition.noSources, "No UPS detected"),
                                  (.stopped, "Monitoring stopped"), (.readFailed, "Read failed")] {
            let payload = WidgetSnapshot(publishedAt: captured, acquisition: state, maximumAge: 10, snapshot: nil)
            XCTAssertEqual(UPSWidgetPresentation.statusLine(payload: payload, date: captured), expected)
        }
        let invalid = WidgetSnapshot(publishedAt: captured, acquisition: .active, maximumAge: 0, snapshot: makeSnapshot())
        XCTAssertNil(UPSWidgetPresentation.snapshot(invalid))
        XCTAssertEqual(UPSWidgetPresentation.statusLine(payload: invalid, date: captured), "Widget data unavailable")
    }

    @MainActor
    func testCompactAppleLayoutsRenderAtWidgetSizes() throws {
        for (name, snapshot) in [
            ("basic", makeSnapshot()),
            ("partial", makeSnapshot(metrics: [MonitorMetric(id: .inputVoltage, value: 0, unit: .volts,
                                                             quality: .available, provenance: .reported)])),
            ("errors", makeSnapshot(metrics: UPSWidgetPresentation.mediumMetricIDs.map {
                MonitorMetric(id: $0, value: nil, unit: $0.allowedUnit, quality: .invalid, provenance: .reported)
            })),
            ("managed", makeSnapshot(provider: .nut, metrics: UPSWidgetPresentation.mediumMetricIDs.map {
                MonitorMetric(id: $0, value: 0, unit: $0.allowedUnit, quality: .available, provenance: .driverDerived)
            }))
        ] {
            for medium in [true, false] {
                let width: CGFloat = medium ? 329 : 155
                let payload = WidgetSnapshot(publishedAt: captured, acquisition: .active, maximumAge: 10,
                                             snapshot: snapshot, presentationName: "Synthetic UPS",
                                             estimatedEnergyWh: name == "managed" ? 0 : nil,
                                             energyCoverageSeconds: name == "managed" ? 60 : nil)
                let renderer = ImageRenderer(content: UPSWidgetView(payload: payload,
                    date: captured.addingTimeInterval(11), isMedium: medium)
                    .padding(12).frame(width: width, height: 155).background(Color.white).environment(\.colorScheme, .light))
                let image = try XCTUnwrap(renderer.cgImage)
                XCTAssertEqual(image.width, Int(width))
                XCTAssertEqual(image.height, 155)
                if let directory = ProcessInfo.processInfo.environment["UPS_WIDGET_RENDER_DIR"] {
                    let data = try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                    try data.write(to: URL(fileURLWithPath: directory).appendingPathComponent("apple-\(name)-\(medium ? "medium" : "small").png"))
                }
            }
        }
    }

    private func makeSnapshot(provider: MonitorProvider = .apple, metrics: [MonitorMetric] = [],
                              statusQuality: MonitorStatusQuality = .available) -> MonitorSnapshot {
        MonitorSnapshot(source: MonitorSource(provider: provider, id: "synthetic-ups", sessionID: "synthetic-session",
                                               identityStability: .sessionLocal),
                        capturedAt: captured, status: MonitorStatus(lineState: .onLine, quality: statusQuality),
                        metrics: [MonitorMetric(id: .batteryCharge, value: 0, unit: .percent,
                                                quality: .available, provenance: .reported)] + metrics)
    }
}
