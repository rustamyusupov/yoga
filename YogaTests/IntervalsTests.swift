import Foundation
import Testing
@testable import Yoga

private let workout = Workout(
    name: "Yoga",
    sport: "Yoga",
    timers: [Interval(id: 0, name: "Cat-Cow", time: 90), Interval(id: 1, name: "Child’s Pose", time: 180)]
)
private let startedAt = Date(timeIntervalSince1970: 1_783_504_800) // 2026-07-08T10:00:00Z
private let summary = WorkoutSummary(startedAt: startedAt, elapsed: 272, activeSeconds: 240, timers: workout.timers)

@Suite("IntervalsActivity")
struct IntervalsActivityTests {
    @Test("builds the manual activity with a stable external id")
    func build() throws {
        let activity = IntervalsActivity.build(workout: workout, summary: summary, timeZone: TimeZone(identifier: "Europe/Moscow")!)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(activity)) as! [String: Any]

        #expect(json["external_id"] as? String == "yoga-1783504800")
        #expect(json["type"] as? String == "Yoga")
        #expect(json["name"] as? String == "Yoga")
        #expect(json["start_date_local"] as? String == "2026-07-08T13:00:00")
        #expect(json["elapsed_time"] as? Int == 272)
        #expect(json["moving_time"] as? Int == 272)
        #expect(json["calories"] == nil)
        #expect(json["description"] as? String == "Cat-Cow — 01:30\nChild’s Pose — 03:00")
    }

    @Test("unknown timers stay in the description and only recognized poses get cards")
    func mixedTimers() throws {
        let rest = Interval(id: 3, name: "Rest", time: 10)
        let timers = [workout.timers[0], rest]
        let finished = WorkoutSummary(startedAt: startedAt, elapsed: 102, activeSeconds: 102, timers: timers)
        let activity = IntervalsActivity.build(workout: workout, summary: finished)

        #expect(activity.description == "Cat-Cow — 01:30\nRest — 00:10")
        #expect(activity.strength?.exercises.map(\.name) == ["Cat-Cow"])
    }

    @Test("omits strength for other sports and yoga plans without known poses")
    func noCards() throws {
        let other = Workout(sport: "Workout", timers: workout.timers)
        let rest = Interval(id: 0, name: "Rest", time: 10)
        let unknown = WorkoutSummary(startedAt: startedAt, elapsed: 11, activeSeconds: 11, timers: [rest])

        for (plan, finished) in [(other, summary), (workout, unknown)] {
            let activity = IntervalsActivity.build(workout: plan, summary: finished)
            let json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(activity)) as? [String: Any])
            #expect(json["strength"] == nil)
            #expect(json["description"] as? String == StravaActivity.description(finished))
        }
    }
}

@MainActor
@Suite("IntervalsClient")
struct IntervalsClientTests {
    private let defaults = UserDefaults(suiteName: "IntervalsClientTests.\(UUID().uuidString)")!
    private let store = MemoryStore()
    private let requests = Requests()

    private func client(apiKey: String? = "key", responses: [(Data, Int)]) -> IntervalsClient {
        if let apiKey {
            store.write(Data(apiKey.utf8))
        }
        requests.set(responses)

        return IntervalsClient(store: store, defaults: defaults, request: { [requests] in requests.handle($0) })
    }

    @Test("starts disconnected without an API key")
    func disconnected() async {
        let client = client(apiKey: nil, responses: [])

        #expect(client.status == .disconnected)

        await client.send(workout: workout, summary: summary)
        #expect(requests.sent.isEmpty)
    }

    @Test("uploads one activity with basic auth")
    func upload() async throws {
        let client = client(responses: [(Data("[]".utf8), 200)])

        await client.send(workout: workout, summary: summary)

        let sent = requests.sent
        let body = try JSONSerialization.jsonObject(with: sent[0].httpBody!) as! [[String: Any]]
        #expect(client.status == .connected)
        #expect(sent.count == 1)
        #expect(sent[0].url == IntervalsClient.activitiesURL)
        #expect(sent[0].value(forHTTPHeaderField: "Authorization") == "Basic QVBJX0tFWTprZXk=") // API_KEY:key
        #expect(body.count == 1)
        #expect(body[0]["external_id"] as? String == "yoga-1783504800")
    }

