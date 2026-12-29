import Foundation
import Testing
@testable import Yoga

private final class PoseBundle {}

@Suite("YogaPose")
struct YogaPoseTests {
    @Test("maps every timer in yoga.json to 11 poses including five left/right pairs")
    func plan() throws {
        let url = try #require(Bundle(for: PoseBundle.self).url(forResource: "yoga", withExtension: "json"))
        let workout = try WorkoutParser.parse(Data(contentsOf: url))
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
