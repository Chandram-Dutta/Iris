import Foundation

/// A mutual-exclusion lock that is a no-op on WASI, where the runtime is
/// single-threaded and Foundation's NSLock is unavailable.
struct PlatformLock: @unchecked Sendable {
    #if os(WASI)
        init() {}
        func lock() {}
        func unlock() {}
    #else
        private let inner = NSLock()
        init() {}
        func lock() { inner.lock() }
        func unlock() { inner.unlock() }
    #endif
}
