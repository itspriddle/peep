import Darwin
import Foundation
import Testing

@testable import PeepCore

@Suite("Shared memory")
struct SharedMemoryTests {
    private func uniqueName() -> String {
        "/peept\(getpid())-\(UInt32.random(in: 0...UInt32.max))"
    }

    @Test("creates an owner-only object holding the bytes, and unlinks it")
    func roundTrip() throws {
        let name = uniqueName()
        let bytes = Data((0..<4096).map { UInt8(truncatingIfNeeded: $0) })
        try SharedMemory.create(name: name, bytes: bytes)
        defer { SharedMemory.unlink(name: name) }
        #expect(SharedMemory.exists(name: name))
        #expect(SharedMemory.read(name: name, count: bytes.count) == bytes)
        #expect(SharedMemory.unlink(name: name))
        #expect(!SharedMemory.exists(name: name))
        #expect(!SharedMemory.unlink(name: name))
    }

    @Test("never replaces an existing object, and refuses bad names")
    func refuses() throws {
        let name = uniqueName()
        try SharedMemory.create(name: name, bytes: Data([1]))
        defer { SharedMemory.unlink(name: name) }
        #expect(throws: SharedMemory.Failure.self) { try SharedMemory.create(name: name, bytes: Data([2])) }
        #expect(SharedMemory.read(name: name, count: 1) == Data([1]))
        #expect(throws: SharedMemory.Failure.self) { try SharedMemory.create(name: "peep", bytes: Data([1])) }
        #expect(throws: SharedMemory.Failure.self) {
            try SharedMemory.create(name: "/" + String(repeating: "p", count: 31), bytes: Data([1]))
        }
    }
}
