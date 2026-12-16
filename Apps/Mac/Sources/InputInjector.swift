import AppKit
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import OtoniCore

/// Turns `InputEvent`s from the phone into real mouse/keyboard events with CGEvent.
/// Requires the Accessibility permission. All work happens on a private serial queue.
final class InputInjector {
    private let queue = DispatchQueue(label: "c3.input", qos: .userInteractive)
    private let source = CGEventSource(stateID: .hidSystemState)
    private var bounds: CGRect = CGDisplayBounds(CGMainDisplayID())
    private var buttonsDown = Set<MouseButton>()
    private var lastClick: (time: TimeInterval, point: CGPoint, button: MouseButton, count: Int)?
    private var currentClickCount = 1
    var onNotice: ((String) -> Void)?

    func setTarget(bounds: CGRect) { queue.async { self.bounds = bounds } }

    private lazy var sequencer: InputSequencer = InputSequencer(schedule: { [weak self] ms, work in
        self?.queue.asyncAfter(deadline: .now() + .milliseconds(ms)) { work() }
    }, emit: { [weak self] output in
        guard let self else { return }
        switch output {
        case .event(let event): self.process(event)
        case .unicode(let units):
            guard AXIsProcessTrusted() else {
                self.sequencer.reset()
                self.onNotice?("C3 needs Accessibility permission on the Mac to type.")
                return
            }
            self.typeChunk(units)
        }
    })

    func handle(_ event: InputEvent) {
        queue.async { self.sequencer.submit(event) }
    }

    /// Releases any held buttons, e.g. when the client disconnects mid-drag.
    func reset() { queue.async { self.releaseInput() } }

    func shutdownNow() { queue.sync { releaseInput() } }

    private func releaseInput() {
        sequencer.reset()
        for button in buttonsDown { postMouse(button, down: false, at: currentLocation()) }
        buttonsDown.removeAll()
        lastClick = nil
        // Never leave a modifier held after a session ends.
        for m in Self.modifierKeys { postModifier(m.code, down: false, flags: []) }
    }

    private func process(_ event: InputEvent) {
        guard AXIsProcessTrusted() else {
            onNotice?("C3 needs Accessibility permission on the Mac to control it.")
            return
        }
        switch event {
        case .pointerMove(let x, let y):
            let p = point(x, y)
            let type: CGEventType = buttonsDown.contains(.left) ? .leftMouseDragged
                : buttonsDown.contains(.right) ? .rightMouseDragged
                : buttonsDown.contains(.middle) ? .otherMouseDragged : .mouseMoved
            CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: cgButton(buttonsDown.first ?? .left))?
                .post(tap: .cghidEventTap)

        case .pointerButton(let button, let down, let x, let y):
            let p = point(x, y)
            if down {
                let now = ProcessInfo.processInfo.systemUptime
                if let last = lastClick, last.button == button, now - last.time < NSEvent.doubleClickInterval,
                   hypot(last.point.x - p.x, last.point.y - p.y) < 8 {
                    currentClickCount = last.count + 1
                } else {
                    currentClickCount = 1
                }
                lastClick = (now, p, button, currentClickCount)
                buttonsDown.insert(button)
            } else {
                buttonsDown.remove(button)
            }
            postMouse(button, down: down, at: p, clickCount: currentClickCount)

        case .scroll(let dx, let dy):
            CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                    wheel1: Self.scrollDelta(dy), wheel2: Self.scrollDelta(dx), wheel3: 0)?
                .post(tap: .cghidEventTap)

        case .key(let key, let modifiers):
            press(key, modifiers)

        case .text:
            break // Text is emitted as paced Unicode chunks by InputSequencer.

