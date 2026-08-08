import AppIntents
import WidgetKit
import NHCKit

/// Runs one short-lived MQTT command session from a widget/Shortcuts context:
/// connect → publish → await the confirming status event → disconnect,
/// then refreshes the shared snapshot and widget timelines.
enum QuickAction {
    static func perform(changes: [(uuid: String, properties: NHCPropertyList)]) async throws {
        guard let store = NHCSharedStore(),
              let configuration = store.mqttConfiguration(clientID: "nikolights-widget")
        else {
            throw QuickActionError.notConfigured
        }
        let known = store.snapshot?.lights ?? []
        do {
            let result = try await NHCQuickCommand.run(
                configuration: configuration,
                changes: changes,
                knownLights: known
            )
            store.updateLights(result.lights)
        } catch {
            WidgetCenter.shared.reloadAllTimelines()
            throw QuickActionError.unreachable
        }
        WidgetCenter.shared.reloadAllTimelines()
    }
}

enum QuickActionError: Error, CustomLocalizedStringResourceConvertible {
    case notConfigured
    case unreachable

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notConfigured:
            return "Open the Niko Lights app first to connect to your controller."
        case .unreachable:
            return "Couldn't reach the controller. Are you on your home Wi-Fi?"
        }
    }
}

struct ToggleLightIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Light"
    static let description = IntentDescription("Turns a Niko Home Control light on or off.")

    @Parameter(title: "Light")
    var light: LightEntity

    init() {}
    init(light: LightEntity) {
        self.light = light
    }

    func perform() async throws -> some IntentResult {
        let store = NHCSharedStore()
        let current = store?.snapshot?.lights.first { $0.id == light.id }
        let turnOn = !(current?.isOn ?? false)
        // Optimistic snapshot flip so the widget re-renders instantly.
        if let store, var snapshot = store.snapshot,
           let index = snapshot.lights.firstIndex(where: { $0.id == light.id }) {
            snapshot.lights[index].isOn = turnOn
            store.snapshot = snapshot
            WidgetCenter.shared.reloadAllTimelines()
        }
        try await QuickAction.perform(changes: [
            (uuid: light.id, properties: NHCPropertyList(["Status": turnOn ? "On" : "Off"]))
        ])
        return .result()
    }
}

struct AllLightsOffIntent: AppIntent {
    static let title: LocalizedStringResource = "All Lights Off"
    static let description = IntentDescription("Turns every Niko Home Control light off.")

    init() {}

    func perform() async throws -> some IntentResult {
        let lights = NHCSharedStore()?.snapshot?.lights.filter(\.isOn) ?? []
        guard !lights.isEmpty else { return .result() }
        try await QuickAction.perform(changes: lights.map {
            (uuid: $0.id, properties: NHCPropertyList(["Status": "Off"]))
        })
        return .result()
    }
}

/// Configuration intent for the Lock Screen widget: which light it shows/toggles.
struct SelectLightIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Choose Light"
    static let description = IntentDescription("Pick the light this widget controls.")

    @Parameter(title: "Light")
    var light: LightEntity?
}
