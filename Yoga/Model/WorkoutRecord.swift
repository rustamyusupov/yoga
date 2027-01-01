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

    var healthSent: Bool?
    var intervalsSent: Bool?
    var stravaSent: Bool?

    init(workout: Workout, summary: WorkoutSummary) {
        startedAt = summary.startedAt
        timeZoneIdentifier = summary.timeZone.identifier
        name = workout.name
        sport = workout.sport
        elapsed = summary.elapsed
        activeSeconds = summary.activeSeconds
        timers = summary.timers
        pauses = summary.pauses
        activeKilocalories = summary.activeKilocalories
    }

    var pausedSeconds: Int {
        Int(pauses.reduce(0) { $0 + $1.duration }.rounded())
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
            activeKilocalories: activeKilocalories,
            timeZone: timeZone
        )
    }
}
