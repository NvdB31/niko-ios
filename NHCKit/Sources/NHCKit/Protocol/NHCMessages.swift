import Foundation

/// MQTT topics used by the Hobby API control service.
public enum NHCTopic {
    public static let devicesCmd = "hobby/control/devices/cmd"
    public static let devicesRsp = "hobby/control/devices/rsp"
    public static let devicesEvt = "hobby/control/devices/evt"
    public static let devicesErr = "hobby/control/devices/err"
    public static let locationsCmd = "hobby/control/locations/cmd"
    public static let locationsRsp = "hobby/control/locations/rsp"

    /// Topics the client subscribes to on connect.
    public static let subscriptions = [devicesRsp, devicesEvt, devicesErr, locationsRsp]
}

public enum NHCMethod: String, Codable, Sendable {
    case devicesList = "devices.list"
    case devicesControl = "devices.control"
    case devicesStatus = "devices.status"
    case devicesAdded = "devices.added"
    case devicesRemoved = "devices.removed"
    case devicesChanged = "devices.changed"
    case devicesParamChanged = "devices.param_changed"
    case locationsList = "locations.list"
}

// MARK: - Outgoing commands

/// `{"Method": "devices.list"}` — request the full device inventory.
public struct NHCListCommand: Encodable, Sendable {
    public let method = "devices.list"
    enum CodingKeys: String, CodingKey { case method = "Method" }
    public init() {}
}

/// `devices.control` — set one or more properties on one or more devices.
public struct NHCControlCommand: Encodable, Sendable {
    public struct Device: Encodable, Sendable {
        public let uuid: String
        public let properties: NHCPropertyList

        public init(uuid: String, properties: NHCPropertyList) {
            self.uuid = uuid
            self.properties = properties
        }

        enum CodingKeys: String, CodingKey {
            case uuid = "Uuid"
            case properties = "Properties"
        }
    }

    public let devices: [Device]

    public init(devices: [Device]) {
        self.devices = devices
    }

    public init(uuid: String, properties: KeyValuePairs<String, String>) {
        self.devices = [Device(uuid: uuid, properties: NHCPropertyList(properties))]
    }

    enum CodingKeys: String, CodingKey { case method = "Method", params = "Params" }
    enum ParamKeys: String, CodingKey { case devices = "Devices" }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode("devices.control", forKey: .method)
        var params = container.nestedUnkeyedContainer(forKey: .params)
        var param = params.nestedContainer(keyedBy: ParamKeys.self)
        try param.encode(devices, forKey: .devices)
    }
}

// MARK: - Incoming messages

/// Generic envelope used to sniff the `Method` before full decoding.
public struct NHCEnvelope: Decodable, Sendable {
    public let method: String
    enum CodingKeys: String, CodingKey { case method = "Method" }
}

/// A device entry as it appears in `devices.list` responses and `devices.status` events.
/// Fields that only appear in the full list response are optional.
public struct NHCDeviceMessage: Decodable, Sendable {
    public let uuid: String
    public let name: String?
    public let type: String?
    public let model: String?
    public let technology: String?
    public let identifier: String?
    public let online: String?
    public let properties: NHCPropertyList?
    public let parameters: NHCPropertyList?

    enum CodingKeys: String, CodingKey {
        case uuid = "Uuid"
        case name = "Name"
        case type = "Type"
        case model = "Model"
        case technology = "Technology"
        case identifier = "Identifier"
        case online = "Online"
        case properties = "Properties"
        case parameters = "Parameters"
    }

    public var isOnline: Bool { (online ?? "True").lowercased() == "true" }
}

/// Decoded `devices.list` response or `devices.status`/`devices.added`/… event.
public struct NHCDevicesMessage: Decodable, Sendable {
    public let method: String
    public let devices: [NHCDeviceMessage]

    enum CodingKeys: String, CodingKey { case method = "Method", params = "Params" }
    enum ParamKeys: String, CodingKey { case devices = "Devices" }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        method = try container.decode(String.self, forKey: .method)
        var devices: [NHCDeviceMessage] = []
        var params = try container.nestedUnkeyedContainer(forKey: .params)
        while !params.isAtEnd {
            let param = try params.nestedContainer(keyedBy: ParamKeys.self)
            if let batch = try param.decodeIfPresent([NHCDeviceMessage].self, forKey: .devices) {
                devices.append(contentsOf: batch)
            }
        }
        self.devices = devices
    }
}

/// Error published on `hobby/control/devices/err`.
public struct NHCErrorMessage: Decodable, Error, Sendable {
    public let method: String?
    public let errCode: String
    public let errMessage: String

    enum CodingKeys: String, CodingKey {
        case method = "Method"
        case errCode = "ErrCode"
        case errMessage = "ErrMessage"
    }
}

// MARK: - Coding helpers

public enum NHCCoding {
    public static let encoder = JSONEncoder()
    public static let decoder = JSONDecoder()

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try encoder.encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try decoder.decode(type, from: data)
    }
}
