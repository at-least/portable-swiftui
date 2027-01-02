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
  private var cache: [CacheKey: TextMetrics] = [:]
  private var insertionOrder: [CacheKey] = []
  private var recordedError: (any Error)?

  public init(fonts: FontRegistry, maxEntries: Int = ImpellerTextMeasurer.defaultCacheCapacity) {
    self.fonts = fonts
    self.maxEntries = max(1, maxEntries)
  }

  /// The text's size, where its first line's baseline is drawn (`TextLayout.firstBaseline`), and the cap height of
  /// the first family it is drawn in, which is that of its style's `design` where there is one, and stands for the whole
  /// line where a Latin family is followed by others.
  public func measureMetrics(_ text: String, style: TextStyle, proposedWidth: Double?)
    -> TextMetrics
  {
    let wrapWidth = (proposedWidth.flatMap { $0.isFinite ? max(1, $0) : nil }) ?? 1_000_000
    let key = CacheKey(text: text, style: style, wrapWidthBits: wrapWidth.bitPattern)
    if let cached = cache[key] {
      return cached
    }
    // Of the style's own first family where the design's cannot be had, which the layout then refuses.
    var capHeight = fonts.capHeightRatio(of: style.families.first ?? "") * style.size

    do {
      let drawn = try fonts.families(for: style)
      capHeight = fonts.capHeightRatio(of: drawn.first ?? "") * style.size
      let layout = try TextLayout(text, style: style, width: wrapWidth, fonts: fonts)
      // Round width up to whole points so SceneEncoder never re-wraps from float precision drift.
      let measured = Size(width: layout.width.rounded(.up), height: layout.height)
      let metrics = TextMetrics(
        size: measured,
        // A text of no line, as an empty one, has no baseline: that of a line of the style's size.
        firstBaseline: layout.firstBaseline ?? (style.size * 0.8).rounded(),
        capHeight: capHeight)
      store(metrics, for: key)
      return metrics
    } catch {
      if recordedError == nil {
        recordedError = error
      }
      return TextMetrics(
        size: Size(width: 0, height: style.size),
        firstBaseline: (style.size * 0.8).rounded(),
        capHeight: capHeight)
    }
  }

  /// Clears and rethrows the first text-shaping error recorded since the previous call, if any.
  public func takeError() throws {
    guard let error = recordedError else { return }
    recordedError = nil
    throw error
  }

  private func store(_ metrics: TextMetrics, for key: CacheKey) {
    if cache[key] != nil {
      cache[key] = metrics
      return
    }
    if insertionOrder.count >= maxEntries {
      let evicted = insertionOrder.removeFirst()
      cache.removeValue(forKey: evicted)
    }
    insertionOrder.append(key)
    cache[key] = metrics
  }
}
