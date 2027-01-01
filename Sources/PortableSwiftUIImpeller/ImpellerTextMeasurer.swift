public import PortableSwiftUI

/// Bridges `PortableSwiftUI`'s pure-Swift `TextMeasurer` protocol to Impeller's `TextLayout` shaper
/// with a bounded cache and explicit error reporting via `takeError()`.
@MainActor
public final class ImpellerTextMeasurer: TextMeasurer {
  private struct CacheKey: Hashable {
    let text: String
    let style: TextStyle
    let wrapWidthBits: UInt64
  }

  public static let defaultCacheCapacity = 256

  private let fonts: FontRegistry
  private let maxEntries: Int
  private var cache: [CacheKey: Size] = [:]
  private var insertionOrder: [CacheKey] = []
  private var recordedError: (any Error)?

  public init(fonts: FontRegistry, maxEntries: Int = ImpellerTextMeasurer.defaultCacheCapacity) {
    self.fonts = fonts
    self.maxEntries = max(1, maxEntries)
  }

  public func measure(_ text: String, style: TextStyle, proposedWidth: Double?) -> Size {
    let wrapWidth = (proposedWidth.flatMap { $0.isFinite ? max(1, $0) : nil }) ?? 1_000_000
    let key = CacheKey(text: text, style: style, wrapWidthBits: wrapWidth.bitPattern)
    if let cached = cache[key] {
      return cached
    }

    do {
      let layout = try TextLayout(text, style: style, width: wrapWidth, fonts: fonts)
      // Round width up to whole points so SceneEncoder never re-wraps from float precision drift.
      let measured = Size(width: layout.width.rounded(.up), height: layout.height)
      store(measured, for: key)
      return measured
    } catch {
      if recordedError == nil {
        recordedError = error
      }
      return Size(width: 0, height: style.size)
    }
  }

  /// Clears and rethrows the first text-shaping error recorded since the previous call, if any.
  public func takeError() throws {
    guard let error = recordedError else { return }
    recordedError = nil
    throw error
  }

  private func store(_ size: Size, for key: CacheKey) {
    if cache[key] != nil {
      cache[key] = size
      return
    }
    if insertionOrder.count >= maxEntries {
      let evicted = insertionOrder.removeFirst()
      cache.removeValue(forKey: evicted)
    }
    insertionOrder.append(key)
    cache[key] = size
  }
}
