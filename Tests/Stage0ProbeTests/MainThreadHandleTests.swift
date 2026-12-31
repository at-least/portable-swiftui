import Dispatch
import Testing

@testable import Impeller

/// Impeller's typography context may be released where the main actor runs alone.
struct MainThreadHandleTests {
  /// It asks the queue and not the thread, as a test runner on Linux serves the main queue from any thread.
  @Test func aHandleDroppedElsewhereIsReleasedOnTheMainActor() async throws {
    let mark = DispatchSpecificKey<Bool>()
    DispatchQueue.main.setSpecific(key: mark, value: true)
    let (releases, release) = AsyncStream.makeStream(of: Bool.self)
    let isDroppedOnMain = await Task.detached {
      let memory = UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1)
      let handle = unsafe MainThreadHandle(OpaquePointer(memory)) { pointer in
        unsafe UnsafeMutableRawPointer(pointer).deallocate()
        release.yield(DispatchQueue.getSpecific(key: mark) == true)
      }
      return withExtendedLifetime(handle) { DispatchQueue.getSpecific(key: mark) == true }
    }.value
    #expect(!isDroppedOnMain)
    var iterator = releases.makeAsyncIterator()
    #expect(await iterator.next() == true)
  }
}
