import AppIntents
import NHCKit

/// A light exposed to the widget configuration UI and Shortcuts,
/// backed by the App Group snapshot (no network needed to enumerate).
struct LightEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Light"
    static let defaultQuery = LightQuery()

    let id: String
    let name: String
    let roomName: String?
    let isDimmable: Bool

    var displayRepresentation: DisplayRepresentation {
        if let roomName {
            return DisplayRepresentation(title: "\(name)", subtitle: "\(roomName)")
        }
        return DisplayRepresentation(title: "\(name)")
    }

    init(light: NHCLight) {
        self.id = light.id
        self.name = light.name
        self.roomName = light.roomName
        self.isDimmable = light.kind.isDimmable
    }
}

struct LightQuery: EntityQuery {
    private var snapshotLights: [NHCLight] {
        NHCSharedStore()?.snapshot?.lights ?? []
    }

    func entities(for identifiers: [String]) async throws -> [LightEntity] {
        snapshotLights.filter { identifiers.contains($0.id) }.map(LightEntity.init(light:))
    }

    func suggestedEntities() async throws -> [LightEntity] {
        snapshotLights.map(LightEntity.init(light:))
    }

    func defaultResult() async -> LightEntity? {
        snapshotLights.first.map(LightEntity.init(light:))
    }
}
