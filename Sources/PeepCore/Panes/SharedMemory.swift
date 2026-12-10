import CPeepSystem
import Darwin
import Foundation

/// POSIX shared memory objects holding pixels for a terminal to read (kitty graphics, `t=s`,
/// M8). The app writes a pane's tiles into them and passes their names to the pane client;
/// the terminal opens one by name, reads it, and unlinks it.
public enum SharedMemory {
    public struct Failure: Error, Equatable, CustomStringConvertible {
        public var description: String
    }

    /// Creates the object `name` (`/` then at most 30 name bytes, `PaneLimits`), owner-only,
    /// holding `bytes`. Fails if `name` exists.
    public static func create(name: String, bytes: Data) throws {
        guard name.utf8.count <= PaneLimits.maximumSharedMemoryName, name.hasPrefix("/") else {
            throw Failure(description: "Bad shared memory name.")
        }
        let descriptor = peep_shm_create(name)
        guard descriptor >= 0 else {
            throw Failure(description: "shm_open: \(String(cString: strerror(errno)))")
        }
        defer { close(descriptor) }
        guard !bytes.isEmpty else {
            return
        }
        guard ftruncate(descriptor, off_t(bytes.count)) == 0 else {
            let message = String(cString: strerror(errno))
            shm_unlink(name)
            throw Failure(description: "ftruncate: \(message)")
        }
        guard let memory = mmap(nil, bytes.count, PROT_READ | PROT_WRITE, MAP_SHARED, descriptor, 0),
            memory != MAP_FAILED
        else {
            let message = String(cString: strerror(errno))
            shm_unlink(name)
            throw Failure(description: "mmap: \(message)")
        }
        bytes.withUnsafeBytes { buffer in
            if let base = buffer.baseAddress {
                memory.copyMemory(from: base, byteCount: buffer.count)
            }
        }
        munmap(memory, bytes.count)
    }

    /// Removes the object `name`; whether it existed.
    @discardableResult
    public static func unlink(name: String) -> Bool {
        shm_unlink(name) == 0
    }

    /// Whether the object `name` exists (for tests and leak checks). Opening it read-only and
    /// closing it again changes nothing.
    public static func exists(name: String) -> Bool {
        let descriptor = peep_shm_open_existing(name)
        guard descriptor >= 0 else {
            return false
        }
        close(descriptor)
        return true
    }

    /// The contents of the object `name`, `count` bytes (for tests).
    public static func read(name: String, count: Int) -> Data? {
        let descriptor = peep_shm_open_existing(name)
        guard descriptor >= 0 else {
            return nil
        }
        defer { close(descriptor) }
        guard let memory = mmap(nil, count, PROT_READ, MAP_SHARED, descriptor, 0), memory != MAP_FAILED else {
            return nil
        }
        defer { munmap(memory, count) }
        return Data(bytes: memory, count: count)
    }
}
