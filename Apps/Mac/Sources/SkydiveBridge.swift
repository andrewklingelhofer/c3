import AppKit
import ApplicationServices
import Foundation
import ScreenCaptureKit
import TetherCore
import Vision

/// Drives OpenAI Skydive through its own UI using the Accessibility API.
///
/// What Skydive exposes (Skydive.app, bundle `com.openai.sky.dive`, a SwiftUI app launched by ChatGPT):
/// - "Skydive Launcher" window (the floating pill): an AXTextArea described "Instructions",
///   AXButtons "Speak to Skydive" and "Stop Skydive".
/// - A full-screen transparent overlay where Skydive draws its replies ("ink"). That text is not in the
///   accessibility tree, so while a phone is connected we capture *only Skydive's windows* with
///   ScreenCaptureKit and read them with on-device text recognition (Vision).
///
/// Typing goes into the Instructions box via focused key events + paste (setting AXValue directly
/// doesn't reach SwiftUI's state). Buttons are pressed with AXPress, so the mouse never moves
/// (Skydive stops when the mouse moves).
final class SkydiveBridge {
    static let bundleID = "com.openai.sky.dive"

    private let queue = DispatchQueue(label: "tether.skydive")
    private var observer: AXObserver?
    private var observedPID: pid_t = 0
    private var pollTimer: DispatchSourceTimer?
    private var pending = false
    private(set) var state = SkydiveState() {
        didSet { stateLock.withLock { _current = state } }
    }
    private let stateLock = NSLock()
    private var _current = SkydiveState()
    /// Thread-safe copy of the latest state (for other queues, e.g. the audio path).
    var currentState: SkydiveState { stateLock.withLock { _current } }
    /// Read Skydive's on-screen replies (OCR) only while someone is watching. Only touched on `queue`.
    private var readsReplies = false
    /// Last time Skydive was listening or working; replies stay on screen for a bit after that.
    private var lastActiveAt = Date.distantPast

    func setReadsReplies(_ on: Bool) {
        queue.async { [self] in
            guard readsReplies != on else { return }
            readsReplies = on
            if on { lastActiveAt = Date() }
        }
    }

    /// Called on `queue` after Otoni ends the Skydive voice session it started.
    var onVoiceSessionEnded: (() -> Void)?
    private var ocrLines: [String] = []
    private var ocrBusy = false
    private var lastOCR = Date.distantPast

    /// Called on the main queue whenever what Skydive shows changes.
    var onState: ((SkydiveState) -> Void)?
    var onNotice: ((String) -> Void)?

    // MARK: Discovery

    static var appURL: URL? {
        let home = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex/skydive/Skydive.app")
        if FileManager.default.fileExists(atPath: home.path) { return home }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
    }

    static var isInstalled: Bool { appURL != nil }

