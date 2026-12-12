import Foundation

@testable import PeepApp

/// `rex` answering from fixtures, with an events stream the test drives.
final class FakeRexRunner: RexRunning, @unchecked Sendable {
    private let lock = NSLock()
    private var view: Data?
    private var sizes: [String: Data] = [:]
    private var calls: [[String]] = []
    private var streams: [AsyncStream<Data>.Continuation] = []
    private var stopped = 0
    private var installed = true

    func setView(_ data: Data?) {
        lock.withLock { view = data }
    }

    func setSize(_ data: Data?, for block: String) {
        lock.withLock { sizes[block] = data }
    }

    /// Whether `isInstalled()` says there's a `rex` (when runs fail).
    func setInstalled(_ value: Bool) {
        lock.withLock { installed = value }
    }

    func isInstalled() async -> Bool {
        lock.withLock { installed }
    }

    var callCount: Int { lock.withLock { calls.count } }
    /// Every run's arguments, in order.
    var runs: [[String]] { lock.withLock { calls } }
    var eventsStarted: Int { lock.withLock { streams.count } }
    var eventsStopped: Int { lock.withLock { stopped } }

    func send(_ line: String) {
        lock.withLock { streams.last }?.yield(Data(line.utf8))
    }

    func endEvents() {
        lock.withLock { streams.last }?.finish()
    }

    func run(_ arguments: [String], timeout: Duration) async -> Data? {
        lock.withLock {
            calls.append(arguments)
            if arguments.starts(with: ["api", "call", "session.view"]) {
                return view
            }
            if let index = arguments.firstIndex(of: "-b"), index + 1 < arguments.count {
                return sizes[arguments[index + 1]]
            }
            return nil
        }
    }

    func events() -> AsyncStream<Data> {
        AsyncStream { continuation in
            continuation.onTermination = { [weak self] _ in
                self?.lock.withLock { self?.stopped += 1 }
            }
            lock.withLock { streams.append(continuation) }
        }
    }
}
