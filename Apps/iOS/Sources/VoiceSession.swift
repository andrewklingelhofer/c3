import Combine
import Foundation
import TetherCore

/// Voice is a simple switch: tap the mic to start talking to Skydive, tap again to stop.
///
/// - The phone's mic only runs while you've switched it on (nothing listens in the background).
/// - Starting sends `beginVoice()` then live audio; stopping sends `endVoice()` so the Mac ends Skydive's
///   voice session and it stops counting against your usage.
/// - Going to the background, a dropped connection, or the Mac's long-silence safety pause also stop it.
/// Voice only: Macs without the virtual mic get an "Update Otoni on your Mac" note instead.
@MainActor
final class SessionAudio: ObservableObject {
    let voice = VoiceStreamer()

    /// Talking to Skydive right now (the wide waveform bar).
    @Published private(set) var expanded = false
    /// The phone's mic is running.
    @Published private(set) var listening = false
    @Published private(set) var voiceError: String?

    private weak var connection: HostConnection?
    private var active = true
    private var starting = false

    init() {
        voice.$isStreaming.removeDuplicates().assign(to: &$listening)
        voice.$error.removeDuplicates().assign(to: &$voiceError)
    }

    /// Call whenever the connection, its voice status, or the scene phase changes.
    func sync(_ c: HostConnection?, active: Bool) {
        if connection !== c { stop() }
        connection = c
        self.active = active
        let ready = c.map { ($0.phase == .negotiating || $0.phase == .streaming) && $0.voice?.available == true } ?? false
        if !active || !ready { stop() }
        // The mic was cut off (e.g. a phone call) while we were talking: show it as stopped.
        if expanded, !voice.isStreaming, !starting { stop() }
    }

    /// The only way to start or stop talking.
    func toggle() {
        expanded ? stop() : start()
    }

    /// The Mac paused an idle voice session to save usage.
    func voiceStatusChanged(_ v: VoiceStatus?) {
        guard let v, v.available, !v.active, v.message != nil, expanded else { return }
        stop()
    }

    private func start() {
        guard let c = connection, active, c.voice?.available == true, !starting else { return }
        starting = true
        expanded = true
        voice.onChunk = { [weak self] chunk in
            guard let self, self.expanded else { return }
            self.connection?.sendVoice(chunk)
        }
        c.beginVoice()
        Task {
            let ok = await voice.start()
            starting = false
            if !ok { stop() }
        }
    }

    private func stop() {
        let wasTalking = expanded
        expanded = false
        if voice.isStreaming { voice.stop() }
        if wasTalking { connection?.endVoice() }
    }
}
