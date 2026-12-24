import Darwin
import Foundation

extension Data {
    /// Overwrites the bytes with zeros using `memset_s`, which the optimizer may not remove.
    /// Best effort: copies made earlier by the runtime are not reachable from here.
    public mutating func wipe() {
        withUnsafeMutableBytes { buffer in
            if let base = buffer.baseAddress { _ = memset_s(base, buffer.count, 0, buffer.count) }
        }
    }
}

extension Array where Element == UInt8 {
    mutating func wipe() {
        withUnsafeMutableBytes { buffer in
            if let base = buffer.baseAddress { _ = memset_s(base, buffer.count, 0, buffer.count) }
        }
    }
}

/// A fixed-size secret buffer that is locked into RAM (`mlock`, so it is never swapped out)
/// and zeroed when released.
public final class SecureBytes: @unchecked Sendable {
    public let count: Int
    private let storage: UnsafeMutableRawPointer
    /// False when the OS refused `mlock` (resource limit). The buffer still works, unlocked.
    public let isLocked: Bool

    public init(copying data: Data) {
        let size = data.count
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: max(size, 1), alignment: 16)
        data.withUnsafeBytes { source in
            if let base = source.baseAddress { buffer.copyMemory(from: base, byteCount: size) }
        }
        count = size
        storage = buffer
        isLocked = mlock(buffer, max(size, 1)) == 0
    }

    public func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        try body(UnsafeRawBufferPointer(start: storage, count: count))
    }

    deinit {
        _ = memset_s(storage, max(count, 1), 0, max(count, 1))
        if isLocked { munlock(storage, max(count, 1)) }
        storage.deallocate()
    }
}

/// Process-level protections against other processes reading secrets from this one.
public enum ProcessHardening {
    private static let denyAttach: CInt = 31 // PT_DENY_ATTACH from <sys/ptrace.h>

    /// Disables core dumps and refuses debugger attachment. Call once at startup of release builds.
    @discardableResult
    public static func apply() -> Bool {
        var noCore = rlimit(rlim_cur: 0, rlim_max: 0)
        let coreOff = setrlimit(RLIMIT_CORE, &noCore) == 0
        return coreOff && denyDebugger()
    }

    private static func denyDebugger() -> Bool {
        typealias PtraceFunction = @convention(c) (CInt, pid_t, UnsafeMutableRawPointer?, CInt) -> CInt
        guard let handle = dlopen(nil, RTLD_NOW), let symbol = dlsym(handle, "ptrace") else { return false }
        let ptrace = unsafeBitCast(symbol, to: PtraceFunction.self)
        return ptrace(denyAttach, 0, nil, 0) == 0
    }
}
