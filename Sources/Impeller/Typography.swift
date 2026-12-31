import CImpeller

/// The fonts that paragraphs are shaped with. impeller.h: "typography contexts are not thread-safe. These must be
/// created, used, and collected on a single thread", which here is the main one.
@MainActor
public final class TypographyContext {
  fileprivate let handle: MainThreadHandle

  /// Reads the machine's font folders too; Impeller has no call for a context without them.
  public init() throws(ImpellerError) {
    unsafe handle = MainThreadHandle(
      try created(ImpellerTypographyContextNew(), by: "ImpellerTypographyContextNew")
    ) {
      unsafe ImpellerTypographyContextRelease($0)
    }
  }

  /// Adds the face to `family`. Faces of several weights are registered under one family, each by a call of its own.
  public func register(_ file: FontFile, family: String) throws(ImpellerError) {
    var mapping = unsafe file.mapping
    let registered = unsafe ImpellerTypographyContextRegisterFont(
      handle.pointer, &mapping, nil, family)
    try succeeded(registered, in: "ImpellerTypographyContextRegisterFont")
  }
}

/// Where a family that no font is registered under is named, Impeller silently takes the machine's own default font.
@MainActor
public final class ParagraphStyle {
  fileprivate let handle: MainThreadHandle

  public init() throws(ImpellerError) {
    unsafe handle = MainThreadHandle(
      try created(ImpellerParagraphStyleNew(), by: "ImpellerParagraphStyleNew")
    ) {
      unsafe ImpellerParagraphStyleRelease($0)
    }
  }

  public func setForeground(_ paint: Paint) {
    unsafe ImpellerParagraphStyleSetForeground(handle.pointer, paint.handle.pointer)
  }

  public func setBackground(_ paint: Paint) {
    unsafe ImpellerParagraphStyleSetBackground(handle.pointer, paint.handle.pointer)
  }

  public func setFontFamily(_ family: String) {
    unsafe ImpellerParagraphStyleSetFontFamily(handle.pointer, family)
  }

  public func setFontSize(_ size: Float) {
    unsafe ImpellerParagraphStyleSetFontSize(handle.pointer, size)
  }

  public func setFontWeight(_ weight: FontWeight) {
    unsafe ImpellerParagraphStyleSetFontWeight(handle.pointer, weight.c)
  }

  /// The height of a line as a multiple of the font size.
  public func setLineHeight(_ multiple: Float) {
    unsafe ImpellerParagraphStyleSetHeight(handle.pointer, multiple)
  }

  public func setAlignment(_ alignment: TextAlignment) {
    unsafe ImpellerParagraphStyleSetTextAlignment(handle.pointer, alignment.c)
  }

  public func setDirection(_ direction: WritingDirection) {
    let c = direction == .leftToRight ? kImpellerTextDirectionLTR : kImpellerTextDirectionRTL
    unsafe ImpellerParagraphStyleSetTextDirection(handle.pointer, c)
  }

  public func setMaxLines(_ count: Int) {
    unsafe ImpellerParagraphStyleSetMaxLines(handle.pointer, UInt32(count))
  }

  public func setLocale(_ locale: String) {
    unsafe ImpellerParagraphStyleSetLocale(handle.pointer, locale)
  }

  public func setEllipsis(_ ellipsis: String) {
    unsafe ImpellerParagraphStyleSetEllipsis(handle.pointer, ellipsis)
  }

  /// Additional horizontal space (in points; may be negative) placed between adjacent glyphs.
  public func setLetterSpacing(_ spacing: Double) {
    unsafe ImpellerParagraphStyleSetLetterSpacing(handle.pointer, spacing)
  }
}

@MainActor
public final class ParagraphBuilder {
  private let handle: MainThreadHandle

  public init(_ context: TypographyContext) throws(ImpellerError) {
    let pointer = unsafe ImpellerParagraphBuilderNew(context.handle.pointer)
    unsafe handle = MainThreadHandle(try created(pointer, by: "ImpellerParagraphBuilderNew")) {
      unsafe ImpellerParagraphBuilderRelease($0)
    }
  }

  public func pushStyle(_ style: ParagraphStyle) {
    unsafe ImpellerParagraphBuilderPushStyle(handle.pointer, style.handle.pointer)
  }

  public func popStyle() { unsafe ImpellerParagraphBuilderPopStyle(handle.pointer) }

  public func addText(_ text: String) {
    let bytes = Array(text.utf8)
    unsafe ImpellerParagraphBuilderAddText(handle.pointer, bytes, UInt32(bytes.count))
  }

  public func build(width: Float) throws(ImpellerError) -> Paragraph {
    let pointer = unsafe ImpellerParagraphBuilderBuildParagraphNew(handle.pointer, width)
    return unsafe Paragraph(
      MainThreadHandle(try created(pointer, by: "ImpellerParagraphBuilderBuildParagraphNew")) {
        unsafe ImpellerParagraphRelease($0)
      })
  }
}
