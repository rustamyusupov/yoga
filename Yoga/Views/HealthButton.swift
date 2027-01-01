import SwiftUI

struct HealthButton: View {
    let health: HealthClient
    @State private var showOptions = false
    @State private var error: String?

    var body: some View {
        Button(label.title, action: tap)
            .accessibilityLabel(label.accessibility)
            .font(.footnote)
            .disabled(health.status == .connecting || health.status == .unavailable || health.isSaving)
            .alert(health.canRetry ? "Couldn’t save workout" : "Disconnect Apple Health?", isPresented: $showOptions) {
                if health.canRetry {
                    Button("Retry") { Task { await health.retry() } }
                }
                Button("Disconnect", role: .destructive) { health.disconnect() }
                Button("Cancel", role: .cancel) {}
            } message: {
                if health.canRetry {
                    Text("Retry saving to Apple Health. Disconnecting will clear pending retries but keep your workout history.")
                } else {
                    Text("Yoga will stop saving workouts. Existing workouts and Health permissions will stay unchanged.")
                }
            }
            .alert("Apple Health", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: {
                Text(error ?? "")
            }
    }

    private var label: (title: String, accessibility: String) {
        switch health.status {
        case .unavailable: ("Apple", "Apple Health unavailable")
        case .disconnected: ("Apple", "Connect Apple Health")
        case .connecting: ("Apple…", "Connecting to Apple Health")
        case .connected where health.isSaving: ("Apple…", "Saving to Apple Health")
        case .connected where health.canRetry: ("Apple ↻", "Apple Health save failed. Retry")
        case .connected: ("Apple ✓", "Apple Health connected")
        }
    }

    private func tap() {
        if health.status == .connected {
            showOptions = true
            return
        }

        Task {
            do {
                try await health.connect()
            } catch HealthClient.Failure.workoutAccessDenied {
                error = "Allow Yoga to write Workouts in the Health app, then try again."
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
