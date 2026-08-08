import Foundation

/// The device models (HWModel) the app treats as controllable lights.
public enum NHCLightKind: String, Codable, Sendable, CaseIterable {
    case light          // on/off relay behind a light output
    case dimmer         // dimmable light
    case socket         // switched socket (optional in UI)
    case switchedGeneric = "switched-generic"

    public var isDimmable: Bool { self == .dimmer }
}

/// A light in the installation, derived from an `action` device with a supported model.
public struct NHCLight: Identifiable, Codable, Equatable, Sendable {
    public let id: String            // device Uuid
    public var name: String
    public var kind: NHCLightKind
    public var roomID: String?
    public var roomName: String?
    public var isOn: Bool
    /// 0–100, only meaningful when `kind.isDimmable`.
    public var brightness: Int?
    public var isOnline: Bool

    public init(
        id: String,
        name: String,
        kind: NHCLightKind,
        roomID: String? = nil,
        roomName: String? = nil,
        isOn: Bool = false,
        brightness: Int? = nil,
        isOnline: Bool = true
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.roomID = roomID
        self.roomName = roomName
        self.isOn = isOn
        self.brightness = brightness
        self.isOnline = isOnline
    }

    /// Builds a light from a `devices.list` entry; nil when the device is not a supported light.
    public init?(message: NHCDeviceMessage) {
        guard message.type == "action",
              let model = message.model,
              let kind = NHCLightKind(rawValue: model)
        else { return nil }

        self.id = message.uuid
        self.name = message.name ?? "Unnamed"
        self.kind = kind
        self.roomID = message.parameters?["LocationId"]
        self.roomName = message.parameters?["LocationName"]
        self.isOn = message.properties?["Status"]?.lowercased() == "on"
        self.brightness = (message.properties?["Brightness"])
            .flatMap(Double.init)
            .map { max(0, min(100, Int($0))) }
        self.isOnline = message.isOnline
    }

    /// Applies a `devices.status` event's property changes. Returns true if anything changed.
    @discardableResult
    public mutating func apply(properties: NHCPropertyList, online: String? = nil) -> Bool {
        var changed = false
        if let status = properties["Status"] {
            let on = status.lowercased() == "on"
            if on != isOn { isOn = on; changed = true }
        }
        if kind.isDimmable, let raw = properties["Brightness"], let value = Double(raw) {
            let level = max(0, min(100, Int(value)))
            if level != brightness { brightness = level; changed = true }
        }
        if let online {
            let flag = online.lowercased() == "true"
            if flag != isOnline { isOnline = flag; changed = true }
        }
        return changed
    }

    // MARK: Control payloads

    /// Properties payload to switch this light on or off.
    public func setStatusProperties(on: Bool) -> NHCPropertyList {
        NHCPropertyList(["Status": on ? "On" : "Off"])
    }

    /// Properties payload to set brightness (dimmers only). Also turns the light on,
    /// since Brightness 1–100 with Status Off stays dark.
    public func setBrightnessProperties(_ level: Int) -> NHCPropertyList {
        let clamped = max(0, min(100, level))
        return NHCPropertyList(["Brightness": String(clamped), "Status": clamped == 0 ? "Off" : "On"])
    }
}

/// A room/location in the installation.
public struct NHCRoom: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}
