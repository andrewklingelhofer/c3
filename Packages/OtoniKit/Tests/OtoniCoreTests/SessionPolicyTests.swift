import XCTest
import OtoniCore

final class SessionPolicyTests: XCTestCase {
    func testBoundedRecovery() {
        var policy = SessionPolicy()
        XCTAssertEqual((0..<6).compactMap { _ in policy.retryDelay() }, [0.15, 0.4, 0.9, 1.8, 3.6])
        policy.recovered()
        XCTAssertEqual(policy.retryDelay(), 0.15)
    }

    func testMotionCoalescesAndFlushesAtEdges() {
        var batch = MotionBatch()
        for i in 0..<1000 { XCTAssertTrue(batch.append(.pointerMove(x: Double(i)/1000, y: 0)).isEmpty) }
        XCTAssertTrue(batch.append(.scroll(dx: 1, dy: 4)).isEmpty)
        XCTAssertTrue(batch.append(.scroll(dx: 3, dy: -2)).isEmpty)
        let click = InputEvent.pointerButton(button: .left, down: true, x: 1, y: 0)
        XCTAssertEqual(batch.append(click), [.pointerMove(x: 0.999, y: 0), .scroll(dx: 4, dy: 2), click])
        XCTAssertTrue(batch.flush().isEmpty)
    }

    func testPacingBacksOffAndRecoversWithinLimits() {
        var pacing = VideoPacing(kbps: 2500, window: 6)
        for _ in 0..<30 { pacing.observe(milliseconds: 40, fps: 30) }
        XCTAssertEqual(pacing.window, 3)
        for _ in 0..<300 { pacing.observe(milliseconds: 210, fps: 30) }
        XCTAssertEqual(pacing.kbps, 600)
        for _ in 0..<600 { pacing.observe(milliseconds: 40, fps: 30) }
        XCTAssertEqual(pacing.kbps, 2500)
    }
}

extension SessionPolicyTests {
    func testStreamLimits() {
        XCTAssertTrue(GlanceRequest().isSupported)
        XCTAssertTrue(GlanceRequest.socketVideo.isSupported)
        XCTAssertFalse(GlanceRequest(maxFramesPerSecond: .infinity).isSupported)
        XCTAssertFalse(GlanceRequest(maxFramesPerSecond: -1).isSupported)
        XCTAssertFalse(GlanceRequest(maxLongEdge: 0).isSupported)
        XCTAssertFalse(GlanceRequest(jpegQuality: .nan).isSupported)
        XCTAssertFalse(GlanceRequest(window: 0).isSupported)
        XCTAssertFalse(GlanceRequest(bitrateKbps: Int.max).isSupported)
    }

    func testOldAndNewMediaRequestsAreCompatible() throws {
        let old = Data(#"{"maxLongEdge":1600,"maxFramesPerSecond":4,"jpegQuality":0.5}"#.utf8)
        let decoded = try JSONDecoder().decode(GlanceRequest.self, from: old)
        XCTAssertNil(decoded.adaptive)
        XCTAssertNil(decoded.displayId)
        var request = GlanceRequest.socketVideo
        request.adaptive = true
        request.displayId = 42
        let data = try JSONEncoder().encode(request)
        XCTAssertEqual(try JSONDecoder().decode(GlanceRequest.self, from: data), request)
        struct LegacyRequest: Decodable {
            let maxLongEdge: Int
            let window: Int
        }
        let legacy = try JSONDecoder().decode(LegacyRequest.self, from: data)
        XCTAssertEqual(legacy.maxLongEdge, 1600)
        XCTAssertEqual(legacy.window, 6)
    }
}
