import SwiftUI
import NHCKit

struct LightsView: View {
    @Environment(AppModel.self) private var model
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            List {
                connectionBanner

                ForEach(model.rooms, id: \.name) { room in
                    Section(room.name) {
                        ForEach(room.lights) { light in
                            LightRow(light: light)
                        }
                    }
                }
            }
            .navigationTitle("Lights")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("All off", systemImage: "lightbulb.slash") {
                        model.allOff()
                    }
                    .disabled(!model.lights.contains(where: \.isOn))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") {
                        showSettings = true
                    }
                }
            }
            .sheet(isPresented: $showSettings) {
                SettingsView()
            }
            .overlay {
                if model.lights.isEmpty, model.connectionState == .connected {
                    ContentUnavailableView(
                        "No lights found",
                        systemImage: "lightbulb",
                        description: Text("The controller reported no light or dimmer actions.")
                    )
                }
            }
        }
        .task { model.startSession() }
    }

    @ViewBuilder
    private var connectionBanner: some View {
        switch model.connectionState {
        case .connecting:
            Label("Connecting to controller…", systemImage: "antenna.radiowaves.left.and.right")
                .foregroundStyle(.secondary)
        case let .disconnected(reason):
            Label(reason.map { "Disconnected: \($0)" } ?? "Disconnected",
                  systemImage: "wifi.exclamationmark")
                .foregroundStyle(.orange)
        case .connected, .idle:
            EmptyView()
        }
    }
}

struct LightRow: View {
    @Environment(AppModel.self) private var model
    let light: NHCLight

    /// Local slider position so dragging feels immediate; commits on release.
    @State private var draft: Double?

    var body: some View {
        VStack(spacing: 6) {
            Toggle(isOn: Binding(
                get: { light.isOn },
                set: { _ in model.toggle(light) }
            )) {
                Label {
                    Text(light.name)
                } icon: {
                    Image(systemName: light.kind.isDimmable ? "light.max" : "lightbulb")
                        .foregroundStyle(light.isOn ? .yellow : .secondary)
                }
            }
            .disabled(!light.isOnline)

            if light.kind.isDimmable {
                Slider(
                    value: Binding(
                        get: { draft ?? Double(light.isOn ? (light.brightness ?? 0) : 0) },
                        set: { draft = $0 }
                    ),
                    in: 0...100,
                    step: 1
                ) { editing in
                    if !editing, let value = draft {
                        model.setBrightness(light, level: Int(value))
                        draft = nil
                    }
                }
                .disabled(!light.isOnline)
            }

            if !light.isOnline {
                Text("Offline")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 2)
    }
}
