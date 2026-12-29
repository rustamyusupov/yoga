import Foundation

/// Manual activity for `POST /athlete/{id}/activities/manual/bulk`.
struct IntervalsActivity: Encodable, Equatable {
    struct Strength: Encodable, Equatable {
        let source = "MANUAL"
        let exercises: [IntervalsExercise]

        init?(timers: [Interval]) {
            exercises = IntervalsExercise.build(from: timers)
            guard !exercises.isEmpty else { return nil }
        }
    }

    let externalId: String
    let type: String
    let name: String
    let startDateLocal: String
    let elapsedTime: Int
    let movingTime: Int
    let calories: Int32?
    let description: String
    let strength: Strength?

    enum CodingKeys: String, CodingKey {
        case externalId = "external_id"
        case type, name
        case startDateLocal = "start_date_local"
        case elapsedTime = "elapsed_time"
        case movingTime = "moving_time"
        case calories, description, strength
    }

    static func build(
        workout: Workout,
        summary: WorkoutSummary,
        timeZone: TimeZone = .current
    ) -> IntervalsActivity {
        let isYoga = workout.sport == "Yoga"
        let calories = summary.activeKilocalories.flatMap { Int32(exactly: $0.rounded()) }

        return IntervalsActivity(
            // stable per workout, so a retry updates instead of duplicating
            externalId: "yoga-\(Int(summary.startedAt.timeIntervalSince1970))",
            type: workout.sport,
            name: workout.name,
            startDateLocal: StravaActivity.localISO(summary.startedAt, timeZone: timeZone),
            elapsedTime: summary.elapsed,
            movingTime: summary.elapsed,
            calories: isYoga ? calories : nil,
            description: StravaActivity.description(summary),
            strength: isYoga ? Strength(timers: summary.timers) : nil
        )
    }
}
