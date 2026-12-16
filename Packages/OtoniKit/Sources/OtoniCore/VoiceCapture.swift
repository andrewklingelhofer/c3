import Foundation

/// A permission reply, interruption or queued buffer belongs to one tap on Talk.
/// Stop invalidates that tap even if the system permission sheet is still open.
public struct VoiceCapture: Equatable {
    private enum State: Equatable {
        case idle, requesting(UUID), live(UUID)
    }
    private var state: State = .idle

    public init() {}

    public var expanded: Bool { state != .idle }

    public mutating func request() -> UUID? {
        guard state == .idle else { return nil }
        let id = UUID()
        state = .requesting(id)
        return id
    }

    public func isPending(_ id: UUID) -> Bool { state == .requesting(id) }
    public func isLive(_ id: UUID) -> Bool { state == .live(id) }

    public mutating func activate(_ id: UUID) -> Bool {
        guard isPending(id) else { return false }
        state = .live(id)
        return true
    }

    /// Only a live session owes the Mac an end message.
    public mutating func stop() -> Bool {
        defer { state = .idle }
        if case .live = state { return true }
        return false
    }
}
