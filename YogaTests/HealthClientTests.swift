import HealthKit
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
}

@MainActor
private final class TestHealthStore: HealthStore {
    var workouts: HKAuthorizationStatus = .sharingAuthorized
    var energy: HKAuthorizationStatus = .sharingDenied
    var weight: HKQuantity?
    var weightReads = 0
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

    func requestAuthorization(toShare: Set<HKSampleType>, read: Set<HKObjectType>) async throws {
        self.write = toShare
        self.read = read
        if let error { throw error }
    }
}