    @Test("uploads yoga.json as one activity with calories, all timer lines and 11 timed exercises")
    func yogaCards() async throws {
        let client = client(responses: [(Data(), 200)])
        let plan = try yogaPlan()
        let elapsed = plan.totalTime + plan.timers.count
        let finished = WorkoutSummary(
            startedAt: startedAt, elapsed: elapsed, activeSeconds: elapsed,
            timers: plan.timers, activeKilocalories: 30.6
        )

        await client.send(workout: plan, summary: finished)

        #expect(requests.sent.count == 1)
        let data = try #require(requests.sent.first?.httpBody)
        let activities = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(activities.count == 1)
        let activity = try #require(activities.first)
        #expect(activity["type"] as? String == "Yoga")
        #expect(activity["elapsed_time"] as? Int == 1246)
        #expect(activity["calories"] as? Int == 31)
        #expect(activity["description"] as? String == StravaActivity.description(finished))
        let strength = try #require(activity["strength"] as? [String: Any])
        #expect(strength["source"] as? String == "MANUAL")
        let exercises = try #require(strength["exercises"] as? [[String: Any]])
        try #require(exercises.count == 11)
        #expect(exercises.filter { $0["per_side"] as? Bool == true }.count == 5)
        #expect(exercises[0]["id"] as? String == "knee-to-chest-stretch")
        #expect(exercises[0]["per_side"] as? Bool == true)
        #expect(exercises[0]["category"] as? String == "legs")
        #expect(exercises[0]["muscles"] as? [String] == ["glutes", "lower-back"])
        #expect(exercises[0]["secondary"] as? [String] == ["hamstrings"])
        #expect(exercises[1]["id"] == nil && exercises[6]["id"] == nil)
        #expect(exercises[6]["name"] as? String == "Locust Pose")
        #expect(exercises[6]["per_side"] as? Bool == false)
        #expect(exercises[6]["muscles"] as? [String] == ["lower-back", "glutes"])

        var durations: [Int] = []
        for exercise in exercises {
            #expect(exercise["measure"] as? String == "time")
            let sets = try #require(exercise["sets"] as? [[String: Any]])
            #expect(sets.count == 1)
            let hold = try #require(sets.first)
            #expect(hold["type"] as? String == "normal")
            durations.append(try #require(hold["seconds"] as? Int))
        }
        #expect(durations == [60, 60, 60, 60, 60, 60, 60, 90, 60, 180, 180])
    }

    @Test("failure keeps the summary for retry")
    func retry() async throws {
        let client = client(responses: [(Data(), 500), (Data("[]".utf8), 200)])
        var summary = summary
        summary.activeKilocalories = 1.4

        await client.send(workout: workout, summary: summary)
        #expect(client.status == .failed)
        #expect(client.pending?.1 == summary)

        client.isEnabled = false
        await client.retry()
        #expect(requests.sent.count == 1)
        let restored = IntervalsClient(store: store, defaults: defaults)
        #expect(!restored.isEnabled)
        #expect(restored.isConnected)

        client.isEnabled = true
        await client.retry()
        #expect(client.status == .connected)
        #expect(client.pending == nil)
        #expect(requests.sent.count == 2)
        for request in requests.sent {
            let body = try #require(request.httpBody)
            let activities = try #require(JSONSerialization.jsonObject(with: body) as? [[String: Any]])
            #expect(activities.first?["calories"] as? Int == 1)
            #expect(activities.first?["external_id"] as? String == "yoga-1783504800")
            let strength = try #require(activities.first?["strength"] as? [String: Any])
            let exercises = try #require(strength["exercises"] as? [[String: Any]])
            #expect(exercises.compactMap { $0["name"] as? String } == ["Cat-Cow", "Child’s Pose"])
        }
    }

    @Test("stores a trimmed key and clears an empty one")
    func setAPIKey() {
        let client = client(apiKey: nil, responses: [])

        client.setAPIKey("  abc \n")
        #expect(client.status == .connected)
        #expect(store.read() == Data("abc".utf8))

        client.setAPIKey("")
        #expect(client.status == .disconnected)
        #expect(store.read() == nil)
    }
}
