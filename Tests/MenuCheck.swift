import AppKit
import SwiftUI

// No desk.connect(), status item, audio capture or synthesized keystrokes.
@main struct MenuCheck {
  @MainActor static func main() {
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.prohibited)
    var count = 0
    func test(_ ok: Bool, _ message: String) {
      guard ok else {
        print("FAIL", message)
        exit(1)
      }
      count += 1
    }
    let desk = Desk()
    test(desk.canConfigure, "idle")
    for stage: Stage in [.speaking, .settling, .review] {
      desk.stage = stage
      test(!desk.canConfigure, "session protected")
      let original = (desk.hold, desk.palette, desk.density)
      desk.selectHold(desk.hold == 3 ? 1.6 : 3)
      desk.selectDensity(.rich)
      desk.choose(.iris)
      test((desk.hold, desk.palette, desk.density) == original, "session preferences unchanged")
    }
    desk.stage = .idle
    desk.panelVisible = true
    for page: Page in [.settings, .devices, .help, .practice] {
      desk.page = page
      test(!desk.canBeginFromButton, "no recording in a menu or unfocused sandbox")
    }
    desk.panelVisible = false
    test(desk.canBeginFromButton, "menu dismissed")
    for screen in [
      CGRect(x: 0, y: 0, width: 1512, height: 982),
      CGRect(x: -1920, y: 425, width: 1920, height: 1080),
      CGRect(x: 550, y: -1200, width: 1920, height: 1200),
    ] {
      for x in [screen.minX + 4, screen.midX, screen.maxX - 25] {
        for height: CGFloat in [182, 228, 276] {
          let item = CGRect(x: x, y: screen.maxY - 26, width: 21, height: 26)
          let p = MenuPlacement(item: item, display: screen, height: height)
          test(screen.contains(p.controls) && p.controls.maxY == item.minY, "control bounds")
          test(p.haze.midX == p.controls.midX && p.haze.maxY == p.controls.maxY, "mist aligned")
        }
      }
    }
    for night in [false, true] {
      for shade in Palette.allCases {
        var sizes = [Int]()
        for density in Density.allCases {
          var s = SampleStyle(
            palette: shade, density: density, dynamic: true, dark: night, still: false)
          var demo = MenuSample()
          let a = demo.marks(at: 12, style: s)
          sizes.append(a.count)
          test(
            a.count > 10 && a.contains { $0.rect.x < 155 } && a.contains { $0.rect.x > 170 },
            "ink inside and outside the last glyph")
          test(a.allSatisfy { $0.rect.x < 270 && $0.ink.w > 0 && $0.ink.w <= 1 }, "edge")
          s.dynamic = false
          test(!demo.marks(at: 12.1, style: s).isEmpty, "quiet drift")
          s.still = true
          let still = demo.marks(at: 13, style: s).map(\.rect)
          test(!still.isEmpty && still == demo.marks(at: 14, style: s).map(\.rect), "reduce motion")
          s.still = false
          for duration in ReviewGate.durations {
            s.timer = SampleTimer(start: 17, duration: duration)
            let t0 = demo.marks(at: 17, style: s)
            let t1 = demo.marks(at: 17 + duration / 2, style: s)
            test(t0.count > t1.count && t1.count > 0, "waiting particles")
            test(demo.marks(at: 17 + duration + 0.01, style: s).isEmpty, "expires on time")
            test(!demo.marks(at: 17 + duration + 0.25, style: s).isEmpty, "sample returns")
          }
        }
        test(sizes[0] < sizes[1] && sizes[1] < sizes[2], "three distinct densities")
      }
    }
    print(
      "PASS \(count) menu checks · placement, in-flight guards, four palettes, three densities, three intervals, reduce motion"
    )
  }
}
