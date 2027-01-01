import PortableSwiftUI
import Testing

@Suite struct AnimationTests {
  @Test func `standard timing curves have expected shapes and endpoints`() {
    let linear = Animation.linear(duration: 1.0)
    #expect(linear.evaluate(elapsed: 0) == AnimationEvaluation(progress: 0, isFinished: false))
    #expect(abs(linear.evaluate(elapsed: 0.5).progress - 0.5) < 1e-9)
    #expect(linear.evaluate(elapsed: 1.0) == AnimationEvaluation(progress: 1, isFinished: true))

    let easeIn = Animation.easeIn(duration: 1.0)
    let easeOut = Animation.easeOut(duration: 1.0)
    let easeInOut = Animation.easeInOut(duration: 1.0)

    #expect(easeIn.evaluate(elapsed: 0.5).progress < 0.5)
    #expect(easeOut.evaluate(elapsed: 0.5).progress > 0.5)
    #expect(abs(easeInOut.evaluate(elapsed: 0.5).progress - 0.5) < 1e-6)
    #expect(easeInOut.evaluate(elapsed: 0.25).progress < 0.25)
    #expect(easeInOut.evaluate(elapsed: 0.75).progress > 0.75)
    #expect(easeInOut.evaluate(elapsed: 1.0).isFinished)
  }

  @Test
  func
    `underdamped spring overshoots while critically damped and overdamped springs settle monotonically`()
  {
    let bouncy = Animation.spring(duration: 0.4, bounce: 0.5)
    var maxBouncy = 0.0
    var settledBouncy = false
    for step in 1...400 {
      let t = Double(step) * 0.01
      let eval = bouncy.evaluate(elapsed: t)
      maxBouncy = max(maxBouncy, eval.progress)
      if eval.isFinished {
        settledBouncy = true
        #expect(eval.progress == 1.0)
        break
      }
    }
    #expect(maxBouncy > 1.05)
    #expect(settledBouncy)

    let smooth = Animation.spring(duration: 0.4, bounce: 0.0)
    var previous = 0.0
    var settledSmooth = false
    for step in 1...400 {
      let t = Double(step) * 0.01
      let eval = smooth.evaluate(elapsed: t)
      #expect(eval.progress >= previous - 1e-9)
      #expect(eval.progress <= 1.0 + 1e-6)
      previous = eval.progress
      if eval.isFinished {
        settledSmooth = true
        break
      }
    }
    #expect(settledSmooth)

    let overdamped = Animation.spring(duration: 0.4, bounce: -0.5)
    var prevOver = 0.0
    var settledOver = false
    for step in 1...600 {
      let t = Double(step) * 0.01
      let eval = overdamped.evaluate(elapsed: t)
      #expect(eval.progress >= prevOver - 1e-9)
      #expect(eval.progress <= 1.0 + 1e-6)
      prevOver = eval.progress
      if eval.isFinished {
        settledOver = true
        break
      }
    }
    #expect(settledOver)
  }

  @Test
  func
    `ticker reports isAnimating false when idle and upon completion so idle windows draw zero frames`()
  {
    var ticker = AnimationTicker()
    let thumb = AnimationTrackID("switch-thumb")

    #expect(!ticker.isAnimating)
    #expect(ticker.tick(at: 0.0).isEmpty)

    ticker.start(id: thumb, from: 0, to: 1, animation: .linear(duration: 0.2), at: 1.0)
    #expect(ticker.isAnimating)
    #expect(ticker.activeCount == 1)

    let mid = ticker.tick(at: 1.1)
    #expect(abs((mid[thumb] ?? -1) - 0.5) < 1e-9)
    #expect(ticker.isAnimating)

    let end = ticker.tick(at: 1.2)
    #expect(end[thumb] == 1.0)
    #expect(!ticker.isAnimating)
    #expect(ticker.activeCount == 0)

    // Subsequent ticks on idle ticker produce no updates.
    #expect(ticker.tick(at: 1.3).isEmpty)

    // Large monotonic uptime timestamps still finish cleanly without ULP drift leaving a dangling frame.
    let uptimeStart = 100_000.0
    ticker.start(id: thumb, from: 0, to: 1, animation: .easeOut(duration: 0.2), at: uptimeStart)
    let uptimeEnd = ticker.tick(at: uptimeStart + 0.2)
    #expect(uptimeEnd[thumb] == 1.0)
    #expect(!ticker.isAnimating)
  }

  @Test func `retargeting mid-flight starts smoothly from the current interpolated value`() {
    var ticker = AnimationTicker()
    let track = AnimationTrackID("opacity")

    ticker.start(id: track, from: 0, to: 100, animation: .linear(duration: 1.0), at: 0.0)
    _ = ticker.tick(at: 0.4)
    ticker.retarget(id: track, to: 0, animation: .linear(duration: 0.5), at: 0.4)

    let startAfterRetarget = ticker.value(for: track, at: 0.4) ?? -1
    #expect(abs(startAfterRetarget - 40.0) < 1e-9)

    let halfBack = ticker.tick(at: 0.65)
    #expect(abs((halfBack[track] ?? -1) - 20.0) < 1e-9)

    let done = ticker.tick(at: 0.9)
    #expect(done[track] == 0.0)
    #expect(!ticker.isAnimating)
  }

  @Test func `ticker enforces bounded active track capacity under large input`() {
    let cap = 32
    var ticker = AnimationTicker(maxActiveTracks: cap)
    for index in 0..<1_000 {
      ticker.start(
        id: AnimationTrackID("track-\(index)"),
        from: 0,
        to: 1,
        animation: .linear(duration: 10.0),
        at: Double(index) * 0.001)
      #expect(ticker.activeCount <= cap)
    }
    #expect(ticker.activeCount == cap)
    // Oldest tracks were evicted; newest track remains active.
    #expect(ticker.value(for: AnimationTrackID("track-0"), at: 1.0) == nil)
    #expect(ticker.value(for: AnimationTrackID("track-999"), at: 1.0) != nil)
  }
}
