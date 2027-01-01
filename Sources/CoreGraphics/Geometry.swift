public import Foundation

// Foundation defines these four outside Apple's systems, where no CoreGraphics module exists. Aliases and not types of
// their own, so that a file importing Foundation beside this module sees one type under each name. Foundation itself is
// not re-exported.

public typealias CGFloat = Foundation.CGFloat
public typealias CGPoint = Foundation.CGPoint
public typealias CGSize = Foundation.CGSize
public typealias CGRect = Foundation.CGRect
