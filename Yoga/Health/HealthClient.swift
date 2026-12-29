import HealthKit
import Observation

@MainActor
protocol HealthStore {
    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus
    func requestAuthorization(toShare: Set<HKSampleType>, read: Set<HKObjectType>) async throws
}

extension HKHealthStore: HealthStore {}

@MainActor
@Observable
final class HealthClient {
    enum Status {
        case unavailable
        case disconnected
        case connecting
        case connected
    }

    enum Failure: Error {
        case workoutAccessDenied
    }

    private(set) var status: Status = .disconnected

    private let store: (any HealthStore)?
    private let defaults: UserDefaults
    private static let enabledKey = "healthEnabled"

    init(
        store: (any HealthStore)? = HKHealthStore.isHealthDataAvailable() ? HKHealthStore() : nil,
        defaults: UserDefaults = .standard
    ) {
        self.store = store
        self.defaults = defaults
        refresh()
    }

    func refresh() {
        guard status != .connecting else { return }
        guard let store else {
            status = .unavailable
            return
        }

        let enabled = defaults.bool(forKey: Self.enabledKey)
        status = enabled && store.authorizationStatus(for: .workoutType()) == .sharingAuthorized
            ? .connected : .disconnected
    }

    func connect() async throws {
        guard status == .disconnected, let store else { return }

        status = .connecting
        defer { if status == .connecting { status = .disconnected } }

        try await store.requestAuthorization(
            toShare: [.workoutType(), HKQuantityType(.activeEnergyBurned)],
            read: [HKQuantityType(.bodyMass)]
        )

        guard store.authorizationStatus(for: .workoutType()) == .sharingAuthorized else {
            throw Failure.workoutAccessDenied
        }

        defaults.set(true, forKey: Self.enabledKey)
        status = .connected
    }

    func disconnect() {
        defaults.removeObject(forKey: Self.enabledKey)
        status = .disconnected
    }
}
