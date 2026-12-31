import Foundation

/// One reference to an Impeller object that must be released on the main thread. impeller.h says of the typography
/// context alone that it is not thread-safe, and of the context, the display list and the texture that they are; of the
/// others it says nothing, so they are taken as not thread-safe.
///
/// A `deinit` runs on whichever thread drops the last reference, so the release goes to the main actor from there.
@safe
final class MainThreadHandle: Sendable {
  nonisolated(unsafe) let pointer: OpaquePointer
  private let release: @Sendable (OpaquePointer) -> Void

  init(_ pointer: OpaquePointer, release: @escaping @Sendable (OpaquePointer) -> Void) {
    unsafe self.pointer = unsafe pointer
    unsafe self.release = unsafe release
  }

  deinit {
    if Thread.isMainThread {
      unsafe release(pointer)
    } else {
      let address = unsafe Int(bitPattern: pointer)
      Task { @MainActor [release = unsafe release] in
        if let pointer = unsafe OpaquePointer(bitPattern: address) { unsafe release(pointer) }
      }
    }
  }
}
