import Foundation

extension WorkoutSummary {
    @MainActor
    func export(workout: Workout, health: HealthClient, intervals: IntervalsClient, strava: StravaClient) async {
        let summary = await health.estimateCalories(for: self)

        async let save: Void = health.save(summary)
        await intervals.send(workout: workout, summary: summary)
        await strava.send(workout: workout, summary: self)
        await save
    }
}
