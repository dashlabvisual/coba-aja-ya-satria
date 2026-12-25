import XCTest
@testable import BingkaiCore

final class StageLayoutTests: XCTestCase {
    /// Ukuran layar dalam poin, dari iPhone terkecil sampai iPad terbesar, termasuk jendela Split View.
    private let portrait: [(String, Double, Double)] = [
        ("iPhone SE", 375, 667), ("iPhone 13 mini", 375, 812), ("iPhone 16", 393, 852), ("iPhone 16 Pro Max", 440, 956),
        ("iPad mini", 744, 1133), ("iPad 10", 820, 1180), ("iPad Pro 13", 1032, 1376)
    ]

    func testPortraitStacksAndLandscapeSplits() {
        for (name, w, h) in portrait {
            XCTAssertFalse(StageLayout(width: w, height: h).isWide, name)
            XCTAssertTrue(StageLayout(width: h, height: w).isWide, name)
        }
    }

    func testPhotoAlwaysGetsMoreRoomThanPanel() {
        for (name, w, h) in portrait {
            let layout = StageLayout(width: h, height: w)
            let photo = layout.width - 2 * layout.margin - layout.gap - layout.panelWidth
            XCTAssertGreaterThan(photo, layout.panelWidth, name)
        }
    }

    func testOnlyTabletsAreRoomyAndOnlyRotatedPhonesAreShort() {
        for (name, w, h) in portrait {
            let isTablet = name.hasPrefix("iPad")
            for layout in [StageLayout(width: w, height: h), StageLayout(width: h, height: w)] {
                XCTAssertEqual(layout.isRoomy, isTablet, name)
            }
            XCTAssertEqual(StageLayout(width: h, height: w).isShort, !isTablet, name)
        }
    }

    func testNarrowSplitViewWindowStacks() {
        XCTAssertFalse(StageLayout(width: 375, height: 1032).isWide)
        XCTAssertFalse(StageLayout(width: 500, height: 420).isWide, "jendela kecil tidak muat dua kolom")
    }

    func testEmptySizeIsSafe() {
        XCTAssertEqual(StageLayout(width: 0, height: 0).scale, 0.9)
    }
}
