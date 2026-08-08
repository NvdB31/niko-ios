import Foundation

/// Minimal MQTT 3.1.1 packet layer — just what the Hobby API needs:
/// CONNECT/CONNACK, SUBSCRIBE/SUBACK, PUBLISH (QoS 0/1) + PUBACK,
/// PINGREQ/PINGRESP, DISCONNECT. Pure Swift, platform-independent.
public enum MQTTPacket: Equatable, Sendable {
    case connect(clientID: String, username: String, password: String, keepAlive: UInt16, cleanSession: Bool)
    case connack(sessionPresent: Bool, returnCode: UInt8)
    case publish(topic: String, payload: Data, packetID: UInt16?, qos: UInt8, retain: Bool, dup: Bool)
    case puback(packetID: UInt16)
    case subscribe(packetID: UInt16, topics: [(topic: String, qos: UInt8)])
    case suback(packetID: UInt16, returnCodes: [UInt8])
    case pingreq
    case pingresp
    case disconnect

    public static func == (lhs: MQTTPacket, rhs: MQTTPacket) -> Bool {
        lhs.encoded() == rhs.encoded()
    }
}

public enum MQTTPacketError: Error, Equatable {
    case malformed(String)
    case unsupportedPacketType(UInt8)
}

// MARK: - Encoding

extension MQTTPacket {
    public func encoded() -> Data {
        switch self {
        case let .connect(clientID, username, password, keepAlive, cleanSession):
            var variable = Data()
            variable.appendMQTTString("MQTT")
            variable.append(4) // protocol level 3.1.1
            var flags: UInt8 = 0
            flags |= 0b1000_0000 // username
            flags |= 0b0100_0000 // password
            if cleanSession { flags |= 0b0000_0010 }
            variable.append(flags)
            variable.appendUInt16(keepAlive)
            variable.appendMQTTString(clientID)
            variable.appendMQTTString(username)
            variable.appendMQTTString(password)
            return frame(type: 0x10, body: variable)

        case let .connack(sessionPresent, returnCode):
            return frame(type: 0x20, body: Data([sessionPresent ? 1 : 0, returnCode]))

        case let .publish(topic, payload, packetID, qos, retain, dup):
            var header: UInt8 = 0x30
            if dup { header |= 0b0000_1000 }
            header |= (qos & 0b11) << 1
            if retain { header |= 0b0000_0001 }
            var body = Data()
            body.appendMQTTString(topic)
            if qos > 0 {
                body.appendUInt16(packetID ?? 0)
            }
            body.append(payload)
            return frame(type: header, body: body)

        case let .puback(packetID):
            var body = Data()
            body.appendUInt16(packetID)
            return frame(type: 0x40, body: body)

        case let .subscribe(packetID, topics):
            var body = Data()
            body.appendUInt16(packetID)
            for entry in topics {
                body.appendMQTTString(entry.topic)
                body.append(entry.qos)
            }
            return frame(type: 0x82, body: body) // fixed-header flags 0b0010 are mandatory

        case let .suback(packetID, returnCodes):
            var body = Data()
            body.appendUInt16(packetID)
            body.append(contentsOf: returnCodes)
            return frame(type: 0x90, body: body)

        case .pingreq:
            return Data([0xC0, 0x00])
        case .pingresp:
            return Data([0xD0, 0x00])
        case .disconnect:
            return Data([0xE0, 0x00])
        }
    }

    private func frame(type: UInt8, body: Data) -> Data {
        var data = Data([type])
        data.append(Self.encodeRemainingLength(body.count))
        data.append(body)
        return data
    }

    static func encodeRemainingLength(_ length: Int) -> Data {
        var value = length
        var data = Data()
        repeat {
            var byte = UInt8(value % 128)
            value /= 128
            if value > 0 { byte |= 0x80 }
            data.append(byte)
        } while value > 0
        return data
    }
}

// MARK: - Decoding

extension MQTTPacket {
    /// Attempts to decode one packet from the front of `buffer`.
    /// Returns the packet and the number of consumed bytes, or nil when more data is needed.
    public static func decode(from buffer: Data) throws -> (packet: MQTTPacket, consumed: Int)? {
        guard buffer.count >= 2 else { return nil }
        let bytes = [UInt8](buffer)
        let header = bytes[0]

        // Remaining length: variable-length int, max 4 bytes.
        var remainingLength = 0
        var multiplier = 1
        var index = 1
        while true {
            guard index < bytes.count else { return nil }
            let byte = bytes[index]
            remainingLength += Int(byte & 0x7F) * multiplier
            index += 1
            if byte & 0x80 == 0 { break }
            multiplier *= 128
            guard multiplier <= 128 * 128 * 128 else {
                throw MQTTPacketError.malformed("remaining length overflow")
            }
        }
        let total = index + remainingLength
        guard bytes.count >= total else { return nil }
        let body = Data(bytes[index..<total])

        let packet: MQTTPacket
        switch header >> 4 {
        case 2: // CONNACK
            guard body.count >= 2 else { throw MQTTPacketError.malformed("CONNACK too short") }
            packet = .connack(sessionPresent: body[body.startIndex] & 1 == 1,
                              returnCode: body[body.startIndex + 1])
        case 3: // PUBLISH
            let qos = (header >> 1) & 0b11
            var reader = MQTTReader(body)
            let topic = try reader.readMQTTString()
            var packetID: UInt16?
            if qos > 0 { packetID = try reader.readUInt16() }
            packet = .publish(topic: topic,
                              payload: reader.remaining,
                              packetID: packetID,
                              qos: qos,
                              retain: header & 1 == 1,
                              dup: header & 0b1000 != 0)
        case 4: // PUBACK
            var reader = MQTTReader(body)
            packet = .puback(packetID: try reader.readUInt16())
        case 9: // SUBACK
            var reader = MQTTReader(body)
            let id = try reader.readUInt16()
            packet = .suback(packetID: id, returnCodes: [UInt8](reader.remaining))
        case 12:
            packet = .pingreq
        case 13:
            packet = .pingresp
        case 14:
            packet = .disconnect
        default:
            throw MQTTPacketError.unsupportedPacketType(header >> 4)
        }
        return (packet, total)
    }
}

// MARK: - Byte helpers

struct MQTTReader {
    private let data: [UInt8]
    private var offset = 0

    init(_ data: Data) { self.data = [UInt8](data) }

    var remaining: Data { Data(data[offset...]) }

    mutating func readUInt16() throws -> UInt16 {
        guard offset + 2 <= data.count else { throw MQTTPacketError.malformed("truncated uint16") }
        defer { offset += 2 }
        return UInt16(data[offset]) << 8 | UInt16(data[offset + 1])
    }

    mutating func readMQTTString() throws -> String {
        let length = Int(try readUInt16())
        guard offset + length <= data.count else { throw MQTTPacketError.malformed("truncated string") }
        defer { offset += length }
        guard let string = String(bytes: data[offset..<offset + length], encoding: .utf8) else {
            throw MQTTPacketError.malformed("invalid utf8")
        }
        return string
    }
}

extension Data {
    mutating func appendUInt16(_ value: UInt16) {
        append(UInt8(value >> 8))
        append(UInt8(value & 0xFF))
    }

    mutating func appendMQTTString(_ string: String) {
        let utf8 = Data(string.utf8)
        appendUInt16(UInt16(utf8.count))
        append(utf8)
    }
}
