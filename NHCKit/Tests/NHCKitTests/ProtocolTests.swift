import XCTest
@testable import NHCKit

/// Fixtures taken from the official "Hobby API – Technical documentation" examples.
final class ProtocolTests: XCTestCase {

    // MARK: devices.list

    let devicesListFixture = """
    {
      "Method": "devices.list",
      "Params": [{
        "Devices": [{
          "Properties": [{ "Brightness": "100" }, { "Status": "Off" }, { "Aligned": "True" }],
          "Name": "Dimmable lamp",
          "Technology": "nikohomecontrol",
          "Uuid": "21a967a1-676d-487b-b8d4-9736ef16d450",
          "Identifier": "a4fafca1-bde4-4ad7-94f9-292c60c26bf7",
          "PropertyDefinitions": [
            { "Brightness": { "Description": "Range(0.00,100.00,1.00)", "HasStatus": "true", "CanControl": "true" } },
            { "Status": { "Description": "Choice(On,Off)", "HasStatus": "true", "CanControl": "true" } },
            { "Aligned": { "Description": "Boolean", "HasStatus": "true", "CanControl": "false" } }
          ],
          "Online": "True",
          "Model": "dimmer",
          "Traits": [],
          "Type": "action",
          "Parameters": [
            { "LocationId": "7f62f934-83d3-4c66-b4bd-df7065cb1c6a" },
            { "LocationName": "Demo" },
            { "LocationIcon": "general" }
          ]
        }, {
          "Properties": [{ "Status": "On" }],
          "Name": "Ceiling",
          "Technology": "nikohomecontrol",
          "Uuid": "aaaa1111-0000-0000-0000-000000000001",
          "Identifier": "bbbb1111-0000-0000-0000-000000000001",
          "Online": "True",
          "Model": "light",
          "Traits": [],
          "Type": "action",
          "Parameters": [
            { "LocationId": "room-1" },
            { "LocationName": "Kitchen" }
          ]
        }, {
          "Name": "Thermostat",
          "Uuid": "cccc1111-0000-0000-0000-000000000001",
          "Online": "True",
          "Model": "thermostat",
          "Type": "action"
        }]
      }]
    }
    """

    func testDecodeDevicesList() throws {
        let message = try NHCCoding.decode(NHCDevicesMessage.self, from: Data(devicesListFixture.utf8))
        XCTAssertEqual(message.method, "devices.list")
        XCTAssertEqual(message.devices.count, 3)

        let dimmer = message.devices[0]
        XCTAssertEqual(dimmer.uuid, "21a967a1-676d-487b-b8d4-9736ef16d450")
        XCTAssertEqual(dimmer.name, "Dimmable lamp")
        XCTAssertEqual(dimmer.model, "dimmer")
        XCTAssertEqual(dimmer.properties?["Brightness"], "100")
        XCTAssertEqual(dimmer.properties?["Status"], "Off")
        XCTAssertEqual(dimmer.parameters?["LocationName"], "Demo")
        XCTAssertTrue(dimmer.isOnline)
    }

    func testLightsFromDevicesList() throws {
        let message = try NHCCoding.decode(NHCDevicesMessage.self, from: Data(devicesListFixture.utf8))
        let lights = message.devices.compactMap(NHCLight.init(message:))
        // The thermostat is not a light.
        XCTAssertEqual(lights.count, 2)

        let dimmer = try XCTUnwrap(lights.first { $0.kind == .dimmer })
        XCTAssertEqual(dimmer.name, "Dimmable lamp")
        XCTAssertFalse(dimmer.isOn)
        XCTAssertEqual(dimmer.brightness, 100)
        XCTAssertEqual(dimmer.roomName, "Demo")

        let relay = try XCTUnwrap(lights.first { $0.kind == .light })
        XCTAssertEqual(relay.name, "Ceiling")
        XCTAssertTrue(relay.isOn)
        XCTAssertNil(relay.brightness)
        XCTAssertEqual(relay.roomName, "Kitchen")
    }

