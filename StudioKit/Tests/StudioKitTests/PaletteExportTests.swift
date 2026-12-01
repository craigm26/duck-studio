import XCTest
@testable import StudioKit

/// The desktop app's colours ARE this palette, exported, never retyped.
///
/// `Fixtures/desktop/palette.json` is read by `desktop/scripts/palette_css.mjs`,
/// which writes the CSS custom properties the desktop and browser Studio draw
/// with. This test fails when `Palette.swift` changes and the JSON was not
/// regenerated, so a colour argued over and fixed here cannot stay wrong on
/// Windows. Regenerate with:
///
///     WRITE_DESKTOP_FIXTURES=1 swift test --filter PaletteExportTests
final class PaletteExportTests: XCTestCase {

    private static func hex(_ rgb: Palette.RGB) -> String { rgb.hexString }

    static func export() -> [String: Any] {
        var schemes: [String: Any] = [:]
        for scheme in Palette.Scheme.allCases {
            var tokens: [String: String] = [:]
            var lips: [String: String] = [:]
            for token in Palette.Token.allCases {
                tokens[token.rawValue] = hex(Palette.color(token, in: scheme))
                if let lip = Palette.lip(token, in: scheme) { lips[token.rawValue] = hex(lip) }
            }
            schemes[scheme.rawValue] = ["tokens": tokens, "lips": lips]
        }
        var radius: [String: Double] = [:]
        for r in Palette.Radius.allCases { radius["\(r)"] = r.rawValue }
        var spacing: [String: Double] = [:]
        for s in Palette.Spacing.allCases { spacing["\(s)"] = s.rawValue }
        return [
            "format": "duck-palette/1",
            "schemes": schemes,
            "radius": radius,
            "spacing": spacing,
        ]
    }

    static func encoded() throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: export(),
                                              options: [.prettyPrinted, .sortedKeys])
        data.append(0x0A)
        return data
    }

    private var fixtureURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/desktop/palette.json")
    }

    func testTheDesktopPaletteMatchesTheApp() throws {
        let now = try Self.encoded()
        if ProcessInfo.processInfo.environment["WRITE_DESKTOP_FIXTURES"] == "1" {
            try now.write(to: fixtureURL)
            return
        }
        let shipped = try Data(contentsOf: fixtureURL)
        XCTAssertEqual(String(decoding: shipped, as: UTF8.self), String(decoding: now, as: UTF8.self),
                       "Palette.swift changed; run WRITE_DESKTOP_FIXTURES=1 swift test --filter PaletteExportTests")
    }

    func testStopIsTheSameRedInBothSchemes() {
        XCTAssertEqual(Palette.color(.stop, in: .light), Palette.color(.stop, in: .dark))
    }
}
