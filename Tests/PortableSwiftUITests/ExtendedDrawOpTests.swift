import PortableSwiftUI
import Testing

@Suite struct ExtendedDrawOpTests {
  private let card = Rect(x: 16, y: 24, width: 240, height: 140)
  private let blue = Color(red: 0, green: 0.48, blue: 1)
  private let purple = Color(red: 0.55, green: 0.25, blue: 0.95)
  private let tint = Color(red: 1, green: 1, blue: 1, opacity: 0.65)
  private let shadowColor = Color(red: 0, green: 0, blue: 0, opacity: 0.2)

  @Test func `snapshot formats every extended drawing command deterministically`() throws {
    let buffer = try ImageBuffer(
      width: 2, height: 1,
      rgbaBytes: [
        255, 0, 0, 255,
        0, 0, 255, 255,
      ])
    let frame: [DrawOp] = [
      .save,
      .scale(x: 1.5, y: 2),
      .rotate(degrees: 15),
      .clipRoundedRect(card, cornerRadius: 16, continuous: true),
      .blurShadow(
        card, cornerRadius: 16, continuous: true, offset: Point(x: 0, y: 8), blurSigma: 14,
        spread: -1, shadowColor),
      .backdropBlur(card, cornerRadius: 16, sigma: 12, tint: tint),
      .fillSquircle(card, cornerRadius: 16, tint),
      .strokeSquircle(card, cornerRadius: 16, lineWidth: 0.5, blue),
      .fillLinearGradient(
        card, cornerRadius: 12, continuous: false,
        start: Point(x: 16, y: 24), end: Point(x: 256, y: 164),
        stops: [
          GradientStop(color: blue, location: 0),
          GradientStop(color: purple, location: 1),
        ]),
      .saveLayer(bounds: card, opacity: 0.5),
      .image(buffer, in: Rect(x: 20, y: 28, width: 32, height: 16)),
      .restore,
      .restore,
    ]

    let first = frame.snapshot
    let second = frame.snapshot
    #expect(first == second)
    #expect(
      first == """
        save
        scale x=1.5 y=2
        rotate degrees=15
        clipRoundedRect (16, 24, 240, 140) radius=16 continuous=true
        blurShadow (16, 24, 240, 140) radius=16 continuous=true offset=(0, 8) sigma=14 spread=-1 rgba(0, 0, 0, 0.2)
        backdropBlur (16, 24, 240, 140) radius=16 sigma=12 tint=rgba(1, 1, 1, 0.65)
        fillSquircle (16, 24, 240, 140) radius=16 rgba(1, 1, 1, 0.65)
        strokeSquircle (16, 24, 240, 140) radius=16 line=0.5 rgba(0, 0.48, 1, 1)
        fillLinearGradient (16, 24, 240, 140) radius=12 continuous=false from=(16, 24) to=(256, 164) stops=[0:rgba(0, 0.48, 1, 1), 1:rgba(0.55, 0.25, 0.95, 1)]
        saveLayer (16, 24, 240, 140) opacity=0.5
        image 2x1 hash=8869ad7705a9c4f9 in=(20, 28, 32, 16)
        restore
        restore

        """)
  }

  @Test func `extended commands differ by every field and pixel payload`() throws {
    let continuousClip = DrawOp.clipRoundedRect(card, cornerRadius: 12, continuous: true)
    let circularClip = DrawOp.clipRoundedRect(card, cornerRadius: 12, continuous: false)
    #expect(continuousClip != circularClip)
    #expect(continuousClip.description != circularClip.description)

    let layerA = DrawOp.saveLayer(bounds: card, opacity: 0.5)
    let layerB = DrawOp.saveLayer(bounds: card, opacity: 0.75)
    #expect(layerA != layerB)
    #expect(layerA.description != layerB.description)

    let bufA = try ImageBuffer(width: 1, height: 1, rgbaBytes: [255, 0, 0, 255])
    let bufB = try ImageBuffer(width: 1, height: 1, rgbaBytes: [254, 0, 0, 255])
    let imgA = DrawOp.image(bufA, in: card)
    let imgB = DrawOp.image(bufB, in: card)
    #expect(imgA != imgB)
    #expect(imgA.description != imgB.description)
  }

  @Test
  func `innerBorder is described by its rect, corner, width and stops, and differs by any of them`()
  {
    let stops = [GradientStop(color: blue, location: 0), GradientStop(color: purple, location: 1)]
    let border = DrawOp.innerBorder(
      card, cornerRadius: 16, continuous: true, width: 0.5, stops: stops)
    #expect(
      border.description
        == "innerBorder (16, 24, 240, 140) radius=16 continuous=true width=0.5 "
        + "stops=[0:rgba(0, 0.48, 1, 1), 1:rgba(0.55, 0.25, 0.95, 1)]")
    #expect(
      border
        == DrawOp.innerBorder(card, cornerRadius: 16, continuous: true, width: 0.5, stops: stops))
    #expect(
      border
        != DrawOp.innerBorder(card, cornerRadius: 16, continuous: false, width: 0.5, stops: stops))
    #expect(
      border
        != DrawOp.innerBorder(card, cornerRadius: 12, continuous: true, width: 0.5, stops: stops))
    #expect(
      border != DrawOp.innerBorder(card, cornerRadius: 16, continuous: true, width: 1, stops: stops)
    )
    #expect(
      border
        != DrawOp.innerBorder(
          card, cornerRadius: 16, continuous: true, width: 0.5, stops: stops.reversed()))
    #expect(border != DrawOp.strokeSquircle(card, cornerRadius: 16, lineWidth: 0.5, blue))
    let straight = DrawOp.innerBorder(
      card, cornerRadius: 0, continuous: false, width: 1, stops: stops)
    #expect(
      straight.description.hasPrefix(
        "innerBorder (16, 24, 240, 140) radius=0 continuous=false width=1 "))
  }

  @Test func `ImageBuffer validates positive dimensions and exact RGBA8888 byte length`() throws {
    #expect(throws: ImageBufferError.nonPositiveDimensions(width: 0, height: 2)) {
      _ = try ImageBuffer(width: 0, height: 2, rgbaBytes: [])
    }
    #expect(throws: ImageBufferError.nonPositiveDimensions(width: 2, height: -1)) {
      _ = try ImageBuffer(width: 2, height: -1, rgbaBytes: [])
    }
    #expect(throws: ImageBufferError.byteCountMismatch(width: 2, height: 2, actualBytes: 12)) {
      _ = try ImageBuffer(width: 2, height: 2, rgbaBytes: [UInt8](repeating: 0, count: 12))
    }
    #expect(throws: ImageBufferError.byteCountMismatch(width: 1, height: 1, actualBytes: 5)) {
      _ = try ImageBuffer(width: 1, height: 1, rgbaBytes: [1, 2, 3, 4, 5])
    }

    let valid = try ImageBuffer(width: 2, height: 2, rgbaBytes: [UInt8](repeating: 255, count: 16))
    #expect(valid.width == 2)
    #expect(valid.height == 2)
    #expect(valid.rgbaBytes.count == 16)
  }
}
