// Queue contention microbenchmark. No Accessibility, desktop or network access.
import Foundation

@main
struct StopBenchmark {
    static func main() throws {
        let samples = max(1, Int(CommandLine.arguments.dropFirst().first ?? "") ?? 20)
        let queue = DispatchQueue(label: "otoni.benchmark", qos: .userInteractive)
        let text = String(repeating: "a", count: 4096)
        var results = [String: [Double]]()
        for mode in ["blocking", "scheduled"] {
            var durations = [Double]()
            for _ in 0..<samples {
                let first = DispatchSemaphore(value: 0)
                let stopped = DispatchSemaphore(value: 0)
                let sequencer = InputSequencer(schedule: { ms, work in
                    queue.asyncAfter(deadline: .now() + .milliseconds(ms)) { work() }
                }, emit: { output in
                    switch output {
                    case .unicode: first.signal()
                    case .event(.action(.stopAgent)): stopped.signal()
                    default: break
                    }
                })
                queue.async {
                    if mode == "blocking" {
                        // Reproduce c8ee724's 4 ms wait per 16 UTF-16 units.
                        for i in stride(from: 0, to: text.utf16.count, by: 16) {
                            if i == 0 { first.signal() }
                            Thread.sleep(forTimeInterval: 0.004)
                        }
                    } else {
                        sequencer.submit(.text(text, method: .type, submit: false))
                    }
                }
                precondition(first.wait(timeout: .now() + 5) == .success)
                let start = DispatchTime.now().uptimeNanoseconds
                queue.async { sequencer.submit(.action(.stopAgent)) }
                precondition(stopped.wait(timeout: .now() + 5) == .success)
                durations.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            }
            let sorted = durations.sorted()
            results[mode + "_ms"] = durations
            results[mode + "_p50_p95_max_ms"] = [0.5, 0.95, 1].map { sorted[Int(ceil($0 * Double(samples))) - 1] }
        }
        print(String(decoding: try JSONEncoder().encode(results), as: UTF8.self))
    }
}
