import Foundation
import SwiftUI
import UPSModel
import UPSWidgetData
import XCTest
@testable import UPSWidgetUI

final class UPSWidgetViewTests: XCTestCase {
    func testUnavailableAndAcquisitionStatesAreExplicit() throws {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let source = makeSnapshot(at: date)
        let noSources = WidgetSnapshot(publishedAt: date, acquisition: .noSources,
                                       maximumAge: 60, snapshot: nil)
        let failed = WidgetSnapshot(publishedAt: date, acquisition: .readFailed,
                                    maximumAge: 60, snapshot: source)
        let stopped = WidgetSnapshot(publishedAt: date, acquisition: .stopped,
                                     maximumAge: 60, snapshot: source)

        XCTAssertEqual(UPSWidgetPresentation.stateLabel(payload: nil, date: date,
                                                         unavailableReason: "Widget not configured"),
                       "Widget not configured")
        XCTAssertEqual(UPSWidgetPresentation.stateLabel(payload: noSources, date: date), "No UPS detected")
        XCTAssertEqual(UPSWidgetPresentation.stateLabel(payload: failed, date: date), "Read failed · stale")
        XCTAssertEqual(UPSWidgetPresentation.stateLabel(payload: stopped, date: date), "Stopped · stale")
    }

    func testZeroMissingAndStaleCaptureStayDistinct() throws {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let zeroCharge = makeSnapshot(at: date, charge: 0)
        let missingCharge = makeSnapshot(at: date, charge: nil)
        let active = WidgetSnapshot(publishedAt: date, acquisition: .active,
                                    maximumAge: 30, snapshot: zeroCharge)

        XCTAssertEqual(UPSWidgetPresentation.chargeValue(zeroCharge), "0%")
        XCTAssertEqual(UPSWidgetPresentation.chargeValue(missingCharge), "Not reported")
        XCTAssertEqual(UPSWidgetPresentation.stateLabel(payload: active, date: date), "Last capture")
        XCTAssertEqual(UPSWidgetPresentation.statusLine(payload: active, date: date), "Last read · On line at capture")
        XCTAssertEqual(UPSWidgetPresentation.ageLabel(zeroCharge, date: date.addingTimeInterval(45)), "45 sec ago")
        XCTAssertEqual(UPSWidgetPresentation.ageLabel(zeroCharge, date: date.addingTimeInterval(120)), "2 min ago")
        XCTAssertTrue(UPSWidgetPresentation.isStale(payload: active, date: date.addingTimeInterval(45)))
        XCTAssertEqual(UPSWidgetPresentation.stateLabel(payload: active, date: date.addingTimeInterval(45)), "Stale capture")
    }

