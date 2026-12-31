import CImpeller

public struct Point: Hashable, Sendable {
  public var x: Float
  public var y: Float

  public init(x: Float, y: Float) {
    self.x = x
    self.y = y
  }

  var c: ImpellerPoint { ImpellerPoint(x: x, y: y) }
}

public struct Rect: Hashable, Sendable {
  public var x: Float
  public var y: Float
  public var width: Float
  public var height: Float

  public init(x: Float, y: Float, width: Float, height: Float) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  init(_ c: ImpellerRect) { self.init(x: c.x, y: c.y, width: c.width, height: c.height) }

  var c: ImpellerRect { ImpellerRect(x: x, y: y, width: width, height: height) }
}

/// A size in physical pixels.
public struct PixelSize: Hashable, Sendable {
  public var width: Int
  public var height: Int

  public init(width: Int, height: Int) {
    self.width = width
    self.height = height
  }

  var c: ImpellerISize { ImpellerISize(width: Int64(width), height: Int64(height)) }
}

/// An sRGB color, its red, green and blue not multiplied by its alpha.
public struct Color: Hashable, Sendable {
  public var red: Float
  public var green: Float
  public var blue: Float
  public var alpha: Float

  public init(red: Float, green: Float, blue: Float, alpha: Float = 1) {
    self.red = red
    self.green = green
    self.blue = blue
    self.alpha = alpha
  }

  var c: ImpellerColor {
    ImpellerColor(
      red: red, green: green, blue: blue, alpha: alpha, color_space: kImpellerColorSpaceSRGB)
  }
}

/// A half-open range of UTF-16 code units, the unit in which every paragraph function counts.
public struct UTF16Range: Hashable, Sendable {
  public var start: Int
  public var end: Int

  public init(start: Int, end: Int) {
    self.start = start
    self.end = end
  }
}

public enum FontWeight: Int, CaseIterable, Sendable {
  case thin = 100
  case extraLight = 200
  case light = 300
  case regular = 400
  case medium = 500
  case semibold = 600
  case bold = 700
  case extraBold = 800
  case black = 900

  var c: ImpellerFontWeight {
    switch self {
    case .thin: kImpellerFontWeight100
    case .extraLight: kImpellerFontWeight200
    case .light: kImpellerFontWeight300
    case .regular: kImpellerFontWeight400
    case .medium: kImpellerFontWeight500
    case .semibold: kImpellerFontWeight600
    case .bold: kImpellerFontWeight700
    case .extraBold: kImpellerFontWeight800
    case .black: kImpellerFontWeight900
    }
  }
}

public enum WritingDirection: Sendable {
  case leftToRight
  case rightToLeft
}

public enum TextAlignment: Sendable {
  case start
  case center
  case end

  var c: ImpellerTextAlignment {
    switch self {
    case .start: kImpellerTextAlignmentStart
    case .center: kImpellerTextAlignmentCenter
    case .end: kImpellerTextAlignmentEnd
    }
  }
}
