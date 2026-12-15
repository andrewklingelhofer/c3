import Foundation

/// Debug-only startup/hang diagnostics. Enable with OTONI_PERF=1; writes to /tmp/otoni-perf.log.
enum Perf {
    static let enabled: Bool = {
        #if DEBUG
        return ProcessInfo.processInfo.environment["OTONI_PERF"] != nil
        #else
        return false
        #endif
    }()

    private static let start = Date()
    private static let lock = NSLock()
    nonisolated(unsafe) private static var phase = "idle"

    @discardableResult
    static func measure<T>(_ label: String, _ body: () throws -> T) rethrows -> T {
        guard enabled else { return try body() }
        let t = Date()
        let previous = lock.withLock { () -> String in let p = phase; phase = label; return p }
        defer {
            lock.withLock { phase = previous }
            let ms = Date().timeIntervalSince(t) * 1000
            if ms > 20 { log(String(format: "%@ took %.0f ms%@", label, ms, Thread.isMainThread ? " (main)" : "")) }
        }
        return try body()
    }

    static func log(_ s: String) {
        guard enabled else { return }
        let line = String(format: "%7.3fs  %@\n", Date().timeIntervalSince(start), s)
        lock.withLock {
            if let h = FileHandle(forWritingAtPath: "/tmp/otoni-perf.log") {
                h.seekToEndOfFile()
                h.write(Data(line.utf8))
                try? h.close()
            } else {
                FileManager.default.createFile(atPath: "/tmp/otoni-perf.log", contents: Data(line.utf8))
            }
        }
    }

    /// Pings the main thread every 100 ms and logs stalls longer than 200 ms with the phase that was active.
    static func startWatchdog() {
        guard enabled else { return }
        try? FileManager.default.removeItem(atPath: "/tmp/otoni-perf.log")
        log("watchdog started")
        Thread.detachNewThread {
            while true {
                let sem = DispatchSemaphore(value: 0)
                let sent = Date()
                DispatchQueue.main.async { sem.signal() }
                if sem.wait(timeout: .now() + 0.2) == .timedOut {
                    let during = lock.withLock { phase }
                    sem.wait()
                    log(String(format: "MAIN THREAD STALLED %.0f ms (phase: %@)", Date().timeIntervalSince(sent) * 1000, during))
                }
                Thread.sleep(forTimeInterval: 0.1)
            }
        }
    }
}
