import SwiftUI

struct WorkoutDetailsView: View {
    let record: WorkoutRecord
    let exports: WorkoutExports
    @State private var confirmation: WorkoutDestination?
    @State private var sending: WorkoutDestination?

    var body: some View {
        List {
            Section {
                LabeledContent("Started") {
                    Text(record.startedAt, format: .dateTime.day().month().year().hour().minute())
                }
                LabeledContent("Duration", value: formatTime(record.elapsed))
                if !record.pauses.isEmpty {
                    LabeledContent("Active time", value: formatTime(record.activeSeconds))
                    LabeledContent("Paused", value: formatTime(record.pausedSeconds))
                }
                if let calories = record.activeKilocalories {
                    LabeledContent("Active energy", value: "\(Int(calories.rounded())) kcal")
                }
            }
            Section("Export") {
                ForEach(WorkoutDestination.allCases, id: \.self) { destination in
                    exportRow(destination)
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
        .alert("Send again?", isPresented: Binding(
            get: { confirmation != nil },
            set: { if !$0 { confirmation = nil } }
        ), presenting: confirmation) { destination in
            Button("Send again") { send(to: destination) }
            Button("Cancel", role: .cancel) {}
        } message: { destination in
            if destination == .strava {
                Text("Check Strava first. Sending this workout again may create a duplicate.")
            } else {
                Text("This workout was already sent to \(destination.rawValue). Send it to the currently connected account?")
            }
        }
    }

    private func exportRow(_ destination: WorkoutDestination) -> some View {
        let sent = record[keyPath: destination.result]

        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(destination.rawValue)
                if let sent {
                    Text(sent ? "Sent" : "Failed")
                        .font(.caption)
                        .foregroundStyle(sent ? .green : .red)
                }
            }
            Spacer()
            if sending == destination {
                ProgressView()
            } else if let reason = exports.unavailableReason(destination) {
                Text(reason)
                    .foregroundStyle(.secondary)
            } else {
                Button(sent == true ? "Send again" : sent == false ? "Retry" : "Send") {
                    if sent == true || (destination == .strava && sent == false) {
                        confirmation = destination
                    } else {
                        send(to: destination)
                    }
                }
                .buttonStyle(.borderless)
                .disabled(exports.busy.contains(record.startedAt))
            }
        }
    }

    private func send(to destination: WorkoutDestination) {
        sending = destination
        Task {
            await exports.send(record, to: destination)
            sending = nil
        }
    }
}
