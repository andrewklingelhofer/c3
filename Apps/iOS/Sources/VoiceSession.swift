import AVFoundation
import Combine
import Foundation
import OtoniCore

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

    @Published private var capture = VoiceCapture()
    @Published private(set) var voiceError: String?
    @Published private(set) var permissionDenied = false
    var expanded: Bool { capture.expanded }

    private weak var connection: HostConnection?
    private var active = false

    private var ready: Bool {
        guard active, let connection, connection.voice?.available == true else { return false }
        return connection.phase == .negotiating || connection.phase == .streaming
    }

    func sync(_ c: HostConnection?, active: Bool) {
        if connection !== c {
            stop()
            voiceError = nil
        }
        connection = c
        self.active = active
        if !ready { stop() }
        if active { permissionDenied = AVAudioApplication.shared.recordPermission == .denied }
    }

    func toggle() {
        expanded ? stop() : start()
    }

    /// The Mac paused an idle voice session to save usage.
    func voiceStatusChanged(_ v: VoiceStatus?) {
        guard let v, v.available, !v.active, v.message != nil, expanded else { return }
        stop()
    }

    private func start() {
        guard ready, let id = capture.request() else { return }
        voiceError = nil
        Task { [weak self] in
            guard self?.capture.isPending(id) == true else { return }
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard let self, capture.isPending(id) else { return }
            permissionDenied = !allowed
            guard allowed, ready, let connection else { stop(); return }

            // No suspension between checking the request, starting capture and notifying the Mac.
            do {
                try voice.start(id: id, onChunk: { [weak self] chunk in
                    guard let self, capture.isLive(id) else { return }
                    self.connection?.sendVoice(chunk)
                }, interrupted: { [weak self] in
                    guard let self, capture.isLive(id) else { return }
                    stop()
                    voiceError = "Microphone interrupted. Tap the mic to resume."
                })
                guard capture.activate(id) else { voice.stop(); return }
                connection.beginVoice()
            } catch {
                stop()
                voiceError = error.localizedDescription
            }
        }
    }

    private func stop() {
        guard expanded, capture.stop() else { return }
        voice.stop()
        connection?.endVoice()
    }
}
