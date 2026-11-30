import Foundation
import UPSCore
import UPSModel

public enum MonitorRuntimeFailure: Equatable, Sendable {
    case readFailed
    case cancelled
    case invalidCollection
    case invalidClock
}

public enum MonitorAcquisitionState: Equatable, Sendable {
    case idle
    case refreshing
    case succeeded
    case noSources
    case failed(MonitorRuntimeFailure)
    case stopped
}

public struct MonitorSourceState: Equatable, Sendable {
    public let source: MonitorSource
    public let snapshot: MonitorSnapshot
    public let freshness: SnapshotFreshness
    public let presentationName: String?
    public let operationalSampleTiming: MonitorOperationalSampleTiming?

    public init(source: MonitorSource, snapshot: MonitorSnapshot, freshness: SnapshotFreshness,
                presentationName: String? = nil,
                operationalSampleTiming: MonitorOperationalSampleTiming? = nil) {
        self.source = source
        self.snapshot = snapshot
        self.freshness = freshness
        self.presentationName = PowerSourcePresentation.name(presentationName)
        self.operationalSampleTiming = operationalSampleTiming
    }
}

public struct MonitorCoordinatorState: Equatable, Sendable {
    public let sources: [MonitorSourceState]
    public let acquisition: MonitorAcquisitionState
    public let lastAttemptAt: Date?
    public let lastSuccessAt: Date?
    public let lastSuccessUptime: TimeInterval?
    public let maximumAge: TimeInterval
    public let isPolling: Bool
    public let isRefreshing: Bool
    public let storageFailure: Bool

    public init(
        sources: [MonitorSourceState],
        acquisition: MonitorAcquisitionState,
        lastAttemptAt: Date?,
        lastSuccessAt: Date?,
        maximumAge: TimeInterval,
        isPolling: Bool,
        isRefreshing: Bool,
        storageFailure: Bool,
        lastSuccessUptime: TimeInterval? = nil
    ) {
        self.sources = sources
        self.acquisition = acquisition
        self.lastAttemptAt = lastAttemptAt
        self.lastSuccessAt = lastSuccessAt
        self.lastSuccessUptime = lastSuccessUptime
        self.maximumAge = maximumAge
        self.isPolling = isPolling
        self.isRefreshing = isRefreshing
        self.storageFailure = storageFailure
    }
}

public enum MonitorCoordinatorConfigurationError: Error, Equatable {
    case invalidPollInterval
}

public struct MonitorReading: Equatable, Sendable {
    public let snapshot: MonitorSnapshot
    public let presentationName: String?
    public let operationalSampleTiming: MonitorOperationalSampleTiming?

    public init(snapshot: MonitorSnapshot, presentationName: String? = nil,
                operationalSampleTiming: MonitorOperationalSampleTiming? = nil) {
        self.snapshot = snapshot
        self.presentationName = PowerSourcePresentation.name(presentationName)
        self.operationalSampleTiming = operationalSampleTiming
    }
}

/// Sequence and source-clock timing for a managed operational sample.
public struct MonitorOperationalSampleTiming: Equatable, Sendable {
    public let sequence: Int
    public let slot: Int
    public let missedSlots: Int
    public let elapsedMilliseconds: Int
    public let upsRealPowerObservedElapsedMilliseconds: Int?
    public let upsRealPowerObservedAt: Date?

    public init?(sequence: Int, slot: Int, missedSlots: Int, elapsedMilliseconds: Int,
                 upsRealPowerObservedElapsedMilliseconds: Int?, upsRealPowerObservedAt: Date?) {
        let maximumSafeInteger = 9_007_199_254_740_991
        let slotCount = slot.addingReportingOverflow(1)
        let sequenceAndMisses = sequence.addingReportingOverflow(missedSlots)
        guard sequence > 0, slot >= 0, missedSlots >= 0, elapsedMilliseconds >= 0,
              sequence <= maximumSafeInteger, slot <= maximumSafeInteger,
              missedSlots <= maximumSafeInteger, elapsedMilliseconds <= maximumSafeInteger,
              slotCount.partialValue == sequenceAndMisses.partialValue,
              !slotCount.overflow, !sequenceAndMisses.overflow,
              slot == elapsedMilliseconds / 5_000,
              (upsRealPowerObservedElapsedMilliseconds == nil) == (upsRealPowerObservedAt == nil),
              upsRealPowerObservedElapsedMilliseconds.map({ 0...elapsedMilliseconds ~= $0 }) ?? true,
              upsRealPowerObservedElapsedMilliseconds.map({ $0 <= maximumSafeInteger }) ?? true,
              upsRealPowerObservedAt.map({ $0.timeIntervalSince1970.isFinite }) ?? true else { return nil }
        self.sequence = sequence
        self.slot = slot
        self.missedSlots = missedSlots
        self.elapsedMilliseconds = elapsedMilliseconds
        self.upsRealPowerObservedElapsedMilliseconds = upsRealPowerObservedElapsedMilliseconds
        self.upsRealPowerObservedAt = upsRealPowerObservedAt
    }
}

