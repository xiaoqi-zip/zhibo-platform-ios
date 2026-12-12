import XCTest
@testable import ZhiBoPlatform

final class RTMPTargetParserTests: XCTestCase {
    func testSplitFullAddressIntoServerAndKey() throws {
        let target = try RTMPTargetParser.split("rtmp://live.example.com/live/secret-key")
        XCTAssertEqual(target.server, "rtmp://live.example.com/live")
        XCTAssertEqual(target.streamKey, "secret-key")
    }

    func testSplitKeepsAuthenticationQueryWithKey() throws {
        let target = try RTMPTargetParser.split("rtmps://live.example.com/app/key123?token=abc")
        XCTAssertEqual(target.server, "rtmps://live.example.com/app")
        XCTAssertEqual(target.streamKey, "key123?token=abc")
    }

    func testValidateSeparateServerAndKey() throws {
        let target = try RTMPTargetParser.validate(server: "rtmp://192.168.1.10:1935/live", streamKey: "room-key")
        XCTAssertEqual(target.server, "rtmp://192.168.1.10:1935/live")
        XCTAssertEqual(target.streamKey, "room-key")
    }

    func testRejectsMissingKey() {
        XCTAssertThrowsError(try RTMPTargetParser.split("rtmp://live.example.com/live/")) { error in
            XCTAssertEqual(error as? RTMPTargetError, .missingStreamKey)
        }
    }

    func testRejectsUnsupportedSchemeAndWhitespaceInKey() {
        XCTAssertThrowsError(try RTMPTargetParser.validate(server: "https://live.example.com/live", streamKey: "key"))
        XCTAssertThrowsError(try RTMPTargetParser.validate(server: "rtmp://live.example.com/live", streamKey: "bad key")) { error in
            XCTAssertEqual(error as? RTMPTargetError, .invalidStreamKey)
        }
    }
}