        case .ping:
            break // answered by ClientSession
        }
    }

    // MARK: - Mouse

    private static func scrollDelta(_ value: Double) -> Int32 {
        Int32(max(-10_000, min(10_000, value.rounded())))
    }

    private func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: bounds.minX + bounds.width * min(max(x, 0), 1),
                y: bounds.minY + bounds.height * min(max(y, 0), 1))
    }

    private func currentLocation() -> CGPoint { CGEvent(source: nil)?.location ?? .zero }

    private func cgButton(_ b: MouseButton) -> CGMouseButton {
        switch b {
        case .left: .left
        case .right: .right
        case .middle: .center
        }
    }

    private func postMouse(_ button: MouseButton, down: Bool, at p: CGPoint, clickCount: Int = 1) {
        let type: CGEventType
        switch (button, down) {
        case (.left, true): type = .leftMouseDown
        case (.left, false): type = .leftMouseUp
        case (.right, true): type = .rightMouseDown
        case (.right, false): type = .rightMouseUp
        case (.middle, true): type = .otherMouseDown
        case (.middle, false): type = .otherMouseUp
        }
        let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: cgButton(button))
        e?.setIntegerValueField(.mouseEventClickState, value: Int64(clickCount))
        e?.post(tap: .cghidEventTap)
    }

    // MARK: - Keyboard

    private func press(_ key: KeyName, _ modifiers: [Modifier]) {
        guard let code = Self.keyCode(for: key) else {
            if case .character(let s) = key, modifiers.isEmpty { sequencer.submit(.text(s, submit: false)) }
            return
        }
        // Press and release the modifier keys themselves around the key. Flags on the key events alone can
        // leave macOS believing a modifier is still held (Control stuck down turns every click into a right click).
        let held = Self.modifierKeys.filter { modifiers.contains($0.modifier) }
        var flags = CGEventFlags()
        for m in held {
            flags.insert(m.flag)
            postModifier(m.code, down: true, flags: flags)
        }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
        for m in held.reversed() {
            flags.remove(m.flag)
            postModifier(m.code, down: false, flags: flags)
        }
    }

    private static let modifierKeys: [(modifier: Modifier, code: CGKeyCode, flag: CGEventFlags)] = [
        (.function, 63, .maskSecondaryFn), (.control, 59, .maskControl), (.option, 58, .maskAlternate),
        (.shift, 56, .maskShift), (.command, 55, .maskCommand),
    ]

    private func postModifier(_ code: CGKeyCode, down: Bool, flags: CGEventFlags) {
        let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
        e?.type = .flagsChanged
        e?.flags = flags
        e?.post(tap: .cghidEventTap)
    }

    private func typeChunk(_ units: [UInt16]) {
        var chunk = units
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
            e?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
            e?.post(tap: .cghidEventTap)
        }
    }

    // MARK: - Key tables

    static func flags(_ mods: [Modifier]) -> CGEventFlags {
        var f = CGEventFlags()
        for m in mods {
            switch m {
            case .command: f.insert(.maskCommand)
            case .shift: f.insert(.maskShift)
            case .option: f.insert(.maskAlternate)
            case .control: f.insert(.maskControl)
            case .function: f.insert(.maskSecondaryFn)
            }
        }
        return f
    }

    static func keyCode(for key: KeyName) -> CGKeyCode? {
        switch key {
        case .named(let n): return named[n].map(CGKeyCode.init)
        case .character(let c): return ansi[c.lowercased()].map(CGKeyCode.init)
        }
    }

    private static let named: [KeyName.Named: Int] = [
        .escape: kVK_Escape, .return: kVK_Return, .tab: kVK_Tab, .space: kVK_Space,
        .delete: kVK_Delete, .forwardDelete: kVK_ForwardDelete,
        .up: kVK_UpArrow, .down: kVK_DownArrow, .left: kVK_LeftArrow, .right: kVK_RightArrow,
        .home: kVK_Home, .end: kVK_End, .pageUp: kVK_PageUp, .pageDown: kVK_PageDown,
        .f1: kVK_F1, .f2: kVK_F2, .f3: kVK_F3, .f4: kVK_F4, .f5: kVK_F5, .f6: kVK_F6,
        .f7: kVK_F7, .f8: kVK_F8, .f9: kVK_F9, .f10: kVK_F10, .f11: kVK_F11, .f12: kVK_F12,
    ]

    /// US-ANSI positions. Used for shortcuts (cmd+c etc.); text goes through `typeChunk`.
    /// TODO: translate through the active layout with UCKeyTranslate for non-US keyboards.
    private static let ansi: [String: Int] = [
        "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F,
        "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L,
        "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R,
        "s": kVK_ANSI_S, "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X,
        "y": kVK_ANSI_Y, "z": kVK_ANSI_Z,
        "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
        "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
        "-": kVK_ANSI_Minus, "=": kVK_ANSI_Equal, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
        ";": kVK_ANSI_Semicolon, "'": kVK_ANSI_Quote, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period,
        "/": kVK_ANSI_Slash, "\\": kVK_ANSI_Backslash, "`": kVK_ANSI_Grave, " ": kVK_Space,
    ]
}
