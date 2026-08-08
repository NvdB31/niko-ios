#if canImport(Network)
import Foundation
import Network
import CryptoKit

public enum MQTTSessionError: Error {
    case connectionFailed(String)
    case connectionRefused(UInt8) // CONNACK return code (4 = bad credentials, 5 = not authorized)
    case subscribeFailed
    case disconnected
    case timeout
}

/// How to validate the controller's TLS certificate. The Hobby API broker uses a
/// Niko-issued certificate that is not trusted by the iOS system store.
public enum MQTTTLSValidation: Sendable, Equatable {
    /// Standard system trust evaluation (will fail against a stock controller).
    case system
    /// Trust-on-first-use: accept any certificate, report its SHA-256 fingerprint.
    case acceptAny
    /// Require the leaf certificate's SHA-256 fingerprint to match (TOFU pin).
    case pinned(sha256: String)
}

/// A single MQTT 3.1.1 connection to the Connected Controller / Smart Hub.
///
/// Designed for two usage styles:
/// - the app keeps one session alive with keep-alive pings and reconnect handled
///   by `NHCControllerSession` above it;
/// - a widget intent opens a session, publishes, awaits one status event, disconnects.
public actor MQTTSession {
    public struct Configuration: Sendable {
        public var host: String
        public var port: UInt16
        public var username: String
        public var password: String
        public var clientID: String
        public var keepAlive: UInt16
        public var tlsValidation: MQTTTLSValidation

        public init(
            host: String,
            port: UInt16 = 8884,
            username: String = "hobby",
            password: String,
            clientID: String = "nikolights-\(UUID().uuidString.prefix(8))",
            keepAlive: UInt16 = 60,
            tlsValidation: MQTTTLSValidation = .acceptAny
        ) {
            self.host = host
            self.port = port
            self.username = username
            self.password = password
            self.clientID = clientID
            self.keepAlive = keepAlive
            self.tlsValidation = tlsValidation
        }
    }

    public struct InboundMessage: Sendable {
        public let topic: String
        public let payload: Data
    }

    private let configuration: Configuration
    private var connection: NWConnection?
    private var receiveBuffer = Data()
    private var nextPacketID: UInt16 = 1
    private var pingTask: Task<Void, Never>?

    private var messageContinuation: AsyncStream<InboundMessage>.Continuation?
    /// Stream of inbound PUBLISH messages. Finishes when the connection drops.
    public private(set) var messages: AsyncStream<InboundMessage>!

    private var connackContinuation: CheckedContinuation<UInt8, Error>?
    private var subackContinuations: [UInt16: CheckedContinuation<Void, Error>] = [:]

    /// SHA-256 fingerprint of the server's leaf certificate, observed during the handshake.
    public private(set) var observedFingerprint: String?

    public init(configuration: Configuration) {
        self.configuration = configuration
        self.messages = AsyncStream { continuation in
            self.messageContinuation = continuation
        }
    }

    // MARK: Connect / disconnect

    /// Opens TCP+TLS, sends CONNECT, waits for CONNACK, subscribes to the given topics.
    public func connect(subscribingTo topics: [String], timeout: TimeInterval = 10) async throws {
        let connection = NWConnection(
            host: .init(configuration.host),
            port: .init(rawValue: configuration.port)!,
            using: Self.parameters(validation: configuration.tlsValidation) { [weak self] fingerprint in
                Task { await self?.setObservedFingerprint(fingerprint) }
            }
        )
        self.connection = connection

        try await withTimeout(seconds: timeout) {
            try await self.waitReady(connection)
            self.startReceiving(on: connection)

            try await self.send(.connect(
                clientID: self.configuration.clientID,
                username: self.configuration.username,
                password: self.configuration.password,
                keepAlive: self.configuration.keepAlive,
                cleanSession: true
            ))

            let returnCode = try await withCheckedThrowingContinuation { continuation in
                self.connackContinuation = continuation
            }
            guard returnCode == 0 else { throw MQTTSessionError.connectionRefused(returnCode) }

            if !topics.isEmpty {
                let id = self.claimPacketID()
                try await self.send(.subscribe(packetID: id, topics: topics.map { ($0, 0) }))
                try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
                    self.subackContinuations[id] = c
                }
            }
        }

        startKeepAlive()
    }

    public func disconnect() async {
        pingTask?.cancel()
        pingTask = nil
        if connection != nil {
            try? await send(.disconnect)
        }
        teardown(error: nil)
    }

    // MARK: Publish

    /// Publishes with QoS 0 (fire-and-forget, matching the Hobby API's command semantics).
    public func publish(topic: String, payload: Data) async throws {
        try await send(.publish(topic: topic, payload: payload, packetID: nil, qos: 0, retain: false, dup: false))
    }

    public func publishJSON<T: Encodable>(_ value: T, to topic: String) async throws {
        try await publish(topic: topic, payload: try NHCCoding.encode(value))
    }

    // MARK: - Internals

    private func setObservedFingerprint(_ fingerprint: String) {
        observedFingerprint = fingerprint
    }

    private func claimPacketID() -> UInt16 {
        defer { nextPacketID = nextPacketID == .max ? 1 : nextPacketID + 1 }
        return nextPacketID
    }

    private func waitReady(_ connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            var resumed = false
            connection.stateUpdateHandler = { state in
                guard !resumed else { return }
                switch state {
                case .ready:
                    resumed = true
                    continuation.resume()
                case let .failed(error):
                    resumed = true
                    continuation.resume(throwing: MQTTSessionError.connectionFailed(error.localizedDescription))
                case .cancelled:
                    resumed = true
                    continuation.resume(throwing: MQTTSessionError.disconnected)
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .userInitiated))
        }
        // After the handshake, route subsequent failures through teardown.
        connection.stateUpdateHandler = { [weak self] state in
            if case .failed = state {
                Task { await self?.teardown(error: MQTTSessionError.disconnected) }
            }
        }
    }

    private func send(_ packet: MQTTPacket) async throws {
        guard let connection else { throw MQTTSessionError.disconnected }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: packet.encoded(), completion: .contentProcessed { error in
                if let error {
                    continuation.resume(throwing: MQTTSessionError.connectionFailed(error.localizedDescription))
                } else {
                    continuation.resume()
                }
            })
        }
    }

    private func startReceiving(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, isComplete, error in
            Task {
                guard let self else { return }
                if let data { await self.ingest(data) }
                if error != nil || isComplete {
                    await self.teardown(error: MQTTSessionError.disconnected)
                } else {
                    await self.startReceivingIfConnected()
                }
            }
        }
    }

    private func startReceivingIfConnected() {
        if let connection { startReceiving(on: connection) }
    }

    private func ingest(_ data: Data) {
        receiveBuffer.append(data)
        while true {
            do {
                guard let (packet, consumed) = try MQTTPacket.decode(from: receiveBuffer) else { break }
                receiveBuffer.removeFirst(consumed)
                handle(packet)
            } catch {
                teardown(error: error)
                break
            }
        }
    }

    private func handle(_ packet: MQTTPacket) {
        switch packet {
        case let .connack(_, returnCode):
            connackContinuation?.resume(returning: returnCode)
            connackContinuation = nil
        case let .suback(packetID, returnCodes):
            if let continuation = subackContinuations.removeValue(forKey: packetID) {
                if returnCodes.contains(0x80) {
                    continuation.resume(throwing: MQTTSessionError.subscribeFailed)
                } else {
                    continuation.resume()
                }
            }
        case let .publish(topic, payload, packetID, qos, _, _):
            if qos > 0, let packetID {
                Task { try? await self.send(.puback(packetID: packetID)) }
            }
            messageContinuation?.yield(InboundMessage(topic: topic, payload: payload))
        case .pingresp, .pingreq, .puback, .connect, .subscribe, .disconnect:
            break
        }
    }

    private func startKeepAlive() {
        guard configuration.keepAlive > 0 else { return }
        let interval = TimeInterval(configuration.keepAlive) / 2
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
                guard !Task.isCancelled else { return }
                try? await self?.send(.pingreq)
            }
        }
    }

    private func teardown(error: Error?) {
        pingTask?.cancel()
        pingTask = nil
        connection?.cancel()
        connection = nil
        receiveBuffer.removeAll()
        if let error {
            connackContinuation?.resume(throwing: error)
            connackContinuation = nil
            for continuation in subackContinuations.values {
                continuation.resume(throwing: error)
            }
            subackContinuations.removeAll()
        }
        messageContinuation?.finish()
    }

    // MARK: TLS

    private static func parameters(
        validation: MQTTTLSValidation,
        onFingerprint: @escaping @Sendable (String) -> Void
    ) -> NWParameters {
        let tls = NWProtocolTLS.Options()

        if validation != .system {
            sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trustRef, complete in
                let trust = sec_trust_copy_ref(trustRef).takeRetainedValue()
                var fingerprint: String?
                if let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first {
                    let der = SecCertificateCopyData(leaf) as Data
                    fingerprint = SHA256.hash(data: der)
                        .map { String(format: "%02x", $0) }
                        .joined()
                }
                if let fingerprint { onFingerprint(fingerprint) }

                switch validation {
                case .system:
                    complete(false) // unreachable; system path doesn't install a verify block
                case .acceptAny:
                    complete(true)
                case let .pinned(expected):
                    complete(fingerprint?.lowercased() == expected.lowercased())
                }
            }, .global(qos: .userInitiated))
        }

        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = 10
        tcp.noDelay = true
        return NWParameters(tls: tls, tcp: tcp)
    }
}

/// Runs `operation` with a wall-clock timeout.
func withTimeout<T: Sendable>(seconds: TimeInterval, operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw MQTTSessionError.timeout
        }
        guard let result = try await group.next() else { throw MQTTSessionError.timeout }
        group.cancelAll()
        return result
    }
}
#endif
