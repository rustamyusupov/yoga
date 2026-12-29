import Foundation

struct YogaPose: Equatable, Sendable {
    enum Side: String {
        case left, right
    }

    enum Category: String, Encodable {
        case legs, abs, back
    }

    enum Muscle: String, Encodable {
        case abs, calves, chest, glutes, hamstrings, lats, obliques, quads, shoulders, traps
        case hipFlexors = "hip-flexors"
        case lowerBack = "lower-back"
    }

    let name: String
    let wavioID: String?
    let category: Category
    let muscles: [Muscle]
    let secondary: [Muscle]
    let unilateral: Bool

    static func match(_ intervalName: String) -> (pose: YogaPose, side: Side?)? {
        var words = intervalName.lowercased().replacingOccurrences(of: "’", with: "'").split(whereSeparator: \.isWhitespace)
        let side = words.last.flatMap { Side(rawValue: String($0)) }
        if side != nil { words.removeLast() }

        let name = words.joined(separator: " ")
        guard let pose = catalogue.first(where: { $0.name.lowercased() == name }),
              side == nil || pose.unilateral else { return nil }

        return (pose, side)
    }

    private static let catalogue = [
        YogaPose(
            name: "Single-leg Stretch", wavioID: "knee-to-chest-stretch", category: .legs,
            muscles: [.glutes, .lowerBack], secondary: [.hamstrings], unilateral: true
        ),
        YogaPose(
            name: "Double-leg Stretch", wavioID: nil, category: .back,
            muscles: [.lowerBack, .glutes], secondary: [.hamstrings], unilateral: false
        ),
        YogaPose(
            name: "Figure-4 Glute Stretch", wavioID: "lying-figure-four-stretch", category: .legs,
            muscles: [.glutes], secondary: [], unilateral: true
        ),
        YogaPose(
            name: "Reclined Hand-to-Toe", wavioID: "straight-leg-hamstring-stretch", category: .legs,
            muscles: [.hamstrings], secondary: [.calves], unilateral: true
        ),
        YogaPose(
            name: "Supine Spinal Twist", wavioID: "lying-spinal-twist", category: .abs,
            muscles: [.obliques, .lowerBack], secondary: [.glutes, .chest], unilateral: true
        ),
        YogaPose(
            name: "Bridge Pose", wavioID: "glute-bridge", category: .legs,
            muscles: [.glutes], secondary: [.hamstrings], unilateral: false
        ),
        YogaPose(
            name: "Locust Pose", wavioID: nil, category: .back,
            muscles: [.lowerBack, .glutes], secondary: [.hamstrings, .traps], unilateral: false
        ),
        YogaPose(
            name: "Cat-Cow", wavioID: "cat-cow", category: .back,
            muscles: [.lowerBack], secondary: [.abs], unilateral: false
        ),
        YogaPose(
            name: "Half-kneeling Hip Flexor", wavioID: "hip-flexor-stretch", category: .legs,
            muscles: [.hipFlexors], secondary: [.quads], unilateral: true
        ),
        YogaPose(
            name: "Sphinx Pose", wavioID: "sphinx", category: .abs,
            muscles: [.abs], secondary: [.hipFlexors], unilateral: false
        ),
        YogaPose(
            name: "Child's Pose", wavioID: "childs-pose", category: .back,
            muscles: [.lats, .lowerBack], secondary: [.shoulders, .glutes], unilateral: false
        ),
    ]
}
