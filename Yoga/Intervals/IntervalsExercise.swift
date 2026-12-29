struct IntervalsExercise: Encodable, Equatable, Sendable {
    let pose: YogaPose
    let name: String
    let seconds: Int
    let perSide: Bool

    private struct Hold: Encodable {
        let type = "normal"
        let seconds: Int
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, measure, category, muscles, secondary, sets
        case perSide = "per_side"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(pose.wavioID, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode("time", forKey: .measure)
        try container.encode(pose.category, forKey: .category)
        try container.encode(pose.muscles, forKey: .muscles)
        try container.encode(pose.secondary, forKey: .secondary)
        try container.encode(perSide, forKey: .perSide)
        try container.encode([Hold(seconds: seconds)], forKey: .sets)
    }

    static func build(from timers: [Interval]) -> [IntervalsExercise] {
        var remaining = timers[...]
        var exercises: [IntervalsExercise] = []

        while let timer = remaining.popFirst() {
            guard timer.time > 0, let (pose, side) = YogaPose.match(timer.name) else { continue }

            var perSide = false
            if let side, let next = remaining.first, next.time == timer.time,
               let match = YogaPose.match(next.name), match.pose == pose,
               let nextSide = match.side, nextSide != side {
                remaining.removeFirst()
                perSide = true
            }

            exercises.append(IntervalsExercise(
                pose: pose,
                name: perSide ? pose.name : timer.name,
                seconds: timer.time,
                perSide: perSide
            ))
        }

        return exercises
    }
}
