import Foundation

/// Runs work on a thread with the stack of a main thread. Apart from Testing, whose Foundation overlay
/// is missing from some toolchains.
func onBigStack(_ work: @escaping @Sendable () -> Void) {
    let done = DispatchSemaphore(value: 0)
    let t = Thread { work(); done.signal() }
    t.stackSize = 16 << 20
    t.start()
    done.wait()
}