    // MARK: devices.control encoding

    func testEncodeControlCommandMatchesDocumentedShape() throws {
        let command = NHCControlCommand(
            uuid: "21a967a1-676d-487b-b8d4-9736ef16d450",
            properties: ["Brightness": "100", "Status": "On"]
        )
        let data = try NHCCoding.encode(command)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(json["Method"] as? String, "devices.control")
        let params = try XCTUnwrap(json["Params"] as? [[String: Any]])
        XCTAssertEqual(params.count, 1)
        let devices = try XCTUnwrap(params[0]["Devices"] as? [[String: Any]])
        XCTAssertEqual(devices[0]["Uuid"] as? String, "21a967a1-676d-487b-b8d4-9736ef16d450")

        // Properties must be an array of single-key objects, per the spec.
        let properties = try XCTUnwrap(devices[0]["Properties"] as? [[String: String]])
        XCTAssertEqual(properties, [["Brightness": "100"], ["Status": "On"]])
    }

    // MARK: devices.status events

    func testApplyStatusEvent() throws {
        let event = """
        {
          "Method": "devices.status",
          "Params": [{
            "Devices": [{
              "Properties": [{ "Brightness": "40" }, { "Status": "On" }],
              "Uuid": "21a967a1-676d-487b-b8d4-9736ef16d450"
            }]
          }]
        }
        """
        var light = NHCLight(id: "21a967a1-676d-487b-b8d4-9736ef16d450", name: "Dimmable lamp",
                             kind: .dimmer, isOn: false, brightness: 100)
        let message = try NHCCoding.decode(NHCDevicesMessage.self, from: Data(event.utf8))
        XCTAssertEqual(message.method, "devices.status")
        let device = try XCTUnwrap(message.devices.first)
        XCTAssertTrue(light.apply(properties: try XCTUnwrap(device.properties), online: device.online))
        XCTAssertTrue(light.isOn)
        XCTAssertEqual(light.brightness, 40)

        // Re-applying the same event is a no-op.
        XCTAssertFalse(light.apply(properties: try XCTUnwrap(device.properties)))
    }

    func testDecodeErrorMessage() throws {
        let fixture = """
        {
          "ErrMessage": "Failed to set property 'Status' to '100' for device '21a967a1'",
          "ErrCode": "INTERNAL_ERROR",
          "Method": "devices.control"
        }
        """
        let error = try NHCCoding.decode(NHCErrorMessage.self, from: Data(fixture.utf8))
        XCTAssertEqual(error.errCode, "INTERNAL_ERROR")
        XCTAssertEqual(error.method, "devices.control")
    }

    // MARK: Control payload helpers

    func testBrightnessZeroTurnsOff() {
        let dimmer = NHCLight(id: "d", name: "D", kind: .dimmer)
        XCTAssertEqual(dimmer.setBrightnessProperties(0)["Status"], "Off")
        XCTAssertEqual(dimmer.setBrightnessProperties(55)["Status"], "On")
        XCTAssertEqual(dimmer.setBrightnessProperties(150)["Brightness"], "100")
        XCTAssertEqual(dimmer.setBrightnessProperties(-5)["Brightness"], "0")
    }

    // MARK: JWT

    func testJWTExpiryParsing() throws {
        // header {"alg":"HS256"} . payload {"exp":1893456000,"iat":1861920000} . fake sig
        let header = base64URL(#"{"alg":"HS256","typ":"JWT"}"#)
        let payload = base64URL(#"{"exp":1893456000,"iat":1861920000}"#)
        let token = "\(header).\(payload).c2ln"
        let expiry = try XCTUnwrap(JWT.expiry(of: token))
        XCTAssertEqual(expiry.timeIntervalSince1970, 1_893_456_000)
        XCTAssertNil(JWT.expiry(of: "not-a-token"))
    }

    private func base64URL(_ string: String) -> String {
        Data(string.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
