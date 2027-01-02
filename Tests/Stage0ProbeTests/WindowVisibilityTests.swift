import Testing

@testable import PortableSwiftUIPlatform

/// `WindowVisibility`, named apart from `PortableSwiftUIComponents.Visibility`: what keeps a window from being seen,
/// and that it is seen again once nothing does.
struct WindowVisibilityTests {
  @Test func aWindowIsSeenWhileNothingHidesMinimizesOrSuspendsIt() {
    var visibility = WindowVisibility()
    #expect(visibility.isVisible)
    #expect(visibility.obstacles.isEmpty)

    // Each obstacle alone keeps the window unseen, and another beside it changes nothing until both are gone.
    visibility.set(.hidden, true)
    #expect(!visibility.isVisible)
    visibility.set(.suspended, true)
    #expect(visibility.obstacles == [.hidden, .suspended])
    visibility.set(.hidden, false)
    #expect(!visibility.isVisible)
    visibility.set(.suspended, false)
    #expect(visibility.isVisible)
    visibility.set(.minimized, true)
    #expect(!visibility.isVisible)

    // Setting an obstacle that is not there again adds nothing, and clearing one that is not there takes nothing.
    visibility.set(.minimized, true)
    #expect(visibility.obstacles == [.minimized])
    visibility.set(.hidden, false)
    #expect(visibility.obstacles == [.minimized])
    visibility.set(.minimized, false)
    #expect(visibility == WindowVisibility())
  }
}
