import Foundation
import Dispatch

/// Says something while a slow step runs: after `after` seconds the first time, then every `every` seconds – until
/// `stop()`. A step that ends sooner says nothing. `emit` runs on a background queue and gets the seconds since start.
public final class SlowNotice: @unchecked Sendable {
    /// `stopped` and `timer` are only touched on this queue (and in `deinit`, when nothing else can).
    private let queue = DispatchQueue(label: "relaybox.slow-notice")
    private var timer: DispatchSourceTimer?
    private var stopped = false

    public init(after: TimeInterval = 2, every: TimeInterval = 10, emit: @escaping @Sendable (_ seconds: Int) -> Void) {
        let begin = DispatchTime.now()
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: begin + after, repeating: every)
        t.setEventHandler { [weak self] in
            guard let self, !self.stopped else { return }
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - begin.uptimeNanoseconds) / 1_000_000_000
            emit(Int(elapsed.rounded()))
        }
        timer = t
        t.resume()
    }

    /// Ends the notice; may be called more than once. Waits for an `emit` that is running right now, so nothing is
    /// said after `stop()` returns. Must not be called from inside `emit`.
    public func stop() {
        queue.sync {
            guard !stopped else { return }
            stopped = true
            timer?.cancel()
            timer = nil
        }
    }

    deinit {
        timer?.cancel()
    }
}

/// The words for a slow read of the pool (a sync folder that still downloads its files), for `rb` and the cockpit.
public enum PoolLoadNotice {
    /// The first line, after two seconds.
    public static let first = "Lese den Pool … Das dauert, wenn der Sync-Ordner Dateien erst herunterladen muss "
        + "(z. B. iCloud Drive auf einem frisch verbundenen Rechner)."

    /// Every ten seconds after that.
    public static func later(seconds: Int) -> String { "… lese weiter (\(seconds) s)" }

    /// The cockpit's bottom line: one line that keeps the explanation and counts the seconds.
    public static func statusLine(seconds: Int) -> String {
        "Lese den Pool (\(seconds) s) … Das dauert, wenn der Sync-Ordner Dateien erst herunterladen muss "
            + "(z. B. iCloud Drive auf einem frisch verbundenen Rechner)."
    }
}
