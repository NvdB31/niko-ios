#if canImport(Network)
import Foundation

/// High-level, long-lived connection to a Niko Home Control installation.
/// Owns an `MQTTSession`, loads the device inventory, applies status events,
/// and republishes the resulting lights snapshot to observers.
public actor NHCControllerSession {
    public enum State: Sendable, Equatable {
        case idle
        case connecting
        case connected
        case disconnected(reason: String?)
    }

    public struct Update: Sendable {
        public let state: State
        public let lights: [NHCLight]
    }

    private let configuration: MQTTSession.Configuration
    private var session: MQTTSession?
    private var eventLoop: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var listContinuation: CheckedContinuation<Void, Error>?

    public private(set) var state: State = .idle
    public private(set) var lights: [String: NHCLight] = [:]

    private var updateContinuations: [UUID: AsyncStream<Update>.Continuation] = [:]
    private var shouldReconnect = false
    private var reconnectDelay: TimeInterval = 1

    public init(configuration: MQTTSession.Configuration) {
        self.configuration = configuration
    }

    // MARK: Observation

    /// Stream of state/lights updates. Emits the current snapshot immediately.
    public func updates() -> AsyncStream<Update> {
        let id = UUID()
        return AsyncStream { continuation in
            updateContinuations[id] = continuation
            continuation.yield(Update(state: state, lights: sortedLights))
            continuation.onTermination = { _ in
                Task { await self.removeContinuation(id) }
            }
        }
    }

    private func removeContinuation(_ id: UUID) {
        updateContinuations[id] = nil
    }

    private var sortedLights: [NHCLight] {
        lights.values.sorted {
            ($0.roomName ?? "", $0.name, $0.id) < ($1.roomName ?? "", $1.name, $1.id)
        }
    }

    private func broadcast() {
        let update = Update(state: state, lights: sortedLights)
        for continuation in updateContinuations.values {
            continuation.yield(update)
        }
    }

    // MARK: Lifecycle

    /// Connects, subscribes, and loads the device list. Keeps reconnecting until `stop()`.
    public func start() async throws {
        shouldReconnect = true
        try await connectOnce()
    }

    public func stop() async {
        shouldReconnect = false
        reconnectTask?.cancel()
        reconnectTask = nil
        eventLoop?.cancel()
        eventLoop = nil
        if let session {
            await session.disconnect()
        }
        session = nil
        state = .disconnected(reason: nil)
        broadcast()
    }

    private func connectOnce() async throws {
        state = .connecting
        broadcast()

        let session = MQTTSession(configuration: configuration)
        self.session = session
        do {
            try await session.connect(subscribingTo: NHCTopic.subscriptions)
        } catch {
            self.session = nil
            state = .disconnected(reason: String(describing: error))
            broadcast()
            scheduleReconnect()
            throw error
        }

        state = .connected
        reconnectDelay = 1
        broadcast()

        let stream = await session.messages
        eventLoop = Task { [weak self] in
            for await message in stream {
                await self?.handle(message)
            }
            await self?.handleConnectionDropped()
        }

        try await requestDeviceList(session: session)
    }

    private func handleConnectionDropped() {
        guard state == .connected || state == .connecting else { return }
        session = nil
        state = .disconnected(reason: "connection lost")
        listContinuation?.resume(throwing: MQTTSessionError.disconnected)
        listContinuation = nil
        broadcast()
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard shouldReconnect, reconnectTask == nil else { return }
        let delay = reconnectDelay
        reconnectDelay = min(reconnectDelay * 2, 60)
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            await self.clearReconnectTask()
            try? await self.connectOnce()
        }
    }

    private func clearReconnectTask() {
        reconnectTask = nil
    }

    /// Publishes `devices.list` and waits until the response has been applied.
    private func requestDeviceList(session: MQTTSession, timeout: TimeInterval = 10) async throws {
        do {
            try await withTimeout(seconds: timeout) {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    Task {
                        await self.registerListContinuation(continuation)
                        do {
                            try await session.publishJSON(NHCListCommand(), to: NHCTopic.devicesCmd)
                        } catch {
                            await self.failListRequest(with: error)
                        }
                    }
                }
            }
        } catch {
            // Resume any still-pending continuation so it can't leak on timeout.
            failListRequest(with: error)
            throw error
        }
    }

    private func registerListContinuation(_ continuation: CheckedContinuation<Void, Error>) {
        listContinuation?.resume(throwing: MQTTSessionError.disconnected)
        listContinuation = continuation
    }

    private func failListRequest(with error: Error) {
        listContinuation?.resume(throwing: error)
        listContinuation = nil
    }

    // MARK: Control

    /// Turns a light on or off. Fire-and-forget; confirmation arrives as a status event.
    public func setLight(_ id: String, on: Bool) async throws {
        guard let light = lights[id] else { return }
        try await control(uuid: id, properties: light.setStatusProperties(on: on))
    }

    /// Sets a dimmer's brightness (also switches it on for non-zero levels).
    public func setBrightness(_ id: String, level: Int) async throws {
        guard let light = lights[id], light.kind.isDimmable else { return }
        try await control(uuid: id, properties: light.setBrightnessProperties(level))
    }

    /// Switches every known light off with a single command.
    public func allLightsOff() async throws {
        guard let session else { throw MQTTSessionError.disconnected }
        let devices = lights.values.filter(\.isOn).map {
            NHCControlCommand.Device(uuid: $0.id, properties: $0.setStatusProperties(on: false))
        }
        guard !devices.isEmpty else { return }
        try await session.publishJSON(NHCControlCommand(devices: devices), to: NHCTopic.devicesCmd)
    }

    private func control(uuid: String, properties: NHCPropertyList) async throws {
        guard let session else { throw MQTTSessionError.disconnected }
        let command = NHCControlCommand(devices: [.init(uuid: uuid, properties: properties)])
        try await session.publishJSON(command, to: NHCTopic.devicesCmd)
    }

    // MARK: Inbound

    private func handle(_ message: MQTTSession.InboundMessage) {
        switch message.topic {
        case NHCTopic.devicesRsp, NHCTopic.devicesEvt:
            guard let decoded = try? NHCCoding.decode(NHCDevicesMessage.self, from: message.payload) else { return }
            apply(decoded)
        case NHCTopic.devicesErr:
            // Command errors are logged but don't change state; the UI reconciles
            // against status events (or their absence).
            break
        default:
            break
        }
    }

    private func apply(_ message: NHCDevicesMessage) {
        var changed = false
        switch message.method {
        case NHCMethod.devicesList.rawValue:
            var next: [String: NHCLight] = [:]
            for device in message.devices {
                if var light = NHCLight(message: device) {
                    // Preserve nothing across list reloads: the list is authoritative.
                    light.isOnline = device.isOnline
                    next[light.id] = light
                }
            }
            changed = next != lights
            lights = next
            listContinuation?.resume()
            listContinuation = nil
        case NHCMethod.devicesStatus.rawValue, NHCMethod.devicesChanged.rawValue:
            for device in message.devices {
                guard var light = lights[device.uuid] else { continue }
                if let properties = device.properties,
                   light.apply(properties: properties, online: device.online) {
                    lights[device.uuid] = light
                    changed = true
                }
            }
        case NHCMethod.devicesAdded.rawValue:
            for device in message.devices {
                if let light = NHCLight(message: device) {
                    lights[light.id] = light
                    changed = true
                }
            }
        case NHCMethod.devicesRemoved.rawValue:
            for device in message.devices where lights[device.uuid] != nil {
                lights[device.uuid] = nil
                changed = true
            }
        default:
            break
        }
        if changed { broadcast() }
    }
}

