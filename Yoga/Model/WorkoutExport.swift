import SwiftData

extension WorkoutSummary {
    @MainActor
    @discardableResult
    func complete(
        workout: Workout,
        history: ModelContext,
        health: HealthClient,
        intervals: IntervalsClient,
        strava: StravaClient,
        onSaveFailure: @escaping @MainActor () -> Void
    ) -> Task<Void, Never> {
        func saveHistory() {
            do {
                try history.save()
            } catch {
                history.rollback()
                onSaveFailure()
            }
        }

        let record = WorkoutRecord(workout: workout, summary: self)
        history.insert(record)
        saveHistory()

        return Task {
            let summary = await health.estimateCalories(for: self)

            if let calories = summary.activeKilocalories, record.modelContext != nil {
                record.activeKilocalories = calories
                saveHistory()
            }

            async let save: Void = health.save(summary)
            await intervals.send(workout: workout, summary: summary)
            await strava.send(workout: workout, summary: self)
            await save
        }
    }
}
