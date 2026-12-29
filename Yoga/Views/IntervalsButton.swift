import SwiftUI

struct IntervalsButton: View {
    let intervals: IntervalsClient
    @State private var askKey = false
    @State private var apiKey = ""

    var body: some View {
        Button(label.title, action: tap)
            .accessibilityLabel(label.accessibility)
            .font(.footnote)
            .disabled(intervals.status == .sending)
            .alert("Intervals.icu API", isPresented: $askKey) {
                SecureField("API key", text: $apiKey)
                Button("Save") {
                    intervals.setAPIKey(apiKey)
                    apiKey = ""
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("From intervals.icu/settings, Developer Settings. Stored in the Keychain.")
            }
    }

    private var label: (title: String, accessibility: String) {
        switch intervals.status {
        case .disconnected: ("Intervals", "Connect Intervals.icu")
        case .connected: ("Intervals ✓", "Intervals.icu connected")
        case .sending: ("Intervals…", "Sending to Intervals.icu")
        case .failed: ("Intervals ↻", "Intervals.icu upload failed. Retry")
        }
    }

    private func tap() {
        if intervals.status == .failed {
            Task { await intervals.retry() }
        } else {
            askKey = true
        }
    }
}
