public import SwiftOneUI

/// Maps Win32 virtual key codes (`VK_*`) to `SwiftOneUIPlatform.Key`.
public enum Win32KeyMapping: Sendable {
  public static let vkBack: UInt32 = 0x08
  public static let vkTab: UInt32 = 0x09
  public static let vkReturn: UInt32 = 0x0D
  public static let vkEscape: UInt32 = 0x1B
  public static let vkSpace: UInt32 = 0x20
  public static let vkPrior: UInt32 = 0x21
  public static let vkNext: UInt32 = 0x22
  public static let vkEnd: UInt32 = 0x23
  public static let vkHome: UInt32 = 0x24
  public static let vkLeft: UInt32 = 0x25
  public static let vkUp: UInt32 = 0x26
  public static let vkRight: UInt32 = 0x27
  public static let vkDown: UInt32 = 0x28
  public static let vkDelete: UInt32 = 0x2E
  public static let vkA: UInt32 = 0x41
  public static let vkC: UInt32 = 0x43
  public static let vkV: UInt32 = 0x56
  public static let vkX: UInt32 = 0x58
  public static let vkZ: UInt32 = 0x5A

  public static func key(forVirtualKey virtualKey: UInt32) -> Key? {
    switch virtualKey {
    case vkLeft: .left
    case vkRight: .right
    case vkUp: .up
    case vkDown: .down
    case vkHome: .home
    case vkEnd: .end
    case vkPrior: .pageUp
    case vkNext: .pageDown
    case vkBack: .backspace
    case vkDelete: .delete
    case vkReturn: .enter
    case vkEscape: .escape
    case vkTab: .tab
    case vkSpace: .space
    case vkA: .a
    case vkC: .c
    case vkV: .v
    case vkX: .x
    case vkZ: .z
    default: nil
    }
  }
}

/// Maps `WindowChromeLayout` hit-testing in logical points to Win32 `WM_NCHITTEST` codes.
public enum Win32HitTestMapping: Sendable {
  public static let htClient: Int32 = 1
  public static let htCaption: Int32 = 2
  public static let htLeft: Int32 = 10
  public static let htRight: Int32 = 11
  public static let htTop: Int32 = 12
  public static let htTopLeft: Int32 = 13
  public static let htTopRight: Int32 = 14
  public static let htBottom: Int32 = 15
  public static let htBottomLeft: Int32 = 16
  public static let htBottomRight: Int32 = 17

  public static func hitTestCode(at point: Point, in layout: WindowChromeLayout) -> Int32 {
    switch layout.hitTest(point) {
    case .resize(let edge):
      switch edge {
      case .left: htLeft
      case .right: htRight
      case .top: htTop
      case .topLeft: htTopLeft
      case .topRight: htTopRight
      case .bottom: htBottom
      case .bottomLeft: htBottomLeft
      case .bottomRight: htBottomRight
      }
    case .trafficLight:
      // Return HTCLIENT so close, minimize, and zoom clicks arrive as client mouse events.
      htClient
    case .titlebar:
      htCaption
    case .content:
      htClient
    }
  }

  public static func hitTestCode(at point: Point, windowSize: Size, state: WindowChromeState)
    -> Int32
  {
    hitTestCode(at: point, in: WindowChromeLayout(windowSize: windowSize, state: state))
  }
}

/// Stateful UTF-16 `WM_CHAR` code-unit assembler that combines surrogate pairs and discards orphaned surrogates.
public struct Win32SurrogateAssembler: Hashable, Sendable {
  private var pendingHighSurrogate: UInt16?

  public init() {}

  public var hasPendingHighSurrogate: Bool {
    pendingHighSurrogate != nil
  }

  /// Feeds one UTF-16 code unit from `WM_CHAR` and returns the decoded scalar string once complete.
  public mutating func feed(_ codeUnit: UInt16) -> String? {
    if (0xD800...0xDBFF).contains(codeUnit) {
      pendingHighSurrogate = codeUnit
      return nil
    }
    if (0xDC00...0xDFFF).contains(codeUnit) {
      guard let high = pendingHighSurrogate else {
        return nil
      }
      pendingHighSurrogate = nil
      let scalarValue = 0x10000 + ((UInt32(high) - 0xD800) << 10) + (UInt32(codeUnit) - 0xDC00)
      guard let scalar = UnicodeScalar(scalarValue) else {
        return nil
      }
      return String(scalar)
    }
    pendingHighSurrogate = nil
    guard let scalar = UnicodeScalar(codeUnit) else {
      return nil
    }
    return String(scalar)
  }

  public mutating func reset() {
    pendingHighSurrogate = nil
  }
}
