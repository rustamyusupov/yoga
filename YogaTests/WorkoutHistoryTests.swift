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
        let exports = WorkoutExports(
            health: HealthClient(store: nil, defaults: defaults),
            intervals: intervals,
            strava: StravaClient(store: MemoryStore(), defaults: defaults)
        )

        await exports.complete(summary, workout: Workout(timers: timers), history: container.mainContext).value

        #expect(exports.saveFailed)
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
        let zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let summary = WorkoutSummary(startedAt: start, elapsed: 70, activeSeconds: 60, timers: timers, pauses: [pause], timeZone: zone)
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let intervals = IntervalsClient(store: MemoryStore(Data("key".utf8)), defaults: defaults) { _ in (Data(), 503) }

        do {
            let container = try ModelContainer(for: WorkoutRecord.self, configurations: configuration)
            let exports = WorkoutExports(
                health: HealthClient(store: nil, defaults: defaults),
                intervals: intervals,
                strava: StravaClient(store: MemoryStore(), defaults: defaults)
            )
            let export = exports.complete(summary, workout: workout, history: container.mainContext)
            #expect(try ModelContext(container).fetchCount(FetchDescriptor<WorkoutRecord>()) == 1)
            await export.value
            #expect(intervals.status == .failed)
        }

        let reopened = try ModelContainer(for: WorkoutRecord.self, configurations: configuration)
        let records = try reopened.mainContext.fetch(FetchDescriptor<WorkoutRecord>())
        let record = try #require(records.first)
        #expect(records.count == 1)
        #expect(record.intervalsSent == false)
        #expect(record.stravaSent == nil)
        #expect(record.healthSent == nil)
        #expect(record.workout == workout)
        #expect(record.summary == summary)
        #expect(record.timeZoneIdentifier == zone.identifier)

        let requests = Requests()
        requests.set([(Data(), 200), (Data(), 200)])
        let reconnected = IntervalsClient(store: MemoryStore(), defaults: defaults) { requests.handle($0) }
        let exports = WorkoutExports(
            health: HealthClient(store: nil, defaults: defaults),
            intervals: reconnected,
            strava: StravaClient(store: MemoryStore(), defaults: defaults)
        )
        await exports.send(record, to: .intervals)
        reconnected.setAPIKey("updated")
        reconnected.isEnabled = false
        await exports.send(record, to: .intervals)
        #expect(requests.sent.isEmpty)
        #expect(record.intervalsSent == false)

        reconnected.isEnabled = true
        await exports.send(record, to: .intervals)
        await exports.send(record, to: .intervals)
        #expect(requests.sent.count == 2)
        let expected = IntervalsActivity.build(workout: workout, summary: summary, timeZone: zone)
        for request in requests.sent {
            let data = try #require(request.httpBody)
            let activities = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
            #expect(activities.first?["external_id"] as? String == expected.externalId)
            #expect(activities.first?["start_date_local"] as? String == expected.startDateLocal)
        }
        let saved = try ModelContext(reopened).fetch(FetchDescriptor<WorkoutRecord>())
        #expect(saved.count == 1)
        #expect(saved.first?.intervalsSent == true)
        #expect(saved.first?.stravaSent == nil)
        #expect(saved.first?.healthSent == nil)
    }

    @Test("deleting a failed workout removes its quick retry")
    func discardRetries() async throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: WorkoutRecord.self, configurations: configuration)
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let requests = Requests()
        requests.set([(Data(), 503)])
        let intervals = IntervalsClient(store: MemoryStore(Data("key".utf8)), defaults: defaults) { requests.handle($0) }
        let exports = WorkoutExports(
            health: HealthClient(store: nil, defaults: defaults),
            intervals: intervals,
            strava: StravaClient(store: MemoryStore(), defaults: defaults)
        )
        let summary = WorkoutSummary(startedAt: .now, elapsed: 60, activeSeconds: 60, timers: [])
        await exports.complete(summary, workout: .empty, history: container.mainContext).value
        let record = try #require(container.mainContext.fetch(FetchDescriptor<WorkoutRecord>()).first)
        #expect(intervals.status == .failed)
        exports.discardRetries(for: summary.startedAt.addingTimeInterval(120))
        #expect(intervals.pending != nil)

        container.mainContext.delete(record)
        try container.mainContext.save()
        exports.discardRetries(for: summary.startedAt)
        await intervals.retry()
        #expect(requests.sent.count == 1)
        #expect(intervals.pending == nil)
        #expect(intervals.status == .connected)
    }

    @Test("footer retry and manual Strava export update only the selected workout")
    func stravaRetry() async throws {
        let configuration = ModelConfiguration(isStoredInMemoryOnly: true)
        let container = try ModelContainer(for: WorkoutRecord.self, configurations: configuration)
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        let requests = Requests()
        requests.set([(Data(), 503), (Data(), 201), (Data(), 409)])
        let tokens = StravaConfig(accessToken: "test", refreshToken: "test", expiresAt: .greatestFiniteMagnitude)
        let credentials = MemoryStore(try JSONEncoder().encode(tokens))
        let strava = StravaClient(store: credentials, defaults: defaults, request: { requests.handle($0) })
        let exports = WorkoutExports(
            health: HealthClient(store: nil, defaults: defaults),
            intervals: IntervalsClient(store: MemoryStore(), defaults: defaults),
            strava: strava
        )
        let workout = Workout(name: "Morning", sport: "Yoga", timers: [])
        let start = Date.now
        let summary = WorkoutSummary(startedAt: start, elapsed: 60, activeSeconds: 60, timers: [], timeZone: .gmt)

        let first = exports.complete(summary, workout: workout, history: container.mainContext)
        let record = try #require(container.mainContext.fetch(FetchDescriptor<WorkoutRecord>()).first)
        await exports.send(record, to: .strava)
        await first.value
        #expect(record.stravaSent == false)
        #expect(requests.sent.count == 1)

        await strava.retry()
        #expect(record.stravaSent == true)
        let next = WorkoutSummary(startedAt: start.addingTimeInterval(120), elapsed: 60, activeSeconds: 60, timers: [])
        strava.isEnabled = false
        await exports.complete(next, workout: workout, history: container.mainContext).value
        strava.isEnabled = true
        await exports.send(record, to: .strava)
        #expect(requests.sent.count == 3)
        let expected = StravaActivity.build(workout: workout, summary: summary, timeZone: .gmt).formEncoded
        #expect(requests.sent.allSatisfy { $0.httpBody == expected })
        let saved = try ModelContext(container).fetch(FetchDescriptor<WorkoutRecord>(sortBy: [SortDescriptor(\.startedAt)]))
        #expect(saved.map(\.stravaSent) == [true, nil])
    }
}
