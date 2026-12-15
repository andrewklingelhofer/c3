import Combine
import Foundation
import TetherCore

/// Voice that only costs Skydive usage while you're actually talking.
///
/// While connected, the phone's mic runs **locally** for voice-activity detection (nothing is sent).
/// When speech is detected (~150 ms above a threshold) — or you tap the pill — the session expands:
/// `beginVoice()`, a ~0.6 s pre-roll of what you just said, then live audio. After ~12 s without
/// speech (and Skydive not working) — or a tap — it collapses: sending stops and `endVoice()` lets
/// the Mac end Skydive's voice session. Background/inactive or a dropped connection stops everything.
/// Voice only: Macs without the virtual mic get an "Update Otoni on your Mac" note instead.
@MainActor
final class SessionAudio: ObservableObject {
    let voice = VoiceStreamer()

    /// Streaming to Skydive right now (the wide waveform bar).
    @Published private(set) var expanded = false
    /// The local mic is running (VAD).
    @Published private(set) var listening = false
    @Published private(set) var voiceError: String?

    private static let chunkSeconds = 0.04
    private static let preRollChunks = 15 // 0.6 s
    private static let startLevel: Float = 0.08
    private static let keepLevel: Float = 0.05
    private static let speechToExpand = 0.15
    private static let idleToCollapse: TimeInterval = 12

    private weak var connection: HostConnection?
    private var active = true
    private var starting = false
    /// Starting the mic failed (e.g. permission denied); retried when the user taps.
    private var blocked = false
    private var ring: [Data] = []
    private var speechRun = 0.0
    private var lastSpeech = Date()

    init() {
        voice.$isStreaming.removeDuplicates().assign(to: &$listening)
        voice.$error.removeDuplicates().assign(to: &$voiceError)
    }

    /// Call whenever the connection, its voice status, or the scene phase changes.
    func sync(_ c: HostConnection?, active: Bool) {
        if connection !== c {
            collapse()
            if voice.isStreaming { voice.stop() }
        }
        connection = c
        self.active = active
        resync()
    }

    /// Tap on the bar: collapsed → start talking now; expanded → stop sending now.
    func toggle() {
        if expanded {
            collapse()
        } else if voice.isStreaming {
            expand()
        } else {
            blocked = false
            expandWhenReady = true
            resync()
        }
    }

    /// The Mac reports `available && !active` with a message after pausing an idle voice session.
    func voiceStatusChanged(_ v: VoiceStatus?) {
        guard let v, v.available, !v.active, v.message != nil, expanded else { return }
        collapse()
    }

    // MARK: Engine

    private var expandWhenReady = false

    private func resync() {
        guard let c = connection else {
            collapse()
            if voice.isStreaming { voice.stop() }
            return
        }
        let ready = c.phase == .negotiating || c.phase == .streaming
        let want = ready && active && !blocked && c.voice?.available == true
        if want, !voice.isStreaming, !starting {
            starting = true
            voice.onChunk = { [weak self] in self?.handle($0) }
            Task {
                let ok = await voice.start()
                starting = false
                if !ok { blocked = true; expandWhenReady = false }
                if ok, expandWhenReady { expandWhenReady = false; expand() }
                resync() // things may have changed while starting
            }
        } else if !want {
            collapse()
            if voice.isStreaming { voice.stop() }
        }
    }

    private func handle(_ chunk: Data) {
        guard let c = connection else { return }
        let level = voice.level
        if expanded {
            c.sendVoice(chunk)
            if level > Self.keepLevel || c.skydive?.isWorking == true { lastSpeech = Date() }
            if Date().timeIntervalSince(lastSpeech) > Self.idleToCollapse { collapse() }
        } else {
            ring.append(chunk)
            if ring.count > Self.preRollChunks { ring.removeFirst(ring.count - Self.preRollChunks) }
            speechRun = level > Self.startLevel ? speechRun + Self.chunkSeconds : max(0, speechRun - Self.chunkSeconds / 2)
            if speechRun >= Self.speechToExpand { expand() }
        }
    }

    private func expand() {
        guard let c = connection, !expanded else { return }
        c.beginVoice()
        for chunk in ring { c.sendVoice(chunk) }
        ring = []
        speechRun = 0
        lastSpeech = Date()
        expanded = true
    }

    private func collapse() {
        ring = []
        speechRun = 0
        guard expanded else { return }
        expanded = false
        connection?.endVoice()
    }
}
