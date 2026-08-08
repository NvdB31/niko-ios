import SwiftUI
import NHCKit

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmSignOut = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Controller") {
                    LabeledContent("Host", value: model.store?.controllerConfig?.host ?? "—")
                    LabeledContent("Port", value: "\(model.store?.controllerConfig?.port ?? 8884)")
                    if let fingerprint = model.store?.controllerConfig?.certificateFingerprint {
                        LabeledContent("Certificate") {
                            Text(fingerprint.prefix(16) + "…")
                                .font(.system(.caption, design: .monospaced))
                        }
                    }
                }

                Section("Hobby API token") {
                    if let expiry = model.tokenExpiry {
                        LabeledContent("Expires", value: expiry.formatted(date: .abbreviated, time: .omitted))
                        if expiry < Date().addingTimeInterval(30 * 24 * 3600) {
                            Label("Renew the token soon in your mynikohomecontrol account, then sign out and reconnect.",
                                  systemImage: "exclamationmark.triangle")
                                .font(.callout)
                                .foregroundStyle(.orange)
                        }
                    } else {
                        Text("Token expiry unknown")
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    ForEach(model.lights) { light in
                        let isPicked = model.widgetLightIDs.contains(light.id)
                        Button {
                            if isPicked {
                                model.widgetLightIDs.removeAll { $0 == light.id }
                            } else {
                                model.widgetLightIDs.append(light.id)
                            }
                        } label: {
                            HStack {
                                Text(light.name)
                                if let room = light.roomName {
                                    Text(room).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if isPicked {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                }
                            }
                        }
                        .tint(.primary)
                    }
                } header: {
                    Text("Widget lights")
                } footer: {
                    Text("Lights shown in the Home Screen widget, in the order you select them. Lock Screen widgets are configured on the widget itself.")
                }

                Section {
                    Button("Disconnect & forget this controller", role: .destructive) {
                        confirmSignOut = true
                    }
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog(
                "This removes the controller, token, and widget configuration from this device.",
                isPresented: $confirmSignOut,
                titleVisibility: .visible
            ) {
                Button("Disconnect", role: .destructive) {
                    Task {
                        await model.signOut()
                        dismiss()
                    }
                }
            }
        }
    }
}
