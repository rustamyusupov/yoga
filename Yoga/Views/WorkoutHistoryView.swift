import SwiftData
import SwiftUI

struct WorkoutHistoryView: View {
    let exports: WorkoutExports

    @Environment(\.modelContext) private var history
    @Query(sort: \WorkoutRecord.startedAt, order: .reverse) private var records: [WorkoutRecord]
    @State private var pendingDeletion: WorkoutRecord?
    @State private var deletionFailed = false

    var body: some View {
        List(records) { record in
            NavigationLink {
                WorkoutDetailsView(record: record, exports: exports)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.name)
                            .font(.headline)
                        Text(record.startedAt, format: .dateTime.day().month().year().hour().minute())
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(formatTime(record.elapsed))
                            .monospacedDigit()
                        if let calories = record.activeKilocalories {
                            Text("\(Int(calories.rounded())) kcal")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .fixedSize()
                }
                .environment(\.timeZone, record.timeZone)
                .padding(.vertical, 4)
            }
            .swipeActions(allowsFullSwipe: false) {
                if !exports.busy.contains(record.startedAt) {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        pendingDeletion = record
                    }
                }
            }
        }
        .navigationTitle("History")
        .overlay {
            if records.isEmpty {
                ContentUnavailableView("No workouts yet", systemImage: "clock.arrow.circlepath",
                                       description: Text("Completed workouts will appear here."))
            }
        }
        .alert("Delete from history?", isPresented: Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }
        ), presenting: pendingDeletion) { record in
            Button("Delete", role: .destructive) {
                let start = record.startedAt
                history.delete(record)
                do {
                    try history.save()
                    exports.discardRetries(for: start)
                } catch {
                    history.rollback()
                    deletionFailed = true
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Workouts already sent to other services will stay there.")
        }
        .alert("Couldn’t delete workout", isPresented: $deletionFailed) {
            Button("OK") {}
        }
    }
}
