import Foundation
#if canImport(Security)
import Security
#endif

/// Configuration and last-known-state shared between the app and the widget
/// extension through an App Group container. The JWT token lives in the
/// Keychain (shared access group), never in UserDefaults.
public struct NHCSharedStore: Sendable {
    public static let appGroupID = "group.com.nvdb.nikolights"
    private static let keychainAccount = "nhc-hobby-api-token"

    public struct ControllerConfig: Codable, Equatable, Sendable {
        public var host: String
        public var port: UInt16
        public var username: String
        /// SHA-256 fingerprint of the controller's TLS certificate, pinned on first use.
        public var certificateFingerprint: String?

        public init(host: String, port: UInt16 = 8884, username: String = "hobby", certificateFingerprint: String? = nil) {
            self.host = host
            self.port = port
            self.username = username
            self.certificateFingerprint = certificateFingerprint
        }
    }

    public struct Snapshot: Codable, Equatable, Sendable {
        public var lights: [NHCLight]
        public var updatedAt: Date
        /// Uuids the user picked to expose in widgets, in display order.
        public var widgetLightIDs: [String]

        public init(lights: [NHCLight], updatedAt: Date = Date(), widgetLightIDs: [String] = []) {
            self.lights = lights
            self.updatedAt = updatedAt
            self.widgetLightIDs = widgetLightIDs
        }
    }

    private let defaults: UserDefaults

    public init?(appGroupID: String = NHCSharedStore.appGroupID) {
        guard let defaults = UserDefaults(suiteName: appGroupID) else { return nil }
        self.defaults = defaults
    }

    // MARK: Controller config

    public var controllerConfig: ControllerConfig? {
        get {
            guard let data = defaults.data(forKey: "controllerConfig") else { return nil }
            return try? JSONDecoder().decode(ControllerConfig.self, from: data)
        }
        nonmutating set {
            defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "controllerConfig")
        }
    }

    // MARK: Lights snapshot

    public var snapshot: Snapshot? {
        get {
            guard let data = defaults.data(forKey: "snapshot") else { return nil }
            return try? JSONDecoder().decode(Snapshot.self, from: data)
        }
        nonmutating set {
            defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "snapshot")
        }
    }

    public func updateLights(_ lights: [NHCLight]) {
        var next = snapshot ?? Snapshot(lights: [])
        next.lights = lights
        next.updatedAt = Date()
        snapshot = next
    }

    // MARK: Token (Keychain)

    #if canImport(Security)
    @discardableResult
    public func saveToken(_ token: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.appGroupID,
            kSecAttrAccount as String: Self.keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = Data(token.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    public func loadToken() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.appGroupID,
            kSecAttrAccount as String: Self.keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func deleteToken() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.appGroupID,
            kSecAttrAccount as String: Self.keychainAccount,
        ]
        SecItemDelete(query as CFDictionary)
    }
    #endif
}

#if canImport(Network)
extension NHCSharedStore {
    /// Builds an MQTT configuration from the stored controller config + token.
    /// Uses the pinned certificate fingerprint when available.
    public func mqttConfiguration(clientID: String) -> MQTTSession.Configuration? {
        guard let config = controllerConfig, let token = loadToken() else { return nil }
        return MQTTSession.Configuration(
            host: config.host,
            port: config.port,
            username: config.username,
            password: token,
            clientID: clientID,
            tlsValidation: config.certificateFingerprint.map { .pinned(sha256: $0) } ?? .acceptAny
        )
    }
}
#endif
