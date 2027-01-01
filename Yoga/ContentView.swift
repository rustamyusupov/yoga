import SwiftData
import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var history
    @State private var showHistory = false
    @State private var historySaveFailed = false
    @State private var store = WorkoutStore()
    @State private var timer = WorkoutTimer(timers: [])
    @State private var sounds = WorkoutSounds(player: SoundPlayer())
    @State private var strava = StravaClient()
    @State private var intervals = IntervalsClient()
    @State private var health = HealthClient()

    var body: some View {
        NavigationStack {
            Group {
                if let workout = store.workout, !workout.timers.isEmpty {
                    WorkoutView(workout: workout, timer: timer, strava: strava, intervals: intervals, health: health)
                } else {
                    EmptyWorkoutView(action: importFromPasteboard)
                }
            }
            .navigationTitle(store.workout?.name ?? "Yoga")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $showHistory) {
                WorkoutHistoryView()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("History", systemImage: "clock.arrow.circlepath") { showHistory = true }
                        Divider()
                        Button("Paste URL", systemImage: "doc.on.clipboard", action: importFromPasteboard)
                        Button("Reload", systemImage: "arrow.clockwise") {
                            Task { await store.reload() }
                        }
                        .disabled(store.url == nil)
                        Divider()
                        Toggle("Strava", isOn: $strava.isEnabled)
                            .disabled(strava.status == .sending)
                        Toggle("Intervals.icu", isOn: $intervals.isEnabled)
                            .disabled(intervals.status == .sending)
                        Toggle("Apple Health", isOn: $health.isEnabled)
                            .disabled(health.status == .connecting || health.isSaving)
                    } label: {
                        if store.isLoading {
                            ProgressView()
                        } else {
                            Image(systemName: "ellipsis")
                                .accessibilityLabel("More")
                        }
                    }
                    .disabled(store.isLoading)
                }
            }
            .alert("Import failed", isPresented: hasError) {
                Button("OK") { store.error = nil }
            } message: {
                Text(errorMessage)
            }
        }
        .alert("History save failed", isPresented: $historySaveFailed) {
            Button("OK") {}
        } message: {
            Text("Some workout data could not be saved on this device. Exports will still be attempted.")
        }
        .task {
            if store.workout == nil, store.url != nil {
                await store.reload()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { health.refresh() }
        }
        .onChange(of: store.workout, initial: true) { _, workout in
            timer.reset()
            timer = WorkoutTimer(timers: workout?.timers ?? [], onEvent: {
                [sounds, strava, intervals, health, history, saveFailed = $historySaveFailed] event in
                sounds.handle(event)

                if case .complete(let summary) = event, let workout {
                    summary.complete(
                        workout: workout,
                        history: history,
                        health: health,
                        intervals: intervals,
                        strava: strava
                    ) {
                        saveFailed.wrappedValue = true
                    }
                }
            })
        }
        .onChange(of: timer.isRunning) { _, isRunning in
            // keep the screen on while the workout runs in the foreground
            UIApplication.shared.isIdleTimerDisabled = isRunning

            if isRunning {
                sounds.player.startWorkout()
            } else {
                sounds.player.endWorkout()
            }
        }
    }

    private var hasError: Binding<Bool> {
        Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })
    }

    private var errorMessage: String {
        switch store.error {
        case .noURL: "Copy a workout JSON link first."
        case .badResponse(let status): "Could not download the workout (\(status))."
        case .invalidWorkout: "The link does not point to a valid workout."
        case nil: ""
        }
    }

    private func importFromPasteboard() {
        let url = Pasteboard.url()
        Task { await store.load(from: url) }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: WorkoutRecord.self, inMemory: true)
}
