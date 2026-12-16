import Foundation

/// Owned by the Mac input queue. Pacing a long text insert must never sleep
/// that queue. Use the same executor for submit, cancel and scheduled callbacks.
public final class InputSequencer {
    public enum Output: Equatable {
        case unicode([UInt16])
        case event(InputEvent)
    }
    public typealias Schedule = (Int, @escaping () -> Void) -> Void
    private let schedule: Schedule
    private let emit: (Output) -> Void
    private var pending: ArraySlice<InputEvent> = []
    private var text: ArraySlice<UInt16> = []
    private var submitReturn = false
    private var held = Set<MouseButton>()
    private var waiting = false
    private var generation = 0

    public init(schedule: @escaping Schedule, emit: @escaping (Output) -> Void) {
        self.schedule = schedule
        self.emit = emit
    }

    public func reset() {
        held.removeAll()
        cancel()
    }

    private func cancel() {
        generation &+= 1
        waiting = false
        pending = []
        text = []
        submitReturn = false
    }

    public func submit(_ event: InputEvent) {
        switch event {
        case .action(.stopAgent), .skydive(.stop), .key(.named(.escape), []),
             .key(.character("c"), [.control]):
            cancel()
            emit(.event(event))
        case .voice, .ping:
            emit(.event(event))
        case .pointerButton(let button, false, _, _) where held.contains(button):
            held.remove(button)
            emit(.event(event))
        default:
            if waiting {
                if case .pointerMove = event, case .pointerMove? = pending.last {
                    pending.removeLast()
                }
                pending.append(event)
            } else {
                begin(event)
            }
        }
    }

    private func begin(_ event: InputEvent) {
        if case .pointerButton(let button, let down, _, _) = event {
            if down { held.insert(button) } else { held.remove(button) }
        }
        guard case .text(let string, let method, let submit) = event else {
            emit(.event(event))
            if !pending.isEmpty && !waiting { deferNext(0) }
            return
        }
        submitReturn = submit
        switch method {
        case .type:
            text = ArraySlice(string.utf16)
        case .paste:
            emit(.event(.text(string, method: .paste, submit: false)))
        }
        if text.isEmpty && !submitReturn {
            if !pending.isEmpty && !waiting { deferNext(0) }
        } else {
            advance()
        }
    }

    private func advance() {
        if let first = text.first {
            if Self.isNewline(first) {
                text.removeFirst()
                if first == 13 && text.first == 10 { text.removeFirst() }
                emit(.event(.key(key: .named(.return), modifiers: [.shift])))
            } else {
                var chunk = Array(text.prefix(16).prefix { !Self.isNewline($0) })
                if let last = chunk.last, UTF16.isLeadSurrogate(last) { chunk.removeLast() }
                text.removeFirst(chunk.count)
                emit(.unicode(chunk))
            }
            if text.isEmpty { text = [] }
            deferNext(4)
        } else if submitReturn {
            submitReturn = false
            pending.insert(.key(key: .named(.return), modifiers: []), at: pending.startIndex)
            deferNext(60)
        } else if let next = pending.popFirst() {
            begin(next)
        } else {
            pending = []
        }
    }

    private static func isNewline(_ unit: UInt16) -> Bool {
        (10...13).contains(unit) || unit == 0x85 || unit == 0x2028 || unit == 0x2029
    }

    private func deferNext(_ milliseconds: Int) {
        waiting = true
        let token = generation
        schedule(milliseconds) { [weak self] in
            guard let self, self.generation == token else { return }
            self.waiting = false
            self.advance()
        }
    }
}
