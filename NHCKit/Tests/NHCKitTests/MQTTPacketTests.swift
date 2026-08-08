import XCTest
@testable import NHCKit

final class MQTTPacketTests: XCTestCase {

    func testConnectEncoding() {
        let packet = MQTTPacket.connect(
            clientID: "abc", username: "hobby", password: "jwt", keepAlive: 60, cleanSession: true
        )
        let data = [UInt8](packet.encoded())
        XCTAssertEqual(data[0], 0x10)
        // variable header: "MQTT" string(6) + level(1) + flags(1) + keepalive(2) = 10
        // payload: 2+3 + 2+5 + 2+3 = 17 → remaining length 27
        XCTAssertEqual(data[1], 27)
        XCTAssertEqual(data.count, 29)
        // protocol name
        XCTAssertEqual(Array(data[2...7]), [0x00, 0x04, 0x4D, 0x51, 0x54, 0x54])
        XCTAssertEqual(data[8], 4) // protocol level
        XCTAssertEqual(data[9], 0b1100_0010) // username + password + clean session
        XCTAssertEqual(Array(data[10...11]), [0, 60])
    }

    func testPublishRoundtripQoS0() throws {
        let payload = Data(#"{"Method":"devices.list"}"#.utf8)
        let packet = MQTTPacket.publish(
            topic: "hobby/control/devices/cmd", payload: payload,
            packetID: nil, qos: 0, retain: false, dup: false
        )
        let (decoded, consumed) = try XCTUnwrap(MQTTPacket.decode(from: packet.encoded()))
        XCTAssertEqual(consumed, packet.encoded().count)
        guard case let .publish(topic, decodedPayload, packetID, qos, retain, dup) = decoded else {
            return XCTFail("expected publish")
        }
        XCTAssertEqual(topic, "hobby/control/devices/cmd")
        XCTAssertEqual(decodedPayload, payload)
        XCTAssertNil(packetID)
        XCTAssertEqual(qos, 0)
        XCTAssertFalse(retain)
        XCTAssertFalse(dup)
    }

    func testPublishQoS1CarriesPacketID() throws {
        let packet = MQTTPacket.publish(
            topic: "t", payload: Data([1, 2, 3]), packetID: 42, qos: 1, retain: false, dup: false
        )
        let (decoded, _) = try XCTUnwrap(MQTTPacket.decode(from: packet.encoded()))
        guard case let .publish(_, payload, packetID, qos, _, _) = decoded else {
            return XCTFail("expected publish")
        }
        XCTAssertEqual(packetID, 42)
        XCTAssertEqual(qos, 1)
        XCTAssertEqual(payload, Data([1, 2, 3]))
    }

    func testSubscribeSubackRoundtrip() throws {
        let subscribe = MQTTPacket.subscribe(packetID: 7, topics: [
            ("hobby/control/devices/rsp", 0),
            ("hobby/control/devices/evt", 0),
        ])
        let encoded = [UInt8](subscribe.encoded())
        XCTAssertEqual(encoded[0], 0x82) // SUBSCRIBE with required flags

        let suback = MQTTPacket.suback(packetID: 7, returnCodes: [0, 0])
        let (decoded, _) = try XCTUnwrap(MQTTPacket.decode(from: suback.encoded()))
        guard case let .suback(packetID, codes) = decoded else { return XCTFail("expected suback") }
        XCTAssertEqual(packetID, 7)
        XCTAssertEqual(codes, [0, 0])
    }

    func testConnackDecoding() throws {
        let ok = Data([0x20, 0x02, 0x00, 0x00])
        let (packet, consumed) = try XCTUnwrap(MQTTPacket.decode(from: ok))
        XCTAssertEqual(consumed, 4)
        guard case let .connack(sessionPresent, code) = packet else { return XCTFail() }
        XCTAssertFalse(sessionPresent)
        XCTAssertEqual(code, 0)

        let refused = Data([0x20, 0x02, 0x00, 0x05])
        let (refusedPacket, _) = try XCTUnwrap(MQTTPacket.decode(from: refused))
        guard case let .connack(_, refusedCode) = refusedPacket else { return XCTFail() }
        XCTAssertEqual(refusedCode, 5) // not authorized
    }

    func testPartialPacketNeedsMoreData() throws {
        let full = MQTTPacket.publish(
            topic: "hobby/control/devices/evt",
            payload: Data(repeating: 0x41, count: 300),
            packetID: nil, qos: 0, retain: false, dup: false
        ).encoded()
        // Every strict prefix must decode to nil (need more data), never throw.
        for cut in [1, 2, 5, full.count - 1] {
            XCTAssertNil(try MQTTPacket.decode(from: full.prefix(cut)))
        }
        XCTAssertNotNil(try MQTTPacket.decode(from: full))
    }

    func testTwoPacketsInOneBuffer() throws {
        var buffer = MQTTPacket.pingresp.encoded()
        buffer.append(MQTTPacket.puback(packetID: 9).encoded())

        let (first, consumed) = try XCTUnwrap(MQTTPacket.decode(from: buffer))
        XCTAssertEqual(first, .pingresp)
        buffer.removeFirst(consumed)
        let (second, _) = try XCTUnwrap(MQTTPacket.decode(from: buffer))
        XCTAssertEqual(second, .puback(packetID: 9))
    }

    func testRemainingLengthEncoding() {
        XCTAssertEqual([UInt8](MQTTPacket.encodeRemainingLength(0)), [0x00])
        XCTAssertEqual([UInt8](MQTTPacket.encodeRemainingLength(127)), [0x7F])
        XCTAssertEqual([UInt8](MQTTPacket.encodeRemainingLength(128)), [0x80, 0x01])
        XCTAssertEqual([UInt8](MQTTPacket.encodeRemainingLength(16_383)), [0xFF, 0x7F])
        XCTAssertEqual([UInt8](MQTTPacket.encodeRemainingLength(16_384)), [0x80, 0x80, 0x01])
    }

    func testUnsupportedPacketTypeThrows() {
        // 0x60 = PUBREL (QoS 2), which we deliberately don't support.
        XCTAssertThrowsError(try MQTTPacket.decode(from: Data([0x62, 0x02, 0x00, 0x01])))
    }
}
