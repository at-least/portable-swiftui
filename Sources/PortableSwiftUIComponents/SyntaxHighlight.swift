public import PortableSwiftUI

/// A colored, and optionally weighted, part of one line of a `TextEditor`.
public struct TextHighlightSpan: Hashable, Sendable {
  /// UTF-8 byte offsets **within the single line** handed to the highlighter (not within the whole text), the line
  /// without its line break. Offsets outside the line are cut to it, and an offset inside a character takes that whole
  /// character into the span.
  public var range: Range<Int>
  public var color: Color
  /// The weight of the span's characters; `nil` for the editor's own.
  public var weight: FontWeight?

  public init(range: Range<Int>, color: Color, weight: FontWeight? = nil) {
    self.range = range
    self.color = color
    self.weight = weight
  }
}

/// The spans of one line of a `TextEditor`, which hands it each line it draws, without the line break. It is asked only
/// for the lines in view and the caret's, and again on each draw, so it is to be quick. Where spans overlap, the one
/// that comes later in the array wins.
public typealias TextSyntaxHighlighter = @Sendable (String) -> [TextHighlightSpan]

private struct TextEditorSyntaxHighlighterKey: EnvironmentKey {
  static var defaultValue: TextSyntaxHighlighter? { nil }
}

private struct TextEditorShowsLineNumbersKey: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  /// What colors the lines of the `TextEditor` views of this subtree; `nil`, the default, for plain text. A disabled
  /// editor draws plain text whatever it is.
  public var textEditorSyntaxHighlighter: TextSyntaxHighlighter? {
    get { self[TextEditorSyntaxHighlighterKey.self] }
    set { self[TextEditorSyntaxHighlighterKey.self] = newValue }
  }

  /// Whether the `TextEditor` views of this subtree number their lines beside them; `false` where none is set.
  public var textEditorShowsLineNumbers: Bool {
    get { self[TextEditorShowsLineNumbersKey.self] }
    set { self[TextEditorShowsLineNumbersKey.self] = newValue }
  }
}

extension View {
  /// Colors the lines of the `TextEditor` views in this view's subtree by `highlighter`.
  public func textEditorSyntaxHighlighter(_ highlighter: TextSyntaxHighlighter?) -> some View {
    environment(\.textEditorSyntaxHighlighter, highlighter)
  }

  /// Numbers the lines of the `TextEditor` views in this view's subtree.
  public func textEditorLineNumbers(_ isVisible: Bool = true) -> some View {
    environment(\.textEditorShowsLineNumbers, isVisible)
  }
}

/// A part of one line drawn in one color and weight: its UTF-8 byte offsets within the line, and the span's color and
/// weight, both `nil` for a part that no span covers.
struct StyledRun: Hashable {
  var range: Range<Int>
  var color: Color?
  var weight: FontWeight?
}

/// `line` cut into contiguous runs, from its first byte to its last, by `spans`: each span is cut to the line and widened
/// to whole characters, an empty or inverted one is dropped, and where two overlap the later one wins. An empty line has
/// no run.
func styledRuns(of line: some StringProtocol, spans: [TextHighlightSpan]) -> [StyledRun] {
  let length = line.utf8.count
  guard length > 0 else { return [] }
  guard !spans.isEmpty else { return [StyledRun(range: 0..<length)] }

  // The byte offsets where a character begins, and the line's end.
  var boundaries = [0]
  var offset = 0
  for character in line {
    offset += character.utf8.count
    boundaries.append(offset)
  }
  /// The index of the first boundary past `byte`.
  func boundaryIndex(after byte: Int) -> Int {
    partitionPoint(boundaries) { $0 <= byte }
  }

  // The spans laid over one another, in order and apart.
  var painted: [StyledRun] = []
  for span in spans {
    let lower = min(max(0, span.range.lowerBound), length)
    let upper = min(max(0, span.range.upperBound), length)
    guard lower < upper else { continue }
    let from = boundaries[boundaryIndex(after: lower) - 1]
    let to = boundaries[boundaryIndex(after: upper - 1)]

    let first = partitionPoint(painted) { $0.range.upperBound <= from }
    let past = partitionPoint(painted) { $0.range.lowerBound < to }
    var replacement: [StyledRun] = []
    if first < past, painted[first].range.lowerBound < from {
      var left = painted[first]
      left.range = left.range.lowerBound..<from
      replacement.append(left)
    }
    replacement.append(StyledRun(range: from..<to, color: span.color, weight: span.weight))
    if first < past, painted[past - 1].range.upperBound > to {
      var right = painted[past - 1]
      right.range = to..<right.range.upperBound
      replacement.append(right)
    }
    painted.replaceSubrange(first..<past, with: replacement)
  }

  var runs: [StyledRun] = []
  var covered = 0
  for run in painted {
    if run.range.lowerBound > covered {
      runs.append(StyledRun(range: covered..<run.range.lowerBound))
    }
    runs.append(run)
    covered = run.range.upperBound
  }
  if covered < length {
    runs.append(StyledRun(range: covered..<length))
  }
  return runs
}

/// The number of elements at the front of `elements` that `isBefore` holds of, which it holds of no element after them.
private func partitionPoint<Element>(_ elements: [Element], _ isBefore: (Element) -> Bool) -> Int {
  var low = 0
  var high = elements.count
  while low < high {
    let middle = (low + high) / 2
    if isBefore(elements[middle]) {
      low = middle + 1
    } else {
      high = middle
    }
  }
  return low
}
