import SwiftUI

struct HealthButton: View {
    let health: HealthClient
    @State private var confirmDisconnect = false
    @State private var error: String?

    var body: some View {
        Button(label.title, action: tap)
            .accessibilityLabel(label.accessibility)
            .font(.footnote)
            .disabled(health.status == .connecting || health.status == .unavailable)
            .alert("Disconnect Apple Health?", isPresented: $confirmDisconnect) {
                Button("Disconnect", role: .destructive) { health.disconnect() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Yoga will stop saving workouts. Existing workouts and Health permissions will stay unchanged.")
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
        case .connected: ("Apple ✓", "Apple Health connected")
        }
    }

    private func tap() {
        if health.status == .connected {
            confirmDisconnect = true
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