    @MainActor
    func testEnergySummaryShowsCoverageAndMarksStaleEstimate() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshot = makeSnapshot(at: date, includePower: true)
        let fresh = WidgetSnapshot(publishedAt: date, acquisition: .active, maximumAge: 30,
                                   snapshot: snapshot, estimatedEnergyWh: 12.5,
                                   energyCoverageSeconds: 3_600)
        let freshSummary = try XCTUnwrap(UPSWidgetPresentation.energySummary(payload: fresh, date: date))
        XCTAssertTrue(freshSummary.contains("12"))
        XCTAssertTrue(freshSummary.contains("Wh · 1 hr covered"))
        let staleSummary = try XCTUnwrap(UPSWidgetPresentation.energySummary(
            payload: fresh, date: date.addingTimeInterval(31)))
        XCTAssertTrue(staleSummary.contains("Wh · 1 hr covered · stale"))
        XCTAssertNil(UPSWidgetPresentation.energySummary(payload: nil, date: date))
        _ = UPSWidgetView(payload: fresh, date: date, isMedium: true)
    }

    func testMediumPowerPreservesUnitsAndProvenance() {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let snapshot = makeSnapshot(at: date, charge: 74, includePower: true)

        XCTAssertTrue(UPSWidgetPresentation.metricValue(.upsRealPower, in: snapshot).hasSuffix("W · Driver-derived"))
        XCTAssertTrue(UPSWidgetPresentation.metricValue(.upsApparentPower, in: snapshot).hasSuffix("VA · Driver-derived"))
        XCTAssertEqual(UPSWidgetPresentation.metricValue(.batteryRuntime, in: snapshot), "33 min · Estimated")
    }

    func testMediumMetricCellsKeepDistinctMetricsInRendererOrder() {
        let snapshot = makeSnapshot(at: Date(timeIntervalSinceReferenceDate: 800_000_000),
                                    charge: 74, includePower: true)

        XCTAssertEqual(UPSWidgetPresentation.mediumMetricIDs, [
            .batteryRuntime, .upsLoad, .upsRealPower,
            .inputVoltage, .outputVoltage, .upsApparentPower,
        ])
        XCTAssertEqual(UPSWidgetPresentation.chargeValue(snapshot), "74%")
        XCTAssertEqual(UPSWidgetPresentation.chargeValue(snapshot, includeProvenance: true), "74% · Reported")
        XCTAssertEqual(UPSWidgetPresentation.mediumMetricTitle(.upsLoad), "Load")
        XCTAssertEqual(UPSWidgetPresentation.mediumMetricTitle(.upsRealPower), "Real power")
        XCTAssertEqual(UPSWidgetPresentation.mediumMetricTitle(.upsApparentPower), "Apparent power")
        XCTAssertTrue(UPSWidgetPresentation.metricValue(.upsLoad, in: snapshot).hasPrefix("32 %"))
        XCTAssertTrue(UPSWidgetPresentation.metricValue(.inputVoltage, in: snapshot).hasPrefix("230 V"))
        XCTAssertTrue(UPSWidgetPresentation.metricValue(.outputVoltage, in: snapshot).hasPrefix("229 V"))
    }

    func testMediumMetricCellsKeepZeroMissingInvalidAndProvenanceDistinct() {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let snapshot = makeSnapshot(at: date, charge: 0, includePower: true,
                                    load: 0, inputVoltage: 0, outputVoltage: nil,
                                    invalidApparentPower: true)

        XCTAssertEqual(UPSWidgetPresentation.chargeValue(snapshot), "0%")
        XCTAssertTrue(UPSWidgetPresentation.metricValue(.upsLoad, in: snapshot).hasPrefix("0 %"))
        XCTAssertTrue(UPSWidgetPresentation.metricValue(.upsLoad, in: snapshot).hasSuffix("Driver-derived"))
        XCTAssertTrue(UPSWidgetPresentation.metricValue(.inputVoltage, in: snapshot).hasPrefix("0 V"))
        XCTAssertTrue(UPSWidgetPresentation.metricValue(.inputVoltage, in: snapshot).hasSuffix("Reported"))
        XCTAssertEqual(UPSWidgetPresentation.metricValue(.outputVoltage, in: snapshot), "Not reported")
        XCTAssertEqual(UPSWidgetPresentation.metricValue(.upsApparentPower, in: snapshot), "Invalid reading")
    }

    @MainActor
    func testCaptureAgeUsesOriginalCaptureForLiveTextAndFixedDateForFixtures() throws {
        let capturedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let snapshot = makeSnapshot(at: capturedAt)
        let laterDate = capturedAt.addingTimeInterval(120)
        let payload = WidgetSnapshot(publishedAt: capturedAt, acquisition: .active,
                                     maximumAge: 30, snapshot: snapshot)
        let liveView = UPSWidgetView(payload: payload, date: laterDate, isMedium: false,
                                     usesLiveRelativeAge: true)
        let fixedView = UPSWidgetView(payload: payload, date: laterDate, isMedium: false)

        // The footer uses this same Text as its accessibility value.
        XCTAssertEqual(liveView.captureAgeText(snapshot), Text(capturedAt, style: .relative))
        XCTAssertNotEqual(liveView.captureAgeText(snapshot), Text(laterDate, style: .relative))
        XCTAssertEqual(fixedView.captureAgeText(snapshot), Text(verbatim: "2 min ago"))
        XCTAssertEqual(UPSWidgetPresentation.snapshot(payload), snapshot)
        XCTAssertEqual(UPSWidgetPresentation.stateLabel(payload: payload, date: laterDate), "Stale capture")

        let invalid = WidgetSnapshot(publishedAt: capturedAt, acquisition: .active,
                                     maximumAge: 0, snapshot: snapshot)
        // Invalid payloads take emptyContent, so no capture-age accessibility value is emitted.
        XCTAssertNil(UPSWidgetPresentation.snapshot(invalid))
        XCTAssertEqual(UPSWidgetPresentation.stateLabel(payload: invalid, date: laterDate),
                       "Widget data unavailable")
    }

    @MainActor
    func testViewSupportsSmallMediumAndUnavailableEntries() {
        let date = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let payload = WidgetSnapshot(publishedAt: date, acquisition: .active, maximumAge: 60,
                                     snapshot: makeSnapshot(at: date))

        let deterministicView = UPSWidgetView(payload: payload, date: date, isMedium: false)
        XCTAssertFalse(deterministicView.usesLiveRelativeAge)
        let liveWidgetView = UPSWidgetView(payload: payload, date: date.addingTimeInterval(120),
                                           isMedium: false, usesLiveRelativeAge: true)
        XCTAssertTrue(liveWidgetView.usesLiveRelativeAge)
        _ = UPSWidgetView(payload: payload, date: date, isMedium: true)
        _ = UPSWidgetView(payload: nil, date: date, isMedium: false,
                          unavailableReason: "Widget not configured")
        _ = UPSWidgetView(payload: nil, date: date, isMedium: false,
                          unavailableReason: "Widget configuration invalid", isSyntheticFixture: true)
        XCTAssertEqual(UPSWidgetPresentation.headerLabel(providerLabel: "Local NUT", isSyntheticFixture: true),
                       "Synthetic UPS")
        XCTAssertEqual(UPSWidgetPresentation.headerLabel(providerLabel: "Local NUT", isSyntheticFixture: false),
                       "UPS · Local NUT")
        XCTAssertEqual(UPSWidgetPresentation.syntheticMarkerLabel(isSyntheticFixture: true), "Synthetic UPS")
        XCTAssertNil(UPSWidgetPresentation.syntheticMarkerLabel(isSyntheticFixture: false))
    }

    private func makeSnapshot(at date: Date, charge: Double? = 74, includePower: Bool = false,
                              load: Double = 32, inputVoltage: Double = 230, outputVoltage: Double? = 229,
                              invalidApparentPower: Bool = false) -> MonitorSnapshot {
        var metrics = [MonitorMetric(
            id: .batteryCharge,
            value: charge,
            unit: .percent,
            quality: charge == nil ? .unavailable : .available,
            provenance: .reported
        )]
        if includePower {
            metrics.append(contentsOf: [
                MonitorMetric(id: .batteryRuntime, value: 1_980, unit: .seconds,
                              quality: .available, provenance: .estimated),
                MonitorMetric(id: .upsLoad, value: load, unit: .percent,
                              quality: .available, provenance: .driverDerived),
                MonitorMetric(id: .upsRealPower, value: 184.5, unit: .watts,
                              quality: .available, provenance: .driverDerived),
                MonitorMetric(id: .inputVoltage, value: inputVoltage, unit: .volts,
                              quality: .available, provenance: .reported),
                MonitorMetric(id: .outputVoltage, value: outputVoltage, unit: .volts,
                              quality: outputVoltage == nil ? .unavailable : .available,
                              provenance: .reported),
                MonitorMetric(id: .upsApparentPower, value: invalidApparentPower ? nil : 212.7,
                              unit: .voltAmps, quality: invalidApparentPower ? .invalid : .available,
                              provenance: .driverDerived),
            ])
        }
        return MonitorSnapshot(
            source: MonitorSource(provider: .nut, id: "synthetic-ups", sessionID: "synthetic-session",
                                  identityStability: .configured),
            capturedAt: date,
            status: MonitorStatus(lineState: .onLine, quality: .available),
            metrics: metrics
        )
    }
}
