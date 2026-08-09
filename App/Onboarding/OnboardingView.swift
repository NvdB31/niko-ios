import SwiftUI
import NHCKit

struct OnboardingView: View {
    @Environment(AppModel.self) private var model

    @State private var host = ""
    @State private var token = ""
    @State private var isConnecting = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Connect to the Niko Home Control controller on your home network.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                Section {
                    TextField("Host — e.g. Niko870A.local or 192.168.1.10", text: $host)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                } header: {
                    Text("Controller")
                } footer: {
                    Text("The controller's hostname is Niko followed by the last 4 characters of its MAC address (printed on the device), ending in .local.")
                }

                Section {
                    TextField("Paste your JWT token", text: $token, axis: .vertical)
                        .lineLimit(3...6)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(.footnote, design: .monospaced))
                } header: {
                    Text("Hobby API token")
                } footer: {
                    Text("Get the token by enabling the Hobby API connected service in your mynikohomecontrol.niko.eu account. It stays on this device.")
                }

                if let errorMessage {
                    Section {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        connect()
                    } label: {
                        if isConnecting {
                            HStack {
                                ProgressView()
                                Text("Connecting…")
                            }
                        } else {
                            Text("Connect")
                        }
                    }
                    .disabled(host.isEmpty || token.isEmpty || isConnecting)
                }
            }
            .navigationTitle("Niko Lights")
        }
    }

    private func connect() {
        isConnecting = true
        errorMessage = nil
        Task {
            do {
                try await model.completeOnboarding(host: host, token: token)
            } catch MQTTSessionError.connectionRefused {
                errorMessage = "The controller refused the token. Check that you pasted the full Hobby API token and that it hasn't expired."
            } catch MQTTSessionError.timeout {
                errorMessage = "No response from the controller. Make sure you're on your home Wi-Fi and the host is correct."
            } catch {
                errorMessage = "Connection failed: \(error.localizedDescription)"
            }
            isConnecting = false
        }
    }
}
