import Darwin
import Foundation
import PeepCore

/// The shared memory objects a pane's tiles are in (M8, #132). The terminal unlinks one when it
/// reads it; one it never reads (the pane closed, the terminal refused it) is unlinked here
/// after `lifetime`, and every one still tracked when the pane ends.
@MainActor
final class PaneTileStore {
    /// How long a tile waits for the terminal.
    let lifetime: Duration
    private var created: [String: ContinuousClock.Instant] = [:]
    private var sweep: Task<Void, Never>?
    /// Numbers every tile name in this process: `/peep<pid>-<n>`.
    private static var counter = 0

    init(lifetime: Duration = .seconds(30)) {
        self.lifetime = lifetime
    }

    /// The names not yet unlinked here (for tests).
    var names: Set<String> { Set(created.keys) }

    /// Writes `bytes` to a new object and returns its name.
    func store(_ bytes: Data) throws -> String {
        Self.counter += 1
        let name = "/peep\(getpid())-\(Self.counter)"
        try SharedMemory.create(name: name, bytes: bytes)
        created[name] = .now
        scheduleSweep()
        return name
    }

    /// Unlinks every tracked object (the pane ended).
    func removeAll() {
        sweep?.cancel()
        sweep = nil
        for name in created.keys {
            SharedMemory.unlink(name: name)
        }
        created.removeAll()
    }

    /// Unlinks the objects older than `lifetime`.
    func removeExpired(now: ContinuousClock.Instant = .now) {
        for (name, date) in created where now - date >= lifetime {
            SharedMemory.unlink(name: name)
            created[name] = nil
        }
    }

    private func scheduleSweep() {
        guard sweep == nil else {
            return
        }
        let lifetime = lifetime
        sweep = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: lifetime)
                guard let self, !Task.isCancelled else {
                    return
                }
                removeExpired()
                if created.isEmpty {
                    sweep = nil
                    return
                }
            }
        }
    }
}
