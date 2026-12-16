import XCTest
import OtoniCore

final class VoiceCaptureTests: XCTestCase {
    func testStopDuringPermissionPrompt() throws {
        var capture = VoiceCapture()
        let id = try XCTUnwrap(capture.request())
        XCTAssertTrue(capture.expanded)
        XCTAssertFalse(capture.stop())
        XCTAssertFalse(capture.activate(id))
        XCTAssertFalse(capture.expanded)
    }

    func testLatePermissionCannotReplaceNewRequest() throws {
        var capture = VoiceCapture()
        let old = try XCTUnwrap(capture.request())
        XCTAssertFalse(capture.stop())
        let current = try XCTUnwrap(capture.request())
        XCTAssertFalse(capture.isPending(old))
        XCTAssertFalse(capture.activate(old))
        XCTAssertTrue(capture.activate(current))
        XCTAssertFalse(capture.activate(current))
    }

    func testOldBuffersAndInterruptionsCannotReachNewSession() throws {
        var capture = VoiceCapture()
        let old = try XCTUnwrap(capture.request())
        XCTAssertNil(capture.request())
        XCTAssertTrue(capture.activate(old))
        XCTAssertTrue(capture.isLive(old))
        XCTAssertTrue(capture.stop())
        XCTAssertFalse(capture.stop())
        let current = try XCTUnwrap(capture.request())
        XCTAssertTrue(capture.activate(current))
        XCTAssertFalse(capture.isLive(old))
        XCTAssertTrue(capture.isLive(current))
    }
}
