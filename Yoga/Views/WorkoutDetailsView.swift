import SwiftUI

struct WorkoutDetailsView: View {
    let record: WorkoutRecord

    var body: some View {
        List {
            Section {
                LabeledContent("Started") {
                    Text(record.startedAt, format: .dateTime.day().month().year().hour().minute())
                }
                LabeledContent("Duration", value: formatTime(record.elapsed))
                if !record.pauses.isEmpty {
                    LabeledContent("Active time", value: formatTime(record.activeSeconds))
                    LabeledContent("Paused", value: formatTime(Int(record.pauses.reduce(0) { $0 + $1.duration }.rounded())))
                }
                if let calories = record.activeKilocalories {
                    LabeledContent("Active energy", value: "\(Int(calories.rounded())) kcal")
                }
            }
            Section("Exercises") {
                ForEach(record.timers) { interval in
                    IntervalRow(interval: interval, isActive: false)
                }
            }
        }
        .environment(\.timeZone, record.timeZone)
        .navigationTitle(record.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
