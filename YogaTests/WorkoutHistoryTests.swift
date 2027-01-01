import Foundation
import SwiftData
import Testing
@testable import Yoga

@MainActor
@Suite("Workout history")
struct WorkoutHistoryTests {
    private let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private func makeStore() throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: "history.store")
    }

    @Test("a local save failure is reported without blocking export")
    func saveFailure() async throws {
        let url = try makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try ModelContainer(for: WorkoutRecord.self, configurations: ModelConfiguration(url: url))
        let configuration = ModelConfiguration(url: url, allowsSave: false)
        let container = try ModelContainer(for: WorkoutRecord.self, configurations: configuration)
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let requests = Requests()
        requests.set([(Data(), 200)])
        let intervals = IntervalsClient(store: MemoryStore(Data("key".utf8)), defaults: defaults) { requests.handle($0) }
        let timers = [Interval(id: 1, name: "Sphinx Pose", time: 59)]
        let summary = WorkoutSummary(startedAt: .now, elapsed: 60, activeSeconds: 60, timers: timers)
        var failed = false

        let export = summary.complete(
            workout: Workout(timers: timers),
            history: container.mainContext,
            health: HealthClient(store: nil, defaults: defaults),
            intervals: intervals,
            strava: StravaClient(store: MemoryStore(), defaults: defaults)
        ) {
            failed = true
        }
        await export.value

        #expect(failed)
        #expect(!container.mainContext.hasChanges)
        #expect(requests.sent.map(\.url) == [IntervalsClient.activitiesURL])
    }

    @Test("persists the original workout before export and survives reopening after an upload error")
    func reopen() async throws {
        let configuration = ModelConfiguration(url: try makeStore())
        defer { try? FileManager.default.removeItem(at: directory) }
        let start = Date(timeIntervalSince1970: 1_800_000_000.12345)
        let pause = DateInterval(start: start.addingTimeInterval(15), duration: 10)
        let timers = [Interval(id: 1, name: "Sphinx Pose", time: 59)]
        let workout = Workout(name: "Morning", sport: "Yoga", timers: timers)
        let summary = WorkoutSummary(startedAt: start, elapsed: 70, activeSeconds: 60, timers: timers, pauses: [pause])
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let intervals = IntervalsClient(store: MemoryStore(Data("key".utf8)), defaults: defaults) { _ in (Data(), 503) }

        do {
            let container = try ModelContainer(for: WorkoutRecord.self, configurations: configuration)
            let export = summary.complete(
                workout: workout,
                history: container.mainContext,
                health: HealthClient(store: nil, defaults: defaults),
                intervals: intervals,
                strava: StravaClient(store: MemoryStore(), defaults: defaults)
            ) {
                Issue.record("Could not save workout")
            }
            #expect(try ModelContext(container).fetchCount(FetchDescriptor<WorkoutRecord>()) == 1)
            await export.value
            #expect(intervals.status == .failed)
        }

        let reopened = try ModelContainer(for: WorkoutRecord.self, configurations: configuration)
        let records = try reopened.mainContext.fetch(FetchDescriptor<WorkoutRecord>())
        let record = try #require(records.first)
        #expect(records.count == 1)
        #expect(record.workout == workout)
        #expect(record.summary == summary)
        #expect(record.timeZoneIdentifier == TimeZone.current.identifier)
    }
}
