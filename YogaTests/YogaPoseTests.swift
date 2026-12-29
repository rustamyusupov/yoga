import Foundation
import Testing
@testable import Yoga

private final class PoseBundle {}

private func yogaPlan() throws -> Workout {
    let url = try #require(Bundle(for: PoseBundle.self).url(forResource: "yoga", withExtension: "json"))
    return try WorkoutParser.parse(Data(contentsOf: url))
}

@Suite("YogaPose")
struct YogaPoseTests {
    @Test("maps every timer in yoga.json to 11 poses including five left/right pairs")
    func plan() throws {
        let workout = try yogaPlan()
        let matches = try workout.timers.map { timer in
            try #require(YogaPose.match(timer.name))
        }

        #expect(matches.count == 16)
        let groups = Dictionary(grouping: matches) { $0.pose.name }
        #expect(groups.count == 11)
        #expect(groups.values.filter { $0.count == 2 }.count == 5)
        for group in groups.values {
            let pose = try #require(group.first?.pose)
            #expect(group.map(\.side) == (pose.unilateral ? [.left, .right] : [nil]))
            #expect(!pose.muscles.isEmpty)
            #expect(Set(pose.muscles).isDisjoint(with: pose.secondary))
        }
    }

    @Test("distinguishes single and double knee-to-chest stretches")
    func kneesToChest() throws {
        let single = try #require(YogaPose.match("Single-leg Stretch Right"))
        #expect(single.pose.wavioID == "knee-to-chest-stretch")
        #expect(single.side == .right)
        #expect(single.pose.muscles == [.glutes, .lowerBack])

        let double = try #require(YogaPose.match("Double-leg Stretch"))
        #expect(double.pose.wavioID == nil)
        #expect(double.side == nil)
        #expect(double.pose.muscles == [.lowerBack, .glutes])
    }

    @Test("accepts different apostrophes, whitespace and capitalization")
    func spelling() throws {
        let child = try #require(YogaPose.match("Child’s Pose"))
        #expect(child.pose.wavioID == "childs-pose")
        #expect(YogaPose.match(" child's  POSE ")?.pose == child.pose)
        #expect(YogaPose.match(" Supine Spinal Twist LEFT ")?.side == .left)
    }

    @Test("does not guess at unknown exercises or invalid sides")
    func unknown() {
        #expect(YogaPose.match("Rest Left") == nil)
        #expect(YogaPose.match("Bridge Pose Right") == nil)
        #expect(YogaPose.match("Single-leg Stretch Left Right") == nil)
        #expect(YogaPose.match("") == nil)
    }
}

@Suite("IntervalsExercise")
struct IntervalsExerciseTests {
    private let left = Interval(id: 0, name: "Single-leg Stretch Left", time: 60)
    private let right = Interval(id: 1, name: "Single-leg Stretch Right", time: 60)

    @Test("keeps plan order and total hold time with five each-side cards")
    func plan() throws {
        let workout = try yogaPlan()
        let exercises = IntervalsExercise.build(from: workout.timers)

        #expect(exercises.map(\.name) == [
            "Single-leg Stretch", "Double-leg Stretch", "Figure-4 Glute Stretch", "Reclined Hand-to-Toe",
            "Supine Spinal Twist", "Bridge Pose", "Locust Pose", "Cat-Cow", "Half-kneeling Hip Flexor",
            "Sphinx Pose", "Child’s Pose",
        ])
        #expect(exercises.filter(\.perSide).map(\.name) == [
            "Single-leg Stretch", "Figure-4 Glute Stretch", "Reclined Hand-to-Toe",
            "Supine Spinal Twist", "Half-kneeling Hip Flexor",
        ])
        #expect(exercises.map(\.seconds) == [60, 60, 60, 60, 60, 60, 60, 90, 60, 180, 180])
        let total = exercises.reduce(0) { $0 + $1.seconds * ($1.perSide ? 2 : 1) }
        #expect(total == workout.totalTime)
    }

    @Test("pairs either order once and preserves the remaining single side")
    func reverseOrder() {
        let exercises = IntervalsExercise.build(from: [right, left, right])

        #expect(exercises.map(\.name) == ["Single-leg Stretch", right.name])
        #expect(exercises.map(\.perSide) == [true, false])
    }

    @Test("keeps unequal durations, repeated sides, different poses and unsided timers separate")
    func separate() {
        let short = Interval(id: 2, name: right.name, time: 30)
        let other = Interval(id: 3, name: "Supine Spinal Twist Right", time: 60)
        let unsided = Interval(id: 4, name: "Single-leg Stretch", time: 60)

        for timers in [[left, short], [left, left], [left, other], [left, unsided], [unsided, right]] {
            let exercises = IntervalsExercise.build(from: timers)
            #expect(exercises.map(\.name) == timers.map(\.name))
            #expect(exercises.map(\.seconds) == timers.map(\.time))
            #expect(exercises.map(\.perSide) == [false, false])
        }
    }

    @Test("skipped timers still separate two sides")
    func gap() {
        let rest = Interval(id: 2, name: "Rest", time: 10)
        let zero = Interval(id: 3, name: "Cat-Cow", time: 0)

        for gap in [rest, zero] {
            let exercises = IntervalsExercise.build(from: [left, gap, right])
            #expect(exercises.map(\.name) == [left.name, right.name])
            #expect(exercises.map(\.perSide) == [false, false])
        }
        #expect(IntervalsExercise.build(from: [rest, zero]).isEmpty)
    }
}
