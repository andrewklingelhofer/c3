import Foundation

public struct SessionPolicy {
    public init() {}
    public private(set) var retries = 0
    public mutating func recovered() { retries = 0 }

    /// Only arm after a previously authenticated session loses transport.
    /// The caller cancels retries on an explicit exit or authentication failure.
    public mutating func retryDelay() -> Double? {
        let delays = [0.15, 0.4, 0.9, 1.8, 3.6]
        guard retries < delays.count else { return nil }
        defer { retries += 1 }
        return delays[retries]
    }

}

/// Coalesce only adjacent motion. Button edges and all other events are barriers.
public struct MotionBatch {
    private var move: InputEvent?
    private var dx = 0.0
    private var dy = 0.0
    public init() {}

    public mutating func append(_ event: InputEvent) -> [InputEvent] {
        switch event {
        case .pointerMove:
            let ready = dx != 0 || dy != 0 ? flush() : []
            move = event
            return ready
        case .scroll(let x, let y):
            dx += x
            dy += y
            return []
        default:
            return flush() + [event]
        }
    }

    public mutating func flush() -> [InputEvent] {
        var ready: [InputEvent] = []
        if let move { ready.append(move) }
        if dx != 0 || dy != 0 { ready.append(.scroll(dx: dx, dy: dy)) }
        self = MotionBatch()
        return ready
    }
}

/// Conservative video pacing. Use a filtered ACK time and hysteresis, leaving
/// the requested bitrate and frame window as hard upper bounds.
public struct VideoPacing {
    public private(set) var kbps: Int
    public private(set) var window: Int
    private let ceiling: Int
    private let maxWindow: Int
    private var baseline = Double.infinity
    private var smoothed = 0.0
    private var samples = 0

    public init(kbps: Int, window: Int) {
        ceiling = max(1, kbps)
        maxWindow = max(1, window)
        self.kbps = ceiling
        self.window = maxWindow
    }

    public mutating func observe(milliseconds ms: Double, fps: Double) {
        guard ms.isFinite, ms > 0, fps.isFinite, fps > 0 else { return }
        baseline = min(baseline, ms)
        smoothed = samples == 0 ? ms : 0.85 * smoothed + 0.15 * ms
        samples += 1
        guard samples.isMultiple(of: 30) else { return }
        let floor = min(ceiling, 600)
        if smoothed > baseline * 1.5 + 25 {
            kbps = max(floor, kbps * 4 / 5)
        } else if smoothed < baseline * 1.15 + 15 {
            kbps = min(ceiling, kbps + max(1, ceiling / 20))
        }
        window = min(maxWindow, max(2, Int(ceil(min(60, baseline * fps / 1000))) + 1))
    }
}
