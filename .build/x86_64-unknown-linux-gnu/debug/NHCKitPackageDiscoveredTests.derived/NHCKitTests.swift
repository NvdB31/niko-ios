import XCTest
@testable import NHCKitTests

fileprivate extension MQTTPacketTests {
    @available(*, deprecated, message: "Not actually deprecated. Marked as deprecated to allow inclusion of deprecated tests (which test deprecated functionality) without warnings")
    static nonisolated(unsafe) let __allTests__MQTTPacketTests = [
        ("testConnackDecoding", testConnackDecoding),
        ("testConnectEncoding", testConnectEncoding),
        ("testPartialPacketNeedsMoreData", testPartialPacketNeedsMoreData),
        ("testPublishQoS1CarriesPacketID", testPublishQoS1CarriesPacketID),
        ("testPublishRoundtripQoS0", testPublishRoundtripQoS0),
        ("testRemainingLengthEncoding", testRemainingLengthEncoding),
        ("testSubscribeSubackRoundtrip", testSubscribeSubackRoundtrip),
        ("testTwoPacketsInOneBuffer", testTwoPacketsInOneBuffer),
        ("testUnsupportedPacketTypeThrows", testUnsupportedPacketTypeThrows)
    ]
}

fileprivate extension ProtocolTests {
    @available(*, deprecated, message: "Not actually deprecated. Marked as deprecated to allow inclusion of deprecated tests (which test deprecated functionality) without warnings")
    static nonisolated(unsafe) let __allTests__ProtocolTests = [
        ("testApplyStatusEvent", testApplyStatusEvent),
        ("testBrightnessZeroTurnsOff", testBrightnessZeroTurnsOff),
        ("testDecodeDevicesList", testDecodeDevicesList),
        ("testDecodeErrorMessage", testDecodeErrorMessage),
        ("testEncodeControlCommandMatchesDocumentedShape", testEncodeControlCommandMatchesDocumentedShape),
        ("testJWTExpiryParsing", testJWTExpiryParsing),
        ("testLightsFromDevicesList", testLightsFromDevicesList)
    ]
}
@available(*, deprecated, message: "Not actually deprecated. Marked as deprecated to allow inclusion of deprecated tests (which test deprecated functionality) without warnings")
func __NHCKitTests__allTests() -> [XCTestCaseEntry] {
    return [
        testCase(MQTTPacketTests.__allTests__MQTTPacketTests),
        testCase(ProtocolTests.__allTests__ProtocolTests)
    ]
}