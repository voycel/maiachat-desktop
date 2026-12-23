import Foundation

/// Classify stderr without ever persisting the line, a prompt or a filename.
struct MLXStartupFailure: Error, Sendable {
    let code: Int32
    let stage: String
    let reason: Reason?
    enum Reason: String, Sendable {
        case memory = "out of memory", dependency = "missing dependency", weights = "missing model file"
        case temporary = "resource temporarily unavailable", metal = "Metal initialisation failed"
        static func parse(_ text: String) -> Self? {
            let s = text.lowercased()
            if s.contains("out of memory") || s.contains("outofmemory") { return .memory }
            if s.contains("modulenotfounderror") || s.contains("importerror:") { return .dependency }
            if s.contains("filenotfounderror") || s.contains("no such file or directory") { return .weights }
            if s.contains("temporarily unavailable") || s.contains("timed out") { return .temporary }
            if s.contains("metal") && s.contains("failed") { return .metal }
            return nil
        }
    }

    var retryable: Bool {
        ![.memory, .dependency, .weights].contains(reason) &&
            (stage.isEmpty || stage == "Loading T5 encoder")
    }

    static func run(sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
                    attempt: () async throws -> Void) async throws {
        for index in 0...2 {
            try Task.checkCancellation()
            do { try await attempt(); return }
            catch let failure as Self {
                try Task.checkCancellation()
                guard index < 2, failure.retryable else {
                    let stage = failure.stage.isEmpty ? "startup" : failure.stage
                    let detail = failure.reason.map { " · " + $0.rawValue } ?? ""
                    throw MediaFailure("mlx-video stopped during \(stage) (exit \(failure.code)\(detail), attempt \(index + 1)). Check the engine and model in Media Engines.")
                }
                try await sleep(.seconds(1 << index))
            }
        }
    }
}
