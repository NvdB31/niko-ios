import SwiftUI
import WidgetKit
import NHCKit

@main
struct NikoLightsWidgetBundle: WidgetBundle {
    var body: some Widget {
        LightsGridWidget()
        SingleLightWidget()
    }
}

// MARK: - Shared timeline plumbing

struct LightsEntry: TimelineEntry {
    let date: Date
    let lights: [NHCLight]
    let isConfigured: Bool

    static func current() -> LightsEntry {
        let store = NHCSharedStore()
        let snapshot = store?.snapshot
        let configured = store?.controllerConfig != nil
        let picked = snapshot?.widgetLightIDs ?? []
        let lights = snapshot?.lights ?? []
        let ordered = picked.compactMap { id in lights.first { $0.id == id } }
        return LightsEntry(
            date: Date(),
            lights: ordered.isEmpty ? Array(lights.prefix(4)) : ordered,
            isConfigured: configured
        )
    }
}

// MARK: - Home Screen grid widget

struct LightsGridProvider: TimelineProvider {
    func placeholder(in context: Context) -> LightsEntry {
        LightsEntry(date: Date(), lights: [
            NHCLight(id: "1", name: "Kitchen", kind: .light, isOn: true),
            NHCLight(id: "2", name: "Living room", kind: .dimmer, isOn: false, brightness: 60),
        ], isConfigured: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (LightsEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : .current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LightsEntry>) -> Void) {
        // State changes are pushed via reloadAllTimelines from the app and intents;
        // the hourly refresh only ages out stale data.
        completion(Timeline(entries: [.current()], policy: .after(Date().addingTimeInterval(3600))))
    }
}

struct LightsGridWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "LightsGrid", provider: LightsGridProvider()) { entry in
            LightsGridView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Lights")
        .description("Toggle your favourite lights. Pick them in the app's settings.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct LightsGridView: View {
    @Environment(\.widgetFamily) private var family
    let entry: LightsEntry

    private var visibleLights: [NHCLight] {
        Array(entry.lights.prefix(family == .systemSmall ? 4 : 8))
    }

    var body: some View {
        if !entry.isConfigured {
            Text("Open Niko Lights to connect to your controller.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if visibleLights.isEmpty {
            VStack(spacing: 4) {
                Image(systemName: "lightbulb")
                Text("Pick widget lights in the app's settings.")
                    .font(.caption)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)
        } else {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                ForEach(visibleLights) { light in
                    Button(intent: ToggleLightIntent(light: LightEntity(light: light))) {
                        HStack(spacing: 6) {
                            Image(systemName: light.isOn ? "lightbulb.fill" : "lightbulb")
                                .foregroundStyle(light.isOn ? .yellow : .secondary)
                            Text(light.name)
                                .font(.caption2)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 10)
                        .background(light.isOn ? AnyShapeStyle(.fill.secondary) : AnyShapeStyle(.fill.tertiary),
                                    in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Lock Screen single-light widget

struct SingleLightEntry: TimelineEntry {
    let date: Date
    let light: NHCLight?
}

struct SingleLightProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SingleLightEntry {
        SingleLightEntry(date: Date(), light: NHCLight(id: "1", name: "Kitchen", kind: .light, isOn: true))
    }

    func snapshot(for configuration: SelectLightIntent, in context: Context) async -> SingleLightEntry {
        entry(for: configuration)
    }

    func timeline(for configuration: SelectLightIntent, in context: Context) async -> Timeline<SingleLightEntry> {
        Timeline(entries: [entry(for: configuration)], policy: .after(Date().addingTimeInterval(3600)))
    }

    private func entry(for configuration: SelectLightIntent) -> SingleLightEntry {
        let lights = NHCSharedStore()?.snapshot?.lights ?? []
        let light = configuration.light.flatMap { picked in lights.first { $0.id == picked.id } }
            ?? lights.first
        return SingleLightEntry(date: Date(), light: light)
    }
}

struct SingleLightWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: "SingleLight",
            intent: SelectLightIntent.self,
            provider: SingleLightProvider()
        ) { entry in
            SingleLightView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Light Toggle")
        .description("Turn one light on or off from your Lock Screen.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .systemSmall])
    }
}

struct SingleLightView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SingleLightEntry

    var body: some View {
        if let light = entry.light {
            switch family {
            case .accessoryCircular:
                Button(intent: ToggleLightIntent(light: LightEntity(light: light))) {
                    VStack(spacing: 2) {
                        Image(systemName: light.isOn ? "lightbulb.fill" : "lightbulb")
                            .font(.title3)
                        Text(light.name)
                            .font(.system(size: 9))
                            .lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
            default:
                Button(intent: ToggleLightIntent(light: LightEntity(light: light))) {
                    HStack {
                        Image(systemName: light.isOn ? "lightbulb.fill" : "lightbulb")
                            .foregroundStyle(light.isOn ? .yellow : .secondary)
                        VStack(alignment: .leading) {
                            Text(light.name)
                                .font(.headline)
                                .lineLimit(1)
                            Text(light.isOn ? "On" : "Off")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)
            }
        } else {
            Image(systemName: "lightbulb.slash")
                .foregroundStyle(.secondary)
        }
    }
}
