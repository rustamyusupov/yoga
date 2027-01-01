import HealthKit
import Observation

@MainActor
protocol HealthStore {
    func authorizationStatus(for type: HKObjectType) -> HKAuthorizationStatus
    func requestAuthorization(toShare: Set<HKSampleType>, read: Set<HKObjectType>) async throws
    func latestBodyMass() async throws -> HKQuantity?
    func saveWorkout(_ workout: HealthWorkout) async throws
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

    private static let connectedKey = "healthEnabled"
    private static let enabledKey = "healthIntegrationEnabled"

    var isEnabled: Bool {
        didSet {
            defaults.set(isEnabled, forKey: Self.enabledKey)
            refresh()
        }
    }

    private(set) var status: Status = .disconnected
    private var saving: Set<Date> = []
    private var failed: [(summary: WorkoutSummary, onResult: ExportResult)] = []
    private var lastSaved: Date?

    var isSaving: Bool { !saving.isEmpty }
    var canRetry: Bool { !failed.isEmpty }

    private let store: (any HealthStore)?
    private let defaults: UserDefaults

    init(
        store: (any HealthStore)? = HKHealthStore.isHealthDataAvailable() ? HKHealthStore() : nil,
        defaults: UserDefaults = .standard
    ) {
        self.store = store
        self.defaults = defaults
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        refresh()
    }

    func refresh() {
        guard status != .connecting else { return }
        guard let store else {
            status = .unavailable
            return
        }

        let connected = defaults.bool(forKey: Self.connectedKey)
        status = isEnabled && connected && store.authorizationStatus(for: .workoutType()) == .sharingAuthorized
            ? .connected : .disconnected
    }

    func connect() async throws {
        guard isEnabled, status == .disconnected, let store else { return }

        status = .connecting
        defer { if status == .connecting { status = .disconnected } }

        try await store.requestAuthorization(
            toShare: [.workoutType(), HKQuantityType(.activeEnergyBurned)],
            read: [HKQuantityType(.bodyMass)]
        )

        guard store.authorizationStatus(for: .workoutType()) == .sharingAuthorized else {
            throw Failure.workoutAccessDenied
        }

        defaults.set(true, forKey: Self.connectedKey)
        status = .connected
    }

    func disconnect() {
        defaults.removeObject(forKey: Self.connectedKey)
        failed.removeAll()
        status = .disconnected
    }

    func save(_ summary: WorkoutSummary, resend: Bool = false, onResult: @escaping ExportResult = { _ in }) async {
        refresh()
        guard status == .connected, let store, summary.activeSeconds > 0,
              resend || lastSaved != summary.startedAt, saving.insert(summary.startedAt).inserted else { return }

        defer { saving.remove(summary.startedAt) }
        discardRetry(for: summary.startedAt)
        do {
            let canSaveEnergy = store.authorizationStatus(for: HKQuantityType(.activeEnergyBurned)) == .sharingAuthorized
            let calories = canSaveEnergy ? summary.activeKilocalories : nil
            try await store.saveWorkout(HealthWorkout(summary: summary, kilocalories: calories))
            lastSaved = summary.startedAt
            onResult(true)
        } catch {
            failed.append((summary, onResult))
            onResult(false)
            refresh()
        }
    }

    func discardRetry(for startedAt: Date) {
        failed.removeAll { $0.summary.startedAt == startedAt }
    }

    func retry() async {
        guard let (summary, onResult) = failed.first else { return }
        await save(summary, resend: true, onResult: onResult)
    }

    func estimateCalories(for summary: WorkoutSummary) async -> WorkoutSummary {
        var result = summary
        result.activeKilocalories = await activeYogaKilocalories(for: summary)
        return result
    }

    func activeYogaKilocalories(for summary: WorkoutSummary) async -> Double? {
        refresh()
        guard status == .connected, summary.activeSeconds > 0, let store,
              store.authorizationStatus(for: HKQuantityType(.activeEnergyBurned)) == .sharingAuthorized,
              let weight = try? await store.latestBodyMass(), status == .connected else { return nil }

        let kilograms = weight.doubleValue(for: .gramUnit(with: .kilo))
        guard kilograms.isFinite, kilograms > 0 else { return nil }

        let netYogaMET = 1.3
        let hours = Double(summary.activeSeconds) / 3600

        return netYogaMET * kilograms * hours
    }
}
