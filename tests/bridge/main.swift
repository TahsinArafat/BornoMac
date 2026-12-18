import Dispatch
import Foundation

// Synthetic warm bridge baseline: Rust reducer + ABI + Swift UTF-8 copy.
// Excludes NSEvent, host IPC, drawing, startup, and memory claims.
let examples: [(String, String)] = [
    ("ami", "আমি"), ("bangla", "বাংলা"), ("bhalO", "ভালো"),
    ("machi", "মাছি"), ("nodI", "নদী"), ("shanti", "শান্তি"),
    ("kkhoma", "ক্ষমা"), ("jNGan", "জ্ঞান"), ("sthan", "স্থান"),
    ("baRi", "বাড়ি"), ("amar", "আমার"), ("kemon", "কেমন")
]
let corpus: [(BornoKey, String?)] = examples.flatMap { input, expected in
    input.map { (.text(String($0)), nil) } + [(.enter, expected)]
}
let rounds = 300
let trials = 5
guard let bridge = BornoBridge() else { fatalError("Bridge initialization failed") }

func measure(rounds: Int, record: Bool) -> [UInt64] {
    var times: [UInt64] = []
    if record { times.reserveCapacity(rounds * corpus.count) }
    for _ in 0..<rounds {
        for (key, expected) in corpus {
            let before = DispatchTime.now().uptimeNanoseconds
            let result = bridge.step(key)
            let duration = DispatchTime.now().uptimeNanoseconds - before
            guard let result, result.consumed, !result.text.isEmpty else {
                fatalError("Unexpected edit")
            }
            if let expected { precondition(result.text == expected, "Incorrect timed result") }
            if record { times.append(duration) }
        }
    }
    return times
}

func quantile(_ sorted: [UInt64], _ percentile: Double) -> Double {
    let index = max(0, Int((Double(sorted.count) * percentile).rounded(.up)) - 1)
    return Double(sorted[index]) / 1_000
}

_ = measure(rounds: 60, record: false)
let runs = (0..<trials).map { _ in measure(rounds: rounds, record: true) }
let pooled = runs.flatMap { $0 }.sorted()
for (i, times) in runs.enumerated() {
    let ordered = times.sorted()
    print(String(format: "Trial %d: %d keys; p50 %.3f / p95 %.3f / p99 %.3f µs",
                 i + 1, ordered.count, quantile(ordered, 0.50), quantile(ordered, 0.95), quantile(ordered, 0.99)))
}
print(String(format: "Warm Rust + Swift ABI bridge only: %d keys; p50 %.3f / p95 %.3f / p99 %.3f µs",
             pooled.count, quantile(pooled, 0.50), quantile(pooled, 0.95), quantile(pooled, 0.99)))
