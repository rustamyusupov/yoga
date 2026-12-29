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
}

@MainActor
private final class TestHealthStore: HealthStore {
    var workouts: HKAuthorizationStatus = .sharingAuthorized
    var error: Error?
    var read: Set<HKObjectType> = []
    var write: Set<HKSampleType> = []

    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus {
        type == .workoutType() ? workouts : .sharingDenied
    }

    func requestAuthorization(toShare: Set<HKSampleType>, read: Set<HKObjectType>) async throws {
        self.write = toShare
        self.read = read
        if let error { throw error }
    }
}
