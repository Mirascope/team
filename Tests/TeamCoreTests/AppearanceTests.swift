import Foundation
import Testing
@testable import TeamCore

struct AppearanceTests {
  @Test func localGreetingTracksTheCurrentTimeZone() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    for (minute, expected) in [(0, "Good evening"), (299, "Good evening"), (300, "Good morning"),
                               (719, "Good morning"), (720, "Good afternoon"), (1019, "Good afternoon"),
                               (1020, "Good evening"), (1439, "Good evening")] {
      let date = Date(timeIntervalSince1970: Double(minute * 60))
      #expect(Screen.greeting(at: date, name: "  Will Taylor", calendar: calendar) == expected + ", Will")
    }
    let instant = Date(timeIntervalSince1970: 12 * 3600)
    calendar.timeZone = TimeZone(secondsFromGMT: -3 * 3600)!
    #expect(Screen.greeting(at: instant, name: " ", calendar: calendar) == "Good morning")
    calendar.timeZone = TimeZone(secondsFromGMT: 6 * 3600)!
    #expect(Screen.greeting(at: instant, name: "a@example.org", calendar: calendar) == "Good evening")
  }

  @Test func textContrast() {
    func luminance(_ hex: String) -> Double {
      let bits = Int(hex, radix: 16)!
      func channel(_ shift: Int) -> Double {
        let v = Double((bits >> shift) & 255) / 255
        return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
      }
      return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }
    func check(_ foreground: String, _ backgrounds: [String]) {
      for background in backgrounds {
        let fg = luminance(foreground), bg = luminance(background)
        #expect((max(fg, bg) + 0.05) / (min(fg, bg) + 0.05) >= 4.5)
      }
    }
    check(Geometry.graphite, [Geometry.paper, Geometry.surface, Geometry.sky, Geometry.lavender, Geometry.mint])
    check(Geometry.nightGraphite, [Geometry.nightPaper, Geometry.nightSurface, Geometry.nightSky, Geometry.nightLavender, Geometry.nightMint])
    check(Geometry.violet, [Geometry.paper, Geometry.surface, Geometry.lavender, Geometry.sky])
    check(Geometry.nightViolet, [Geometry.nightPaper, Geometry.nightSurface, Geometry.nightLavender, Geometry.nightSky])
    check("FFFFFF", [Geometry.sent, Geometry.nightSent])
  }
}
