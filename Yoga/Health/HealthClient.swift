import HealthKit
import Observation

@MainActor
protocol HealthStore {
    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus
    func requestAuthorization(toShare: Set<HKSampleType>, read: Set<HKObjectType>) async throws
    func latestBodyMass() async throws -> HKQuantity?
}

extension HKHealthStore: HealthStore {
    func latestBodyMass() async throws -> HKQuantity? {
        let predicate = HKQuery.predicateForSamples(withStart: nil, end: .now, options: .strictEndDate)
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: HKQuantityType(.bodyMass), predicate: predicate)],
            sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
            limit: 1
        )

        return try await query.result(for: self).first?.quantity
    }
}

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

    func activeYogaKilocalories(for summary: WorkoutSummary) async -> Double? {
        guard status == .connected, summary.activeSeconds > 0, let store,
              store.authorizationStatus(for: HKQuantityType(.activeEnergyBurned)) == .sharingAuthorized,
              let weight = try? await store.latestBodyMass() else { return nil }

        let kilograms = weight.doubleValue(for: .gramUnit(with: .kilo))
        guard kilograms.isFinite, kilograms > 0 else { return nil }

        let yogaMET = 2.3
        let hours = Double(summary.activeSeconds) / 3600

        return (yogaMET - 1) * kilograms * hours
    }
}
