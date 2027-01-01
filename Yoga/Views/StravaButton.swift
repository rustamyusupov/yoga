import SwiftUI

struct StravaButton: View {
    let strava: StravaClient
    @State private var auth = StravaAuth()
    @State private var showFailure = false
    @State private var askCredentials = false
    @State private var clientId = ""
    @State private var clientSecret = ""
    @State private var error: String?

    var body: some View {
        Button(label.title, action: tap)
            .accessibilityLabel(label.accessibility)
            .font(.footnote)
            .disabled(strava.status == .sending)
            .alert("Couldn’t send to Strava", isPresented: $showFailure) {
                Button("Retry") { Task { await strava.retry() } }
                Button("Reconnect") { connect() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Check Strava first. Sending this workout again may create a duplicate.")
            }
            .alert("Strava API", isPresented: $askCredentials) {
                TextField("Client ID", text: $clientId)
                    .keyboardType(.numberPad)
                TextField("Client Secret", text: $clientSecret)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Button("Connect") {
                    strava.setCredentials(clientId: clientId, clientSecret: clientSecret)
                    connect()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("From strava.com/settings/api. Stored in the Keychain.")
            }
            .alert("Strava", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK") { error = nil }
            } message: {
                Text(error ?? "")
            }
    }

    private var label: (title: String, accessibility: String) {
        switch strava.status {
        case .disconnected: ("Strava", "Connect Strava")
        case .connected: ("Strava ✓", "Strava connected")
        case .sending: ("Strava…", "Sending to Strava")
        case .failed: ("Strava ↻", "Strava upload failed. Retry")
        }
    }

    private func tap() {
        if strava.status == .failed {
            showFailure = true
        } else if strava.hasCredentials {
            connect()
        } else {
            askCredentials = true
        }
    }

    private func connect() {
        Task {
            do {
                let url = try strava.authorizeURL(redirectURI: StravaAuth.redirectURI)
                let code = try await auth.authorize(url: url)
                try await strava.exchange(code: code)
            } catch StravaAuth.Failure.cancelled {
                // user closed the browser
            } catch {
                self.error = "Authorization failed: \(error)"
            }
        }
    }
}
