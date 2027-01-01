import Foundation
import SwiftData

@Model
final class WorkoutRecord {
    @Attribute(.unique) var startedAt: Date
    var timeZoneIdentifier: String
    var name: String
    var sport: String
    var elapsed: Int
    var activeSeconds: Int
    var timers: [Interval]
    var pauses: [DateInterval]
    var activeKilocalories: Double?

    init(workout: Workout, summary: WorkoutSummary, timeZone: TimeZone = .current) {
        startedAt = summary.startedAt
        timeZoneIdentifier = timeZone.identifier
        name = workout.name
        sport = workout.sport
        elapsed = summary.elapsed
        activeSeconds = summary.activeSeconds
        timers = summary.timers
        pauses = summary.pauses
        activeKilocalories = summary.activeKilocalories
    }

    var timeZone: TimeZone {
        TimeZone(identifier: timeZoneIdentifier) ?? .current
    }

    var workout: Workout {
        Workout(name: name, sport: sport, timers: timers)
    }

    var summary: WorkoutSummary {
        WorkoutSummary(
            startedAt: startedAt,
            elapsed: elapsed,
            activeSeconds: activeSeconds,
            timers: timers,
            pauses: pauses,
            activeKilocalories: activeKilocalories
        )
    }
}
