import SwiftUI

@main
struct NikoLightsApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            Group {
                switch model.phase {
                case .onboarding:
                    OnboardingView()
                case .running:
                    LightsView()
                }
            }
            .environment(model)
            .onChange(of: scenePhase) { _, newPhase in
                // The MQTT connection doesn't survive backgrounding; reconnect on return.
                guard model.phase == .running else { return }
                switch newPhase {
                case .active:
                    model.startSession()
                case .background:
                    Task { await model.stopSession() }
                default:
                    break
                }
            }
        }
    }
}
