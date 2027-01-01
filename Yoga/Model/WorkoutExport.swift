import Foundation
import Observation
import SwiftData

typealias ExportResult = @MainActor (Bool) -> Void

enum WorkoutDestination: String, CaseIterable {
    case intervals = "Intervals.icu"
    case health = "Apple Health"
    case strava = "Strava"

    var result: ReferenceWritableKeyPath<WorkoutRecord, Bool?> {
        switch self {
        case .intervals: \.intervalsSent
        case .health: \.healthSent
        case .strava: \.stravaSent
        }
    }
}

@MainActor
@Observable
final class WorkoutExports {
    let health: HealthClient
    let intervals: IntervalsClient
    let strava: StravaClient
    var saveFailed = false
    private(set) var busy: Set<Date> = []

    init(
        health: HealthClient = HealthClient(),
        intervals: IntervalsClient = IntervalsClient(),
        strava: StravaClient = StravaClient()
    ) {
        self.health = health
        self.intervals = intervals
        self.strava = strava
    }

    @discardableResult
    func complete(_ summary: WorkoutSummary, workout: Workout, history: ModelContext) -> Task<Void, Never> {
        let record = WorkoutRecord(workout: workout, summary: summary)
        history.insert(record)
        save(history)
        busy.insert(summary.startedAt)

        return Task {
            defer { busy.remove(summary.startedAt) }
            let finished = await health.estimateCalories(for: summary)

            if let calories = finished.activeKilocalories, record.modelContext != nil {
                record.activeKilocalories = calories
                save(history)
            }

            let healthResult = track(.health, record)
            async let saveHealth: Void = health.save(finished, onResult: healthResult)
            await intervals.send(workout: workout, summary: finished, onResult: track(.intervals, record))
            await strava.send(workout: workout, summary: finished, onResult: track(.strava, record))
            await saveHealth
        }
    }

    func send(_ record: WorkoutRecord, to destination: WorkoutDestination) async {
        let start = record.startedAt
        guard record.modelContext != nil, unavailableReason(destination) == nil, busy.insert(start).inserted else { return }
        defer { busy.remove(start) }

        let result = track(destination, record)
        switch destination {
        case .intervals:
            await intervals.send(workout: record.workout, summary: record.summary, onResult: result)
        case .health:
            await health.save(record.summary, resend: true, onResult: result)
        case .strava:
            await strava.send(workout: record.workout, summary: record.summary, onResult: result)
        }
    }

    func unavailableReason(_ destination: WorkoutDestination) -> String? {
        switch destination {
        case .intervals:
            if !intervals.isEnabled { return "Off" }
            if intervals.status == .sending { return "Sending…" }
            return intervals.isConnected ? nil : "Not connected"
        case .health:
            if !health.isEnabled { return "Off" }
            if health.status == .unavailable { return "Unavailable" }
            if health.status == .connecting { return "Connecting…" }
            if health.isSaving { return "Saving…" }
            return health.status == .connected ? nil : "Not connected"
        case .strava:
            if !strava.isEnabled { return "Off" }
            if strava.status == .sending { return "Sending…" }
            return strava.isConnected ? nil : "Not connected"
        }
    }

    func discardRetries(for start: Date) {
        health.discardRetry(for: start)
        intervals.discardRetry(for: start)
        strava.discardRetry(for: start)
    }

    private func track(_ destination: WorkoutDestination, _ record: WorkoutRecord) -> ExportResult {
        { [weak self] sent in
            guard let history = record.modelContext else { return }
            record[keyPath: destination.result] = sent
            self?.save(history)
        }
    }

    private func save(_ history: ModelContext) {
        do {
            try history.save()
        } catch {
            history.rollback()
            saveFailed = true
        }
    }
}