// MARK: - One-shot command (widgets / intents)

/// Short-lived connect → command → confirm → disconnect helper for widget intents.
public enum NHCQuickCommand {
    public struct Result: Sendable {
        public let confirmed: Bool
        public let lights: [NHCLight]
    }

    /// Toggles/sets lights and waits briefly for the confirming status event.
    /// `changes` maps device uuid → desired properties.
    public static func run(
        configuration: MQTTSession.Configuration,
        changes: [(uuid: String, properties: NHCPropertyList)],
        knownLights: [NHCLight],
        confirmationTimeout: TimeInterval = 5
    ) async throws -> Result {
        let session = MQTTSession(configuration: configuration)
        try await session.connect(subscribingTo: [NHCTopic.devicesEvt])
        defer { Task { await session.disconnect() } }

        let command = NHCControlCommand(devices: changes.map {
            .init(uuid: $0.uuid, properties: $0.properties)
        })
        try await session.publishJSON(command, to: NHCTopic.devicesCmd)

        let lightsByID = Dictionary(uniqueKeysWithValues: knownLights.map { ($0.id, $0) })
        let pending = Set(changes.map(\.uuid))

        // The @Sendable timeout closure works on its own copy and returns the
        // final state, so no captured variable is mutated concurrently.
        let stream = await session.messages
        let outcome: (lights: [String: NHCLight], confirmed: Bool) = await withTimeoutOrDefault(
            seconds: confirmationTimeout,
            default: (lightsByID, false)
        ) {
            var localLights = lightsByID
            var remaining = pending
            for await message in stream where message.topic == NHCTopic.devicesEvt {
                guard let decoded = try? NHCCoding.decode(NHCDevicesMessage.self, from: message.payload),
                      decoded.method == NHCMethod.devicesStatus.rawValue else { continue }
                for device in decoded.devices {
                    if var light = localLights[device.uuid], let properties = device.properties {
                        light.apply(properties: properties, online: device.online)
                        localLights[device.uuid] = light
                    }
                    remaining.remove(device.uuid)
                }
                if remaining.isEmpty { return (localLights, true) }
            }
            return (localLights, false)
        }

        return Result(confirmed: outcome.confirmed, lights: Array(outcome.lights.values))
    }
}

/// Like `withTimeout`, but resolves to a default value instead of throwing.
public func withTimeoutOrDefault<T: Sendable>(
    seconds: TimeInterval,
    default defaultValue: T,
    operation: @escaping @Sendable () async -> T
) async -> T {
    await withTaskGroup(of: T.self) { group in
        group.addTask { await operation() }
        group.addTask {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            return defaultValue
        }
        let result = await group.next() ?? defaultValue
        group.cancelAll()
        return result
    }
}
#endif
