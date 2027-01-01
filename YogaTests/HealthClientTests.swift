import HealthKit
import SwiftData
import Testing
@testable import Yoga

@MainActor
@Suite("HealthClient")
struct HealthClientTests {
    private let defaults = UserDefaults(suiteName: "HealthClientTests.\(UUID().uuidString)")!
    private let store = TestHealthStore()

    private func client() -> HealthClient {
        HealthClient(store: store, defaults: defaults)
    }

    @Test("requests only workout and energy writes and weight reads on explicit connection")
    func permissions() async throws {
        let health = client()
        #expect(health.status == .disconnected)
        #expect(store.read.isEmpty && store.write.isEmpty)

        try await health.connect()

        #expect(store.read == [HKQuantityType(.bodyMass)])
        #expect(store.write == [.workoutType(), HKQuantityType(.activeEnergyBurned)])
        #expect(health.status == .connected)
        #expect(client().status == .connected)
    }

    @Test("disconnect persists even with write access and allows reconnection")
    func disconnect() async throws {
        let health = client()
        try await health.connect()
        health.disconnect()
        #expect(health.status == .disconnected)
        #expect(client().status == .disconnected)

        try await health.connect()
        #expect(health.status == .connected)
    }

    @Test("a completed authorization request does not imply workout access")
    func denied() async {
        let health = client()
        store.workouts = .sharingDenied

        await #expect(throws: HealthClient.Failure.workoutAccessDenied) {
            try await health.connect()
        }
        #expect(health.status == .disconnected)
        store.workouts = .sharingAuthorized
        #expect(client().status == .disconnected)
    }

    @Test("refresh reflects changes to workout access in Health")
    func refresh() async throws {
        let health = client()
        try await health.connect()
        store.workouts = .sharingDenied
        health.refresh()
        #expect(health.status == .disconnected)
        store.workouts = .sharingAuthorized
        health.refresh()
        #expect(health.status == .connected)
    }

    @Test("a failed request can be retried")
    func retry() async throws {
        let health = client()
        store.error = CancellationError()
        await #expect(throws: CancellationError.self) { try await health.connect() }
        #expect(health.status == .disconnected)
        store.error = nil
        try await health.connect()
        #expect(health.status == .connected)
    }

    @Test("HealthKit unavailable")
    func unavailable() async throws {
        let health = HealthClient(store: nil, defaults: defaults)
        try await health.connect()
        #expect(health.status == .unavailable)
    }

    @Test("estimates only active calories for yoga, excluding pauses and resting energy")
    func activeCalories() async throws {
        let health = client()
        try await health.connect()
        store.energy = .sharingAuthorized
        store.weight = HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: 70)
        let summary = WorkoutSummary(startedAt: .now, elapsed: 2400, activeSeconds: 1800, timers: [])

        let calories = try #require(await health.activeYogaKilocalories(for: summary))
        #expect(abs(calories - 45.5) < 0.0001)

        store.weight = HKQuantity(unit: .pound(), doubleValue: 150)
        let updated = try #require(await health.activeYogaKilocalories(for: summary))
        #expect(abs(updated - 44.225) < 0.001)
    }

    @Test("missing weight, invalid weight or a read error leave calories unset")
    func noWeight() async throws {
        let health = client()
        try await health.connect()
        store.energy = .sharingAuthorized
        let summary = WorkoutSummary(startedAt: .now, elapsed: 600, activeSeconds: 600, timers: [])

        #expect(await health.activeYogaKilocalories(for: summary) == nil)
        store.weight = HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: 0)
        #expect(await health.activeYogaKilocalories(for: summary) == nil)
        store.error = HKError(.errorDatabaseInaccessible)
        #expect(await health.activeYogaKilocalories(for: summary) == nil)
        #expect(health.status == .connected)
    }

    @Test("skips weight reads without energy access, active time or a connection")
    func skipWeightRead() async throws {
        let health = client()
        let summary = WorkoutSummary(startedAt: .now, elapsed: 600, activeSeconds: 600, timers: [])
        let empty = WorkoutSummary(startedAt: .now, elapsed: 30, activeSeconds: 0, timers: [])

        try await health.connect()
        #expect(await health.activeYogaKilocalories(for: summary) == nil)
        store.energy = .sharingAuthorized
        #expect(await health.activeYogaKilocalories(for: empty) == nil)
        health.disconnect()
        #expect(await health.activeYogaKilocalories(for: summary) == nil)
        #expect(store.weightReads == 0)
    }

    @Test("shares one estimate across Health and Intervals and never sends weight", arguments: [true, false])
    func export(hasWeight: Bool) async throws {
        let health = client()
        try await health.connect()
        store.energy = .sharingAuthorized
        if hasWeight {
            store.weight = HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: 70)
        }
        let timers = [Interval(id: 0, name: "Sphinx Pose", time: 1799)]
        let summary = WorkoutSummary(startedAt: .now, elapsed: 2400, activeSeconds: 1800, timers: timers)
        let requests = Requests()
        requests.set([(Data(), 200), (Data(), 201)])
        let intervals = IntervalsClient(store: MemoryStore(), defaults: defaults, request: { requests.handle($0) })
        intervals.setAPIKey("test")
        let credentials = MemoryStore()
        let config = StravaConfig(accessToken: "test", refreshToken: "test", expiresAt: .greatestFiniteMagnitude)
        credentials.write(try JSONEncoder().encode(config))
        let strava = StravaClient(store: credentials, defaults: defaults, request: { requests.handle($0) })
        let workout = Workout(name: "Yoga", sport: "Yoga", timers: timers)

        let archived = try await complete(workout, summary, health: health, intervals: intervals, strava: strava)
        #expect(archived.activeKilocalories == (hasWeight ? 45.5 : nil))
        #expect(store.weightReads == 1)
        let saved = try #require(store.saved.first)
        #expect(saved.kilocalories == (hasWeight ? 45.5 : nil))
        #expect(requests.sent.map(\.url) == [IntervalsClient.activitiesURL, StravaClient.activitiesURL])
        let body = try #require(requests.sent.first?.httpBody)
        let activities = try #require(JSONSerialization.jsonObject(with: body) as? [[String: Any]])
        let activity = try #require(activities.first)
        #expect(activity["calories"] as? Int == (hasWeight ? 46 : nil))
        let strength = try #require(activity["strength"] as? [String: Any])
        let exercises = try #require(strength["exercises"] as? [[String: Any]])
        #expect(exercises.first?["id"] as? String == "sphinx")
        #expect(activity["icu_weight"] == nil && activity["weight"] == nil)
        #expect(requests.sent.last?.httpBody == StravaActivity.build(workout: workout, summary: summary).formEncoded)
    }

    @Test("each service only receives workouts while enabled", arguments: 0 ... 7)
    func destinations(mask: Int) async throws {
        let health = client()
        try await health.connect()
        store.energy = .sharingAuthorized
        let requests = Requests()
        requests.set([(Data(), 200), (Data(), 201)])
        let intervals = IntervalsClient(store: MemoryStore(Data("key".utf8)), defaults: defaults, request: { requests.handle($0) })
        let tokens = StravaConfig(accessToken: "test", refreshToken: "test", expiresAt: .greatestFiniteMagnitude)
        let credentials = MemoryStore(try JSONEncoder().encode(tokens))
        let strava = StravaClient(store: credentials, defaults: defaults, request: { requests.handle($0) })
        let workout = Workout(name: "Yoga", sport: "Yoga", timers: [])
        let summary = WorkoutSummary(startedAt: .now, elapsed: 60, activeSeconds: 60, timers: [])

        let saveHealth = mask & 1 != 0
        let sendIntervals = mask & 2 != 0
        let sendStrava = mask & 4 != 0
        health.isEnabled = saveHealth
        intervals.isEnabled = sendIntervals
        strava.isEnabled = sendStrava

        let archived = try await complete(workout, summary, health: health, intervals: intervals, strava: strava)
        #expect(archived == summary)
        #expect(store.weightReads == (saveHealth ? 1 : 0))
        #expect(store.saved.count == (saveHealth ? 1 : 0))
        let urls = requests.sent.map(\.url)
        #expect(urls.contains(IntervalsClient.activitiesURL) == sendIntervals)
        #expect(urls.contains(StravaClient.activitiesURL) == sendStrava)
    }

    private func complete(
        _ workout: Workout,
        _ summary: WorkoutSummary,
        health: HealthClient,
        intervals: IntervalsClient,
        strava: StravaClient
    ) async throws -> WorkoutSummary {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: WorkoutRecord.self, configurations: configuration)
        let exports = WorkoutExports(health: health, intervals: intervals, strava: strava)
        await exports.complete(summary, workout: workout, history: container.mainContext).value
        #expect(!exports.saveFailed)

        let records = try ModelContext(container).fetch(FetchDescriptor<WorkoutRecord>())
        #expect(records.count == 1)
        return try #require(records.first).summary
    }

    @Test("saves a workout with pauses and associated active energy")
    func save() async throws {
        let health = client()
        try await health.connect()
        store.energy = .sharingAuthorized
        store.weight = HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: 70)
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let pause = DateInterval(start: start.addingTimeInterval(600), duration: 600)
        let summary = WorkoutSummary(startedAt: start, elapsed: 2400, activeSeconds: 1800, timers: [], pauses: [pause])

        await health.save(health.estimateCalories(for: summary))

        let workout = try #require(store.saved.first)
        #expect(workout.start == start)
        #expect(workout.end == start.addingTimeInterval(2400))
        #expect(workout.events.map(\.type) == [.pause, .resume])
        #expect(workout.events.map(\.dateInterval.start) == [pause.start, pause.end])
        let samples = workout.activeEnergySamples
        #expect(samples.map(\.startDate) == [start, pause.end])
        #expect(samples.map(\.endDate) == [pause.start, workout.end])
        for (index, sample) in samples.enumerated() {
            #expect(sample.quantityType == HKQuantityType(.activeEnergyBurned))
            let expected = 45.5 * Double(index + 1) / 3
            #expect(abs(sample.quantity.doubleValue(for: .kilocalorie()) - expected) < 0.0001)
            #expect(sample.metadata?[HKMetadataKeySyncIdentifier] as? String == "\(workout.syncID)-energy-\(index)")
            #expect(sample.metadata?[HKMetadataKeySyncVersion] as? Int == 1)
        }
    }

    @Test("saves without energy when weight is missing and caps late completion")
    func noCalories() async throws {
        let health = client()
        try await health.connect()
        store.energy = .sharingAuthorized
        let summary = WorkoutSummary(startedAt: .now, elapsed: 3600, activeSeconds: 60, timers: [])

        await health.save(health.estimateCalories(for: summary))

        let workout = try #require(store.saved.first)
        #expect(workout.end == summary.startedAt.addingTimeInterval(60))
        #expect(workout.activeEnergySamples.isEmpty)
        #expect(!health.canRetry)
    }

    @Test("ignores duplicate completions during and after a save but accepts a new workout")
    func duplicates() async throws {
        let health = client()
        try await health.connect()
        let start = Date.now
        let summary = WorkoutSummary(startedAt: start, elapsed: 60, activeSeconds: 60, timers: [])

        async let first: Void = health.save(summary)
        async let second: Void = health.save(summary)
        _ = await (first, second)
        await health.save(summary)
        await health.save(WorkoutSummary(startedAt: start.addingTimeInterval(120), elapsed: 60, activeSeconds: 60, timers: []))

        #expect(store.saved.count == 2)
        #expect(Set(store.saved.map(\.syncID)).count == 2)
        #expect(!health.isSaving)
    }

    @Test("retries a failed save with the same sync identifier")
    func retrySave() async throws {
        let health = client()
        try await health.connect()
        let summary = WorkoutSummary(startedAt: .now, elapsed: 60, activeSeconds: 60, timers: [])
        store.saveError = HKError(.errorDatabaseInaccessible)
        await health.save(summary)
        #expect(health.canRetry)
        health.isEnabled = false
        #expect(!client().isEnabled)
        await health.retry()
        #expect(store.attempts.count == 1)
        health.isEnabled = true
        #expect(client().status == .connected)
        store.saveError = nil
        await health.retry()
        await health.retry()
        #expect(!health.canRetry)
        let saved = try #require(store.saved.first)
        #expect(store.attempts == [saved.syncID, saved.syncID])
    }

    @Test("manual Health export after reconnect preserves pauses, calories and sync IDs")
    func historyExport() async throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: WorkoutRecord.self, configurations: configuration)
        let health = client()
        let exports = WorkoutExports(
            health: health,
            intervals: IntervalsClient(store: MemoryStore(), defaults: defaults),
            strava: StravaClient(store: MemoryStore(), defaults: defaults)
        )
        let start = Date.now
        let pause = DateInterval(start: start.addingTimeInterval(30), duration: 10)
        let summary = WorkoutSummary(startedAt: start, elapsed: 70, activeSeconds: 60, timers: [], pauses: [pause])
        try await health.connect()
        store.energy = .sharingAuthorized
        store.weight = HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: 70)
        store.saveError = HKError(.errorDatabaseInaccessible)
        await exports.complete(summary, workout: .empty, history: container.mainContext).value
        let record = try #require(container.mainContext.fetch(FetchDescriptor<WorkoutRecord>()).first)
        #expect(record.healthSent == false)

        store.saveError = nil
        await health.retry()
        #expect(record.healthSent == true)
        health.disconnect()
        await exports.send(record, to: .health)
        #expect(store.attempts.count == 2)
        try await health.connect()
        store.weight = nil
        await exports.send(record, to: .health)
        #expect(store.saved.count == 2)
        #expect(Set(store.attempts).count == 1)
        #expect(store.saved.last?.pauses == [pause])
        #expect(store.saved.last?.kilocalories == record.activeKilocalories)
        #expect(store.weightReads == 1)
        #expect(record.intervalsSent == nil && record.stravaSent == nil)
    }

    @Test("skips empty, disconnected and unauthorized workouts")
    func skipSave() async throws {
        let health = client()
        let summary = WorkoutSummary(startedAt: .now, elapsed: 60, activeSeconds: 60, timers: [])
        await health.save(summary)
        try await health.connect()
        await health.save(WorkoutSummary(startedAt: .now, elapsed: 20, activeSeconds: 0, timers: []))
        store.workouts = .sharingDenied
        await health.save(summary)

        #expect(store.attempts.isEmpty)
        #expect(health.status == .disconnected)
    }
}

@MainActor
private final class TestHealthStore: HealthStore {
    var workouts: HKAuthorizationStatus = .sharingAuthorized
    var energy: HKAuthorizationStatus = .sharingDenied
    var weight: HKQuantity?
    var weightReads = 0
    var saveError: Error?
    var attempts: [String] = []
    var saved: [HealthWorkout] = []
    var error: Error?
    var read: Set<HKObjectType> = []
    var write: Set<HKSampleType> = []

    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus {
        if type == .workoutType() { return workouts }
        if type == HKQuantityType(.activeEnergyBurned) { return energy }
        return .sharingDenied
    }

    func latestBodyMass() async throws -> HKQuantity? {
        weightReads += 1
        if let error { throw error }
        return weight
    }

    func saveWorkout(_ workout: HealthWorkout) async throws {
        attempts.append(workout.syncID)
        await Task.yield()
        if let saveError { throw saveError }
        saved.append(workout)
    }

    func requestAuthorization(toShare: Set<HKSampleType>, read: Set<HKObjectType>) async throws {
        self.write = toShare
        self.read = read
        if let error { throw error }
    }
}
