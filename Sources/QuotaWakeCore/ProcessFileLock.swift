import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(WinSDK)
import WinSDK
#endif

#if !os(Windows)
@_silgen_name("flock")
private func systemFlock(_ descriptor: Int32, _ operation: Int32) -> Int32
#endif

/// Kernel-owned lock: process exit releases ownership, including after a crash.
/// The lock file must remain in place; deleting it would allow two lock inodes.
public final class ProcessFileLock {
    private let file: URL
    #if os(Windows)
    private var handle: HANDLE?
    #else
    private var descriptor: Int32 = -1
    #endif

    public init(file: URL) { self.file = file }
    deinit { release() }

    public func acquire() throws -> Bool {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(Windows)
        if handle != nil { return false }
        let opened = Array(file.path.utf16) + [0]
        let result = opened.withUnsafeBufferPointer {
            CreateFileW($0.baseAddress, DWORD(GENERIC_READ | GENERIC_WRITE), 0, nil, DWORD(OPEN_ALWAYS), DWORD(FILE_ATTRIBUTE_NORMAL), nil)
        }
        guard let result, result != INVALID_HANDLE_VALUE else { return false }
        handle = result
        return true
        #else
        if descriptor >= 0 { return false }
        let fd = open(file.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        guard systemFlock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return false
        }
        descriptor = fd
        return true
        #endif
    }

    public func release() {
        #if os(Windows)
        if let handle { CloseHandle(handle); self.handle = nil }
        #else
        if descriptor >= 0 {
            _ = systemFlock(descriptor, LOCK_UN)
            close(descriptor)
            descriptor = -1
        }
        #endif
    }
}