    private var app: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first
    }

    // MARK: Watching

    func stop() {
        queue.async { [self] in
            pollTimer?.cancel()
            pollTimer = nil
            readsReplies = false
            attachObserver(0) // detach
        }
    }

    /// Synchronous, for app quit: if Otoni started the current Skydive voice session, stop it now.
    func stopNowIfOurs() {
        let done = DispatchSemaphore(value: 0)
        queue.async { [self] in
            if startedVoiceSession, AXIsProcessTrusted() {
                endWatcher?.cancel()
                endWatcher = nil
                pressStop()
            }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 1.5)
    }

    func start() {
        queue.async { [self] in
            guard pollTimer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now(), repeating: .milliseconds(250))
            t.setEventHandler { [weak self] in self?.tick() }
            t.resume()
            pollTimer = t
        }
    }

    private var lastPoll = Date.distantPast

    /// Re-attaches the AX observer when Skydive (re)launches. Polls fast (0.7 s) only while a phone is
    /// connected; otherwise every 3 s (AX change notifications cover the rest), to keep idle CPU near zero.
    private func tick() {
        let pid = app?.processIdentifier ?? 0
        if pid != observedPID { attachObserver(pid) }
        // OCR only around a live voice session: while listening/working and for ~20 s after (the answer stays
        // on screen). Idle Skydive costs nothing.
        if state.isListening || state.isWorking { lastActiveAt = Date() }
        let active = Date().timeIntervalSince(lastActiveAt) < 20
        // Back-to-back reads while Skydive is working/answering (one in flight at a time), slower while just listening.
        let interval = state.isWorking ? 0.2 : 0.45
        if readsReplies, active, pid > 0, Date().timeIntervalSince(lastOCR) > interval { readReplies() }
        guard (readsReplies && Date().timeIntervalSince(lastPoll) > 0.5) || Date().timeIntervalSince(lastPoll) > 3 else { return }
        lastPoll = Date()
        refresh()
    }

    /// Captures only Skydive's windows and recognizes the text in them. Runs async; updates `ocrLines`.
    private func readReplies() {
        guard !ocrBusy, CGPreflightScreenCaptureAccess() else { return }
        ocrBusy = true
        lastOCR = Date()
        Task.detached(priority: .utility) { [weak self] in
            let lines = await Self.recognizeSkydiveText()
            guard let self else { return }
            self.queue.async {
                self.ocrBusy = false
                if let lines, lines != self.ocrLines {
                    self.ocrLines = lines
                    self.refresh()
                }
            }
        }
    }

    /// Cached capture filter for Skydive's windows (querying shareable content is the slow part).
    nonisolated(unsafe) private static var cachedFilter: (filter: SCContentFilter, size: CGSize, at: Date)?
    private static let filterLock = NSLock()

    private static func skydiveFilter() async throws -> (SCContentFilter, CGSize)? {
        if let c = filterLock.withLock({ cachedFilter }), Date().timeIntervalSince(c.at) < 3 { return (c.filter, c.size) }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let app = content.applications.first(where: { $0.bundleIdentifier == bundleID }) else { return nil }
        let windows = content.windows.filter { $0.owningApplication?.bundleIdentifier == bundleID && $0.isOnScreen }
        guard let frame = windows.map(\.frame).reduce(nil, { (acc: CGRect?, r) in acc?.union(r) ?? r }),
              let display = content.displays.first(where: { $0.frame.intersects(frame) }) ?? content.displays.first
        else { return nil }
        let filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
        let size = display.frame.size
        filterLock.withLock { cachedFilter = (filter, size, Date()) }
        return (filter, size)
    }

    private static func recognizeSkydiveText() async -> [String]? {
        do {
            guard let (filter, size) = try await skydiveFilter() else { return [] }
            let cfg = SCStreamConfiguration()
            // 1× (points) is plenty for Skydive's large reply text and ~4× cheaper than Retina pixels.
            cfg.width = Int(size.width)
            cfg.height = Int(size.height)
            cfg.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = false // faster; replies are short and Skydive renders them cleanly
            req.minimumTextHeight = 0.012
            try VNImageRequestHandler(cgImage: image).perform([req])
            // Top-to-bottom, left-to-right (Vision's origin is bottom-left).
            let obs = (req.results ?? []).sorted {
                abs($0.boundingBox.midY - $1.boundingBox.midY) > 0.01 ? $0.boundingBox.midY > $1.boundingBox.midY : $0.boundingBox.minX < $1.boundingBox.minX
            }
            return obs.compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        } catch {
            filterLock.withLock { cachedFilter = nil } // windows changed; re-query next time
            return nil
        }
    }

    private func attachObserver(_ pid: pid_t) {
        if let o = observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode) }
        observer = nil
        observedPID = pid
        guard pid > 0 else { return }
        var obs: AXObserver?
        let cb: AXObserverCallback = { _, _, _, ctx in
            guard let ctx else { return }
            Unmanaged<SkydiveBridge>.fromOpaque(ctx).takeUnretainedValue().scheduleRefresh()
        }
        guard AXObserverCreate(pid, cb, &obs) == .success, let obs else { return }
        let appEl = AXUIElementCreateApplication(pid)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        for n in [kAXValueChangedNotification, kAXUIElementDestroyedNotification, kAXCreatedNotification,
                  kAXWindowCreatedNotification, kAXTitleChangedNotification, kAXFocusedUIElementChangedNotification] {
            AXObserverAddNotification(obs, appEl, n as CFString, ctx)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observer = obs
    }

    private func scheduleRefresh() {
        queue.async { [self] in
            guard !pending else { return }
            pending = true
            // Fast while a phone is watching; otherwise Skydive's UI churn collapses into ≤1 refresh/s.
            queue.asyncAfter(deadline: .now() + .milliseconds(readsReplies ? 120 : 1000)) { [self] in
                pending = false
                refresh()
            }
        }
    }

    private func refresh() {
        let s = snapshot()
        guard s != state else { return }
        state = s
        DispatchQueue.main.async { self.onState?(s) }
    }

    private func snapshot() -> SkydiveState {
        var s = SkydiveState(installed: Self.isInstalled)
        guard let app, AXIsProcessTrusted() else { return s }
        s.running = true
        collectAX(app, into: &s)
        // Replies drawn on Skydive's overlay (OCR), minus the placeholder and what's being typed.
        let skip: Set<String> = ["Control computer", s.input.trimmingCharacters(in: .whitespacesAndNewlines)]
        for raw in ocrLines {
            let l = Self.cleanCaption(raw)
            if !l.isEmpty, !skip.contains(l), !s.lines.contains(l) { s.lines.append(l) }
        }
        s.lines.removeAll { $0 == "Control computer" }
        return s
    }

    /// OCR reads Skydive's waveform/dot glyphs as stray characters ("Listening O", "relay •"). Tidy them up.
    static func cleanCaption(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Skydive status/chrome text, not replies.
        let chrome = ["Listening", "Working", "Connecting", "Starting voice", "Talk or type", "Control computer", "Weekly usage", "Resets "]
        if chrome.contains(where: { t.hasPrefix($0) }) { return "" }
        while let last = t.split(separator: " ").last, last.count == 1, !(last.first?.isNumber ?? false), t.contains(" ") {
            t = String(t.dropLast(last.count)).trimmingCharacters(in: .whitespaces)
        }
        return t.trimmingCharacters(in: CharacterSet(charactersIn: "•·○●◦"))
            .trimmingCharacters(in: .whitespaces)
    }

    private func collectAX(_ app: NSRunningApplication, into s: inout SkydiveState) {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        for w in AX.children(root, kAXWindowsAttribute) {
            let title = AX.string(w, kAXTitleAttribute) ?? ""
            if title == "Skydive Launcher" { s.launcherVisible = true }
            if title == "Skydive composer backdrop" { continue }
            AX.walk(w) { e in
                let role = AX.string(e, kAXRoleAttribute) ?? ""
                switch role {
                case kAXTextAreaRole, kAXTextFieldRole:
                    if AX.string(e, kAXDescriptionAttribute) == "Instructions" { s.input = AX.string(e, kAXValueAttribute) ?? "" }
                case kAXButtonRole:
                    if let label = AX.string(e, kAXDescriptionAttribute) ?? AX.string(e, kAXTitleAttribute), !label.isEmpty {
                        if !s.buttons.contains(label) { s.buttons.append(label) }
                        // Skydive exposes its turn state as this button's value ("Listening", "Working", …).
                        if label == "Expand voice input", let v = AX.string(e, kAXValueAttribute), !v.isEmpty, s.status == nil { s.status = v }
                    }
                case kAXStaticTextRole:
                    let text = (AX.string(e, kAXValueAttribute) ?? AX.string(e, kAXTitleAttribute) ?? AX.string(e, kAXDescriptionAttribute) ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let line = Self.cleanCaption(text)
                    if !line.isEmpty, line != "…", line != "...", s.lines.last != line { s.lines.append(line) }
                default:
                    break
                }
            }
        }
    }

    // MARK: Commands

    func perform(_ command: SkydiveCommand) {
        queue.async { [self] in
            guard AXIsProcessTrusted() else { return notice("Allow Accessibility for Otoni on your Mac.") }
            switch command {
            case .open:
                _ = ensureLauncher()
            case .speak:
                ensureListening()
            case .stop:
                startedVoiceSession = false
                // AX only. (No Escape fallback: key presses would land in whatever app is in front.)
                if let b = element(role: kAXButtonRole, description: "Stop Skydive") {
                    AXUIElementPerformAction(b, kAXPressAction as CFString)
                }
            case .send(let text, _):
                send(text)
            }
            usleep(150_000)
            refresh()
        }
    }

    /// Runs on `queue`.
    // MARK: Voice (the primary way to talk to Skydive)

    /// Buttons Skydive shows while a voice session is live.
    private static let listeningButtons: Set<String> = ["Mute microphone", "Unmute microphone", "Cancel voice connection", "Expand voice input"]

    /// Makes sure Skydive is in a voice session and not muted. Returns once it's ready to hear (or after ~6 s).
    /// Runs on `queue`. Never types or clicks: only AX button presses.
    @discardableResult
    func ensureListening() -> Bool {
        guard ensureLauncher() else { return false }
        let now = snapshot()
        if now.buttons.contains("Unmute microphone"), let b = element(role: kAXButtonRole, description: "Unmute microphone") {
            AXUIElementPerformAction(b, kAXPressAction as CFString)
        }
        if Set(now.buttons).isDisjoint(with: Self.listeningButtons) {
            guard let b = element(role: kAXButtonRole, description: "Speak to Skydive") else {
                notice("Couldn't find Skydive's voice button.")
                return false
            }
            AXUIElementPerformAction(b, kAXPressAction as CFString)
            startedVoiceSession = true
        }
        // Wait for Skydive to finish connecting ("Starting voice…" -> "Talk or type").
        // Skydive can take ~7–8 s to connect ("Connecting…" → "Starting voice…" → "Listening").
        for _ in 0..<60 {
            let s = snapshot()
            if s.isListening || s.isWorking {
                refresh()
                return true
            }
            usleep(200_000)
        }
        refresh()
        return false
    }

    /// True when Otoni opened the current Skydive voice session (we never end sessions the user started on the Mac).
    private(set) var startedVoiceSession = false
    private var endWatcher: DispatchSourceTimer?

    /// Skydive voice time counts against the user's ChatGPT usage, so when the phone goes away we end the
    /// session Otoni started. If Skydive is mid-task, mute its mic now and end the session once it finishes.
    func endVoiceSessionGracefully(reason: String) {
        queue.async { [self] in
            guard startedVoiceSession else { return }
            endWatcher?.cancel()
            endWatcher = nil
            // 1) Stop listening right away (no more voice time), but let Skydive answer what it already heard.
            let first = snapshot()
            if first.buttons.contains("Mute microphone"), let b = element(role: kAXButtonRole, description: "Mute microphone") {
                AXUIElementPerformAction(b, kAXPressAction as CFString)
            }
            NSLog("Otoni: ending Skydive voice session (\(reason)); waiting for it to finish")
            // 2) Press Stop once Skydive is done: not working and nothing has changed for ~5 s (2 min max).
            var last = first
            var lastChange = Date()
            let started = Date()
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now() + 1, repeating: 1)
            t.setEventHandler { [weak self] in
                guard let self else { return }
                let now = self.snapshot()
                if now.lines != last.lines || now.status != last.status || now.isWorking != last.isWorking {
                    last = now
                    lastChange = Date()
                }
                let settled = !now.isWorking && Date().timeIntervalSince(lastChange) > 5 && Date().timeIntervalSince(started) > 4
                if settled || Date().timeIntervalSince(started) > 120 || !now.running {
                    self.endWatcher?.cancel()
                    self.endWatcher = nil
                    NSLog("Otoni: Skydive finished; stopping it")
                    self.pressStop()
                }
            }
            t.resume()
            endWatcher = t
        }
    }

    /// Called when the phone starts talking again: cancel any pending end.
    func cancelPendingEnd() {
        queue.async { [self] in
            endWatcher?.cancel()
            endWatcher = nil
        }
    }

    private func pressStop() {
        if let b = element(role: kAXButtonRole, description: "Stop Skydive") {
            AXUIElementPerformAction(b, kAXPressAction as CFString)
        }
        let wasOurs = startedVoiceSession
        startedVoiceSession = false
        usleep(150_000)
        refresh()
        if wasOurs { onVoiceSessionEnded?() }
    }

    /// Typed text from the phone is *spoken* into Otoni Microphone with on-device text-to-speech, so it
    /// reaches Skydive exactly like voice. (Typing keystrokes into Skydive was unreliable: its floating
    /// panel doesn't report focus, so keystrokes could land in another app.)
    var speakText: ((String) -> Void)?

    /// Set by the host: switches the Mac's default input to Otoni Microphone (before Skydive opens its mic).
    var activateMicrophone: (() -> Void)?

    private func send(_ text: String) {
        activateMicrophone?()
        usleep(400_000)
        guard ensureListening() else {
            return notice("Skydive isn't ready to listen yet. Try again in a moment.")
        }
        speakText?(text)
    }

    /// Brings up Skydive's launcher: the user's Skydive shortcut if they set one in Settings, otherwise
    /// reopening the app (no guessed key combo: ⌃Space would switch the Mac's input source instead).
    private func showLauncher() {
        let shortcut = UserDefaults.standard.string(forKey: "skydiveShortcut").flatMap(InputInjector.parseShortcut)
        if let (key, mods) = shortcut, let code = InputInjector.keyCode(for: key) {
            Keys.press(code, flags: InputInjector.flags(mods))
        } else if let url = Self.appURL {
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: cfg)
        }
    }

    /// Makes sure Skydive is running and its launcher is on screen. Runs on `queue`.
    private func ensureLauncher() -> Bool {
        if app == nil, let url = Self.appURL {
            let sem = DispatchSemaphore(value: 0)
            let cfg = NSWorkspace.OpenConfiguration()
            cfg.activates = false
            NSWorkspace.shared.openApplication(at: url, configuration: cfg) { _, _ in sem.signal() }
            _ = sem.wait(timeout: .now() + 5)
            usleep(800_000)
        }
        if element(role: kAXTextAreaRole, description: "Instructions") != nil { return true }
        showLauncher()
        for _ in 0..<15 {
            usleep(100_000)
            if element(role: kAXTextAreaRole, description: "Instructions") != nil { return true }
        }
        return false
    }

    private func element(role: String, description: String) -> AXUIElement? {
        guard let app else { return nil }
        var hit: AXUIElement?
        for w in AX.children(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute) where hit == nil {
            AX.walk(w) { e in
                if hit == nil, AX.string(e, kAXRoleAttribute) == role, AX.string(e, kAXDescriptionAttribute) == description { hit = e }
            }
        }
        return hit
    }

    private func notice(_ s: String) {
        DispatchQueue.main.async { self.onNotice?(s) }
    }
}

