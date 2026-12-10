import Foundation
import PeepCore

/// One pane client's socket (M8, #132): frames in through a `PaneFrameReader`, frames out. Any
/// protocol error (an oversized frame, a message that isn't valid) closes it; so does the
/// client closing its end.
@MainActor
final class PaneConnection {
    private let channel: DispatchIO
    private var reader = PaneFrameReader()
    private(set) var isClosed = false
    private var pendingWrites = 0
    private var closesWhenSent = false

    /// Each message read, in order.
    var onMessage: (@MainActor (PaneMessage) -> Void)?
    /// Called once, when the connection closes (either side).
    var onClose: (@MainActor () -> Void)?

    /// Takes ownership of `descriptor` (a connected stream socket); closes it when done.
    init(descriptor: Int32) {
        channel = DispatchIO(type: .stream, fileDescriptor: descriptor, queue: .main) { _ in
            Darwin.close(descriptor)
        }
        channel.setLimit(lowWater: 1)
    }

    /// Starts reading.
    func start() {
        channel.read(offset: 0, length: Int.max, queue: .main) { [weak self] done, data, error in
            MainActor.assumeIsolated {
                self?.received(data, done: done, error: error)
            }
        }
    }

    func send(_ message: PaneMessage) {
        guard !isClosed else {
            return
        }
        let frame: Data
        do {
            frame = try PaneFrame.encode(message)
        } catch {
            NSLog("peep: pane message not sent: %@", String(describing: error))
            return
        }
        let data = frame.withUnsafeBytes { DispatchData(bytes: $0) }
        pendingWrites += 1
        channel.write(offset: 0, data: data, queue: .main) { [weak self] done, _, error in
            MainActor.assumeIsolated {
                guard let self, done else {
                    return
                }
                self.pendingWrites -= 1
                if error != 0 || (self.closesWhenSent && self.pendingWrites == 0) {
                    self.close()
                }
            }
        }
    }

    /// Closes once every message sent so far is written (so a `failure` reaches the client).
    func closeWhenSent() {
        guard pendingWrites > 0 else {
            close()
            return
        }
        closesWhenSent = true
        onMessage = nil
    }

    func close() {
        guard !isClosed else {
            return
        }
        isClosed = true
        channel.close(flags: .stop)
        let onClose = onClose
        self.onClose = nil
        onMessage = nil
        onClose?()
    }

    private func received(_ data: DispatchData?, done: Bool, error: Int32) {
        guard !isClosed else {
            return
        }
        if let data, !data.isEmpty {
            do {
                for message in try reader.read(Data(data)) {
                    onMessage?(message)
                    if isClosed {
                        return
                    }
                }
            } catch {
                close()
                return
            }
        }
        if done {
            close()
        }
    }
}
