import Foundation
import XCTest
import UPSModel
import UPSRuntime
import UPSWidgetBridge
import UPSWidgetData
@testable import UPSAppHost

/// Pass three synthetic v2 sample files through the operational decoder,
/// the monitor app model and the widget's real on-disk snapshot format.
@MainActor
final class OperationalPowerTransferTests: XCTestCase {
    func testMainsBatteryMainsThroughOperationalReaderAndWidget() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("ups-power-transfer-" + UUID().uuidString)
        let feed = root.appendingPathComponent("feed", isDirectory: true)
        try files.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: feed, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let time = TransferClock()
        let store = try WidgetSnapshotStore(directoryURL: root.appendingPathComponent("widget"), mode: .readWrite)
        let model = MonitorAppModel(
            read: { XCTFail("The simulated session reached the Apple reader"); return [] },
            clock: { time.date }, monotonicClock: { time.uptime },
            observesWorkspace: false, isPreview: false, widgetFixtureMode: .disabled,
            widgetPublisher: WidgetSnapshotPublisher(store: store, reload: {}),
            launchArguments: ["ups-monitor-test", "--synthetic-session-feed", feed.path],
            supervisedSessionReadFactory: { directory in
                let reader = try await NUTOperationalSampleReader.connect(
                    directoryURL: directory, clock: { time.date }, monotonicClock: { time.uptime })
                return { try await reader.readWithTiming() }
            }
        )
        let steps: [(wire: String, expected: MonitorLineState, charge: Int, inputV: Int?)] = [
            ("OL", .onLine, 100, 230), ("OB", .onBattery, 98, nil), ("OL", .onLine, 98, 231),
        ]
        do {
            for (slot, step) in steps.enumerated() {
                time.set(slot: slot)
                try writeSample(to: feed, slot: slot, status: step.wire, charge: step.charge, inputV: step.inputV)
                if slot == 0 { await model.startIfNeeded() } else { model.refresh() }
                let deadline = ContinuousClock.now.advanced(by: .seconds(5))
                var payload: WidgetSnapshot?
                while ContinuousClock.now < deadline {
                    payload = try? await store.read(now: time.date)
                    if model.selected?.capturedAt == time.date && payload?.snapshot?.capturedAt == time.date { break }
                    try await Task.sleep(for: .milliseconds(20))
                }
                let app = try XCTUnwrap(model.selected)
                let widget = try XCTUnwrap(payload)
                let captured = try XCTUnwrap(widget.snapshot)
                XCTAssertEqual(model.readState, .ready)
                XCTAssertEqual(widget.acquisition, .active)
                XCTAssertFalse(widget.isStale(at: time.date))
                for snapshot in [app, captured] {
                    XCTAssertEqual(snapshot.source.id, "operational-source")
                    XCTAssertEqual(snapshot.source.sessionID, Self.sessionID)
                    XCTAssertEqual(snapshot.capturedAt, time.date)
                    XCTAssertEqual(snapshot.status.lineState, step.expected)
                    XCTAssertEqual(snapshot.metrics.first { $0.id == .batteryCharge }?.value, Double(step.charge))
                    let input = try XCTUnwrap(snapshot.metrics.first { $0.id == .inputVoltage })
                    XCTAssertEqual(input.value, step.inputV.map(Double.init))
                    XCTAssertEqual(input.quality, step.inputV == nil ? .unavailable : .available)
                    XCTAssertEqual(snapshot.metrics.first { $0.id == .outputVoltage }?.value, 230)
                }
            }
            XCTAssertFalse(model.recordsHistory)
            XCTAssertFalse(model.alerts.isEnabled)
        } catch {
            await model.stop()
            throw error
        }
        await model.stop()
        let stopped = try await store.read(now: time.date)
        XCTAssertEqual(stopped?.acquisition, .stopped)
        XCTAssertEqual(stopped?.snapshot?.status.lineState, .onLine)
        XCTAssertEqual(stopped?.snapshot?.capturedAt, time.date)
        XCTAssertEqual(stopped?.snapshot?.metrics.first { $0.id == .inputVoltage }?.value, 231)
        XCTAssertTrue(stopped?.isStale(at: time.date) == true)
    }

    private static let sessionID = "0123456789abcdef0123456789abcdef"

    private func writeSample(to directory: URL, slot: Int, status: String, charge: Int, inputV: Int?) throws {
        let ms = slot * 5_000
        let reported = ["ups.status", "battery.charge", "battery.runtime", "battery.voltage", "battery.temperature",
                        "ups.temperature", "input.voltage", "input.frequency", "output.voltage", "output.current",
                        "output.frequency", "ups.load", "experimental.ups.load.apparent"]
        var values = ["ups.status": status, "battery.charge": String(charge), "output.voltage": "230"]
        values["input.voltage"] = inputV.map(String.init)
        var fields: [String: [String: Any]] = [:]
        for (kind, names) in [("reported", reported), ("static", ["ups.realpower.nominal", "ups.power.nominal"]),
                              ("driverDerived", ["ups.realpower", "ups.power"])] {
            for key in names {
                if let value = values[key] {
                    fields[key] = ["kind": kind, "state": "observed", "value": value, "observed_ms": ms]
                } else {
                    fields[key] = ["kind": kind, "state": "unavailable", "value": NSNull(), "observed_ms": NSNull()]
                }
            }
        }
        let proto = "ups-monitor.continuous.v2"
        let sample: [String: Any] = ["protocol": proto, "schema_version": 2, "type": "sample", "sequence": slot+1,
                                     "slot": slot, "elapsed_ms": ms, "missed_slots": 0, "fields": fields]
        let envelope: [String: Any] = ["protocol": proto, "schema_version": 2, "source_id": "operational-source",
            "session_id": Self.sessionID, "state": "active", "started_at_unix_ms": TransferClock.startMS,
            "published_at_unix_ms": TransferClock.startMS + ms, "terminal_reason": NSNull(), "sample": sample]
        let url = directory.appendingPathComponent("sample.json")
        try JSONSerialization.data(withJSONObject: envelope).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

private final class TransferClock: @unchecked Sendable {
    static let startMS = 1_800_000_000_000
    private let lock = NSLock()
    private var slot = 0
    func set(slot: Int) { lock.withLock { self.slot = slot } }
    var uptime: TimeInterval { lock.withLock { Double(slot * 5) } }
    var date: Date { Date(timeIntervalSince1970: Double(Self.startMS) / 1_000 + uptime) }
}
