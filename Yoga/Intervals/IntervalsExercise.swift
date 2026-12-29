struct IntervalsExercise: Equatable, Sendable {
    let pose: YogaPose
    let name: String
    let seconds: Int
    let perSide: Bool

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
