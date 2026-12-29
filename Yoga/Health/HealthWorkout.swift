import HealthKit

struct HealthWorkout {
    let start: Date
    let end: Date
    let pauses: [DateInterval]
    let kilocalories: Double?

    init(summary: WorkoutSummary, kilocalories: Double?) {
        start = summary.startedAt
        pauses = summary.pauses
        let paused = pauses.reduce(0) { $0 + $1.duration }
        end = start.addingTimeInterval(TimeInterval(summary.activeSeconds) + paused)
        self.kilocalories = kilocalories
    }

    var syncID: String {
        "yoga-\(start.timeIntervalSince1970)"
    }

    var events: [HKWorkoutEvent] {
        pauses.flatMap { pause in
            [
                HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: pause.start, duration: 0), metadata: nil),
                HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: pause.end, duration: 0), metadata: nil)
            ]
        }
    }

    var activeEnergySamples: [HKQuantitySample] {
        guard let kilocalories else { return [] }

        let starts = [start] + pauses.map(\.end)
        let ends = pauses.map(\.start) + [end]
        let segments = zip(starts, ends).compactMap { start, end in
            start < end ? DateInterval(start: start, end: end) : nil
        }
        let duration = segments.reduce(0) { $0 + $1.duration }

        return segments.enumerated().map { index, segment in
            let energy = kilocalories * segment.duration / duration

            return HKQuantitySample(
                type: HKQuantityType(.activeEnergyBurned),
                quantity: HKQuantity(unit: .kilocalorie(), doubleValue: energy),
                start: segment.start,
                end: segment.end,
                metadata: [HKMetadataKeySyncIdentifier: "\(syncID)-energy-\(index)", HKMetadataKeySyncVersion: 1]
            )
        }
    }
}

extension HKHealthStore {
    func saveWorkout(_ workout: HealthWorkout) async throws {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .yoga
        let builder = HKWorkoutBuilder(healthStore: self, configuration: configuration, device: nil)

        try await builder.beginCollection(at: workout.start)
        do {
            try await builder.addMetadata([HKMetadataKeySyncIdentifier: workout.syncID, HKMetadataKeySyncVersion: 1])
            if !workout.pauses.isEmpty {
                try await builder.addWorkoutEvents(workout.events)
            }
            let samples = workout.activeEnergySamples
            if !samples.isEmpty {
                try await builder.addSamples(samples)
            }
            try await builder.endCollection(at: workout.end)
            _ = try await builder.finishWorkout()
        } catch {
            builder.discardWorkout()
            throw error
        }
    }
}