// MARK: - Helpers

enum AX {
    static func string(_ e: AXUIElement, _ attr: String) -> String? {
        var v: AnyObject?
        guard AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success else { return nil }
        if let s = v as? String { return s }
        if let a = v as? NSAttributedString { return a.string }
        return nil
    }

    static func children(_ e: AXUIElement, _ attr: String = kAXChildrenAttribute) -> [AXUIElement] {
        var v: AnyObject?
        guard AXUIElementCopyAttributeValue(e, attr as CFString, &v) == .success else { return [] }
        return (v as? [AXUIElement]) ?? []
    }

    static func walk(_ e: AXUIElement, depth: Int = 0, _ f: (AXUIElement) -> Void) {
        guard depth < 30 else { return }
        f(e)
        for c in children(e) { walk(c, depth: depth + 1, f) }
    }
}

enum Keys {
    private static let source = CGEventSource(stateID: .combinedSessionState)

    static func press(_ code: CGKeyCode, flags: CGEventFlags = []) {
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
        }
    }

    static func type(_ text: String) {
        let utf16 = Array(text.utf16)
        var i = 0
        while i < utf16.count {
            var end = min(i + 16, utf16.count)
            if end < utf16.count, UTF16.isLeadSurrogate(utf16[end - 1]) { end -= 1 }
            var chunk = Array(utf16[i..<end])
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                e?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                e?.post(tap: .cghidEventTap)
            }
            i = end
            usleep(4_000)
        }
    }

    /// Paste through the clipboard, then restore what was there.
    static func paste(_ text: String) {
        let pb = NSPasteboard.general
        let saved = (pb.pasteboardItems ?? []).map { item in
            Dictionary(uniqueKeysWithValues: item.types.compactMap { t in item.data(forType: t).map { (t, $0) } })
        }
        pb.clearContents()
        pb.setString(text, forType: .string)
        press(9, flags: .maskCommand) // ⌘V
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.8) {
            pb.clearContents()
            let items = saved.map { dict -> NSPasteboardItem in
                let item = NSPasteboardItem()
                for (t, d) in dict { item.setData(d, forType: t) }
                return item
            }
            if !items.isEmpty { pb.writeObjects(items) }
        }
    }
}