public actor MonitorCoordinator {
    public typealias Read = @Sendable () async throws -> [MonitorSnapshot]
    public typealias ReadWithPresentation = @Sendable () async throws -> [MonitorReading]
    public typealias Clock = @Sendable () -> Date
    public typealias MonotonicClock = @Sendable () -> TimeInterval
    public typealias Sink = @Sendable (MonitorSnapshot, Date) async throws -> Void

    private let pollInterval: TimeInterval
    private let maximumAge: TimeInterval
    private let readWithPresentation: ReadWithPresentation
    private let clock: Clock
    private let monotonicClock: MonotonicClock
    private let sink: Sink?
    private var generation: UInt64 = 0
    private var nextOperationID: UInt64 = 0
    private var inFlightOperationID: UInt64?
    private var activeReadTask: Task<[MonitorReading], Error>?
    private var pollingTask: Task<Void, Never>?
    private var cachedReadings: [MonitorReading] = []
    private var acquisition: MonitorAcquisitionState = .idle
    private var lastAttemptAt: Date?
    private var lastSuccessAt: Date?
    private var lastSuccessUptime: TimeInterval?
    private var cacheStale = false
    private var storageFailure = false

    public init(
        pollInterval: TimeInterval = 5,
        read: @escaping Read,
        clock: @escaping Clock = { Date() },
        monotonicClock: @escaping MonotonicClock = { ProcessInfo.processInfo.systemUptime },
        sink: Sink? = nil
    ) throws {
        guard pollInterval.isFinite, (1...300).contains(pollInterval) else {
            throw MonitorCoordinatorConfigurationError.invalidPollInterval
        }
        self.pollInterval = pollInterval
        maximumAge = pollInterval * 2
        readWithPresentation = { try await read().map { MonitorReading(snapshot: $0) } }
        self.clock = clock
        self.monotonicClock = monotonicClock
        self.sink = sink
    }

    public init(
        pollInterval: TimeInterval = 5,
        readWithPresentation: @escaping ReadWithPresentation,
        clock: @escaping Clock = { Date() },
        monotonicClock: @escaping MonotonicClock = { ProcessInfo.processInfo.systemUptime },
        sink: Sink? = nil
    ) throws {
        guard pollInterval.isFinite, (1...300).contains(pollInterval) else {
            throw MonitorCoordinatorConfigurationError.invalidPollInterval
        }
        self.pollInterval = pollInterval
        maximumAge = pollInterval * 2
        self.readWithPresentation = readWithPresentation
        self.clock = clock
        self.monotonicClock = monotonicClock
        self.sink = sink
    }

    @discardableResult
    public func refresh() async -> MonitorCoordinatorState {
        guard inFlightOperationID == nil else { return currentState() }
        guard !Task.isCancelled else {
            acquisition = .failed(.cancelled)
            cacheStale = true
            return currentState()
        }

        nextOperationID &+= 1
        let operationID = nextOperationID
        let operationGeneration = generation
        inFlightOperationID = operationID
        acquisition = .refreshing

        let attemptTime = clock()
        if Self.isValidDate(attemptTime) {
            lastAttemptAt = attemptTime
        } else {
            finish(operationID: operationID)
            acquisition = .failed(.invalidClock)
            cacheStale = true
            return currentState()
        }

        let task = Task { try await readWithPresentation() }
        activeReadTask = task
        let readings: [MonitorReading]
        do {
            readings = try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        } catch is CancellationError {
            activeReadTask = nil
            finish(operationID: operationID)
            guard generation == operationGeneration else { return currentState() }
            acquisition = .failed(.cancelled)
            cacheStale = true
            return currentState()
        } catch {
            activeReadTask = nil
            finish(operationID: operationID)
            guard generation == operationGeneration else { return currentState() }
            acquisition = .failed(Task.isCancelled ? .cancelled : .readFailed)
            cacheStale = true
            return currentState()
        }
        activeReadTask = nil

        guard !Task.isCancelled else {
            finish(operationID: operationID)
            guard generation == operationGeneration else { return currentState() }
            acquisition = .failed(.cancelled)
            cacheStale = true
            return currentState()
        }
        guard generation == operationGeneration else {
            finish(operationID: operationID)
            return currentState()
        }
        let receivedUptime = monotonicClock()
        let now = clock()
        guard Self.isValidDate(now), receivedUptime.isFinite, receivedUptime >= 0 else {
            finish(operationID: operationID)
            acquisition = .failed(.invalidClock)
            cacheStale = true
            return currentState()
        }
        guard Self.isValidCollection(readings, now: now) else {
            finish(operationID: operationID)
            acquisition = .failed(.invalidCollection)
            cacheStale = true
            return currentState()
        }

        cachedReadings = readings.sorted { Self.sourceOrder($0.snapshot, $1.snapshot) }
        lastSuccessAt = now
        lastSuccessUptime = receivedUptime
        cacheStale = false
        storageFailure = false
        acquisition = readings.isEmpty ? .noSources : .succeeded

        if let sink {
            for reading in cachedReadings {
                guard generation == operationGeneration, !Task.isCancelled else { break }
                do {
                    try await sink(reading.snapshot, now)
                } catch {
                    guard generation == operationGeneration else { break }
                    storageFailure = true
                }
            }
        }
        finish(operationID: operationID)
        return currentState()
    }

    public func start() {
        guard pollingTask == nil else { return }
        generation &+= 1
        let pollingGeneration = generation
        acquisition = .idle
        pollingTask = Task { [weak self] in
            await self?.poll(generation: pollingGeneration)
        }
    }

    public func stop() {
        generation &+= 1
        pollingTask?.cancel()
        pollingTask = nil
        activeReadTask?.cancel()
        cacheStale = true
        acquisition = .stopped
    }

    /// Waits for the owned read to unwind; a previously admitted sink may still finish.
    public func stopAndWait() async {
        let readTask = activeReadTask
        stop()
        _ = try? await readTask?.value
    }

    public func currentState() -> MonitorCoordinatorState {
        let now = clock()
        let acquisitionSucceeded = !cacheStale && Self.isValidDate(now)
        let sourceStates = cachedReadings.map { reading in
            let snapshot = reading.snapshot
            return MonitorSourceState(
                source: snapshot.source,
                snapshot: snapshot,
                freshness: evaluateFreshness(
                    snapshot: snapshot,
                    now: now,
                    maximumAge: maximumAge,
                    acquisitionSucceeded: acquisitionSucceeded
                ),
                presentationName: reading.presentationName,
                operationalSampleTiming: reading.operationalSampleTiming
            )
        }
        return MonitorCoordinatorState(
            sources: sourceStates,
            acquisition: acquisition,
            lastAttemptAt: lastAttemptAt,
            lastSuccessAt: lastSuccessAt,
            maximumAge: maximumAge,
            isPolling: pollingTask != nil,
            isRefreshing: inFlightOperationID != nil,
            storageFailure: storageFailure,
            lastSuccessUptime: lastSuccessUptime
        )
    }

    private func poll(generation pollingGeneration: UInt64) async {
        while !Task.isCancelled, generation == pollingGeneration {
            await refresh()
            do {
                try await Task.sleep(for: .seconds(pollInterval))
            } catch {
                break
            }
        }
    }

    private func finish(operationID: UInt64) {
        guard inFlightOperationID == operationID else { return }
        inFlightOperationID = nil
        activeReadTask = nil
    }

    private static func isValidCollection(_ readings: [MonitorReading], now: Date) -> Bool {
        var seen = Set<SourceIdentityKey>()
        for reading in readings {
            let snapshot = reading.snapshot
            do { try snapshot.validate() } catch { return false }
            let key = SourceIdentityKey(
                provider: snapshot.source.provider.rawValue,
                id: snapshot.source.id,
                sessionID: snapshot.source.sessionID
            )
            guard snapshot.capturedAt <= now, seen.insert(key).inserted else { return false }
        }
        return true
    }

    private static func isValidDate(_ date: Date) -> Bool {
        date.timeIntervalSince1970.isFinite
    }

    private static func sourceOrder(_ lhs: MonitorSnapshot, _ rhs: MonitorSnapshot) -> Bool {
        let left = "\(lhs.source.provider.rawValue)|\(lhs.source.id)|\(lhs.source.sessionID)"
        let right = "\(rhs.source.provider.rawValue)|\(rhs.source.id)|\(rhs.source.sessionID)"
        return left < right
    }
}

private struct SourceIdentityKey: Hashable {
    let provider: String
    let id: String
    let sessionID: String
}
