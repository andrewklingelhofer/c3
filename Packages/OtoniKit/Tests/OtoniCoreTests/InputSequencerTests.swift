import XCTest
import OtoniCore

final class InputSequencerTests: XCTestCase {
    private var work: [() -> Void] = []
    private var output: [InputSequencer.Output] = []
    private lazy var input = InputSequencer(schedule: { [unowned self] _, callback in
        self.work.append(callback)
    }, emit: { [unowned self] in self.output.append($0) })
    private let stop = InputEvent.key(key: .named(.escape), modifiers: [])
    private let enter = InputEvent.key(key: .named(.return), modifiers: [])

    private func drain() {
        while !work.isEmpty { work.removeFirst()() }
    }

    func testStopPreemptsLongInsertAndQueuedReturn() {
        input.submit(.text(String(repeating: "a", count: 4096), submit: true))
        input.submit(enter)
        input.submit(stop)
        drain()
        XCTAssertEqual(output, [.unicode(Array(repeating: 97, count: 16)), .event(stop)])
    }

    func testPacedUnicodeAndOrderedSubmission() {
        let prefix = String(repeating: "a", count: 15)
        input.submit(.text(prefix + "🙂\r\nß", submit: true))
        input.submit(.text("2", submit: false))
        input.submit(.key(key: .named(.tab), modifiers: []))
        drain()
        XCTAssertEqual(output, [.unicode(Array(prefix.utf16)), .unicode(Array("🙂".utf16)),
                                .event(.key(key: .named(.return), modifiers: [.shift])),
                                .unicode(Array("ß".utf16)), .event(enter), .unicode([50]),
                                .event(.key(key: .named(.tab), modifiers: []))])
    }

    func testResetInvalidatesDelayedSubmitAcrossSessions() {
        input.submit(.text("old", submit: true))
        input.reset()
        input.submit(.text("new", submit: true))
        drain()
        XCTAssertEqual(output, [.unicode(Array("old".utf16)),
                                .unicode(Array("new".utf16)), .event(enter)])
    }

    func testReleaseBypassesTyping() {
        let down = InputEvent.pointerButton(button: .left, down: true, x: 0, y: 0)
        let up = InputEvent.pointerButton(button: .left, down: false, x: 1, y: 1)
        input.submit(down)
        input.submit(.text("text", submit: true))
        input.submit(up)
        XCTAssertEqual(output.last, .event(up))
        input.submit(stop)
        drain()
        XCTAssertEqual(output.last, .event(stop))
    }
}

extension InputSequencerTests {
    func testTerminalInterruptCancelsPendingReturn() {
        input.submit(.text("first", submit: true))
        input.submit(RemoteKey.interrupt.event)
        drain()
        XCTAssertEqual(output, [.unicode(Array("first".utf16)), .event(RemoteKey.interrupt.event)])
    }
}
