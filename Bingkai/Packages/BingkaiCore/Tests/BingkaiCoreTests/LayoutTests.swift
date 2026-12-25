import XCTest
@testable import BingkaiCore

final class LayoutTests: XCTestCase {
    func testPaperPixels() {
        XCTAssertEqual(PaperSize.r4.pixels(dpi: 300, orientation: .portrait), PixelSize(width: 1200, height: 1800))
        XCTAssertEqual(PaperSize.r4.pixels(dpi: 300, orientation: .landscape), PixelSize(width: 1800, height: 1200))
        XCTAssertEqual(PaperSize.strip.pixels(dpi: 300, orientation: .portrait), PixelSize(width: 600, height: 1800))
        XCTAssertEqual(PaperSize.a4.pixels(dpi: 300, orientation: .portrait), PixelSize(width: 2480, height: 3508))
        XCTAssertEqual(Set(PaperSize.catalog.map(\.id)).count, PaperSize.catalog.count)
        XCTAssertEqual(PaperSize.custom(widthMM: 200, heightMM: 100).shortMM, 100)
    }

    func testFillCoversAndFitContains() {
        let box = CGRect(x: 10, y: 20, width: 300, height: 200)
        for content in [CGSize(width: 100, height: 900), CGSize(width: 900, height: 100), CGSize(width: 3, height: 2)] {
            XCTAssertTrue(Fitting.fill(content: content, in: box).insetBy(dx: -0.01, dy: -0.01).contains(box))
            XCTAssertTrue(box.insetBy(dx: -0.01, dy: -0.01).contains(Fitting.fit(content: content, in: box)))
        }
        let top = Fitting.fill(content: CGSize(width: 100, height: 900), in: box, focusY: 0)
        XCTAssertEqual(top.minY, box.minY, accuracy: 0.001)
    }

    func testStripPrintsTwoUpOn4R() {
        let sheet = PrintSheet.make(artwork: PixelSize(width: 600, height: 1800), artworkPaper: .strip)
        XCTAssertEqual(sheet.paper.id, "4R")
        XCTAssertEqual(sheet.placements.count, 2)
        XCTAssertEqual(sheet.placements[0].width, 144, accuracy: 0.01)
        XCTAssertEqual(sheet.placements[1].minX, 144, accuracy: 0.01)
        XCTAssertEqual(sheet.placements[1].maxX, 288, accuracy: 0.01)
    }

    func testSheetFollowsArtworkOrientationAndScaling() {
        let art = PixelSize(width: 1800, height: 1200)
        let fill = PrintSheet.make(artwork: art, artworkPaper: .r4, sheet: .a4)
        XCTAssertEqual(fill.orientation, .landscape)
        XCTAssertGreaterThanOrEqual(fill.placements[0].width, 841)
        let fit = PrintSheet.make(artwork: art, artworkPaper: .r4, sheet: .a4, scaling: .fit)
        XCTAssertLessThanOrEqual(fit.placements[0].height, 596)
        let over = PrintSheet.make(artwork: art, artworkPaper: .r4, overscanMM: 2)
        XCTAssertLessThan(over.placements[0].minX, 0)
    }

    func testBuiltInTemplatesStayInsideEveryPaper() {
        for layout in TemplateLayout.allCases {
            for paper in PaperSize.catalog {
                for orientation in Orientation.allCases {
                    let t = TemplateFactory.make(layout, paper: paper, orientation: orientation)
                    let label = "\(layout) \(paper.id) \(orientation)"
                    XCTAssertFalse(t.slots.isEmpty)
                    XCTAssertEqual(Set(t.slots.map(\.shotIndex)).count, t.shotCount, label)
                    for rect in t.slots.map(\.rect) + t.texts.map(\.rect) {
                        XCTAssertGreaterThan(rect.width, 0.02, label)
                        XCTAssertGreaterThan(rect.height, 0.01, label)
                        XCTAssertGreaterThanOrEqual(rect.x, -1e-9, label)
                        XCTAssertGreaterThanOrEqual(rect.y, -1e-9, label)
                        XCTAssertLessThanOrEqual(rect.x + rect.width, 1 + 1e-9, label)
                        XCTAssertLessThanOrEqual(rect.y + rect.height, 1 + 1e-9, label)
                    }
                    for (i, a) in t.slots.enumerated() {
                        for b in t.slots[(i + 1)...] {
                            let overlap = a.rect.scaled(to: PixelSize(width: 1000, height: 1000))
                                .intersection(b.rect.scaled(to: PixelSize(width: 1000, height: 1000)))
                            XCTAssertTrue(overlap.isNull || overlap.width < 0.01 || overlap.height < 0.01, label)
                        }
                        for text in t.texts where !t.isPlain {
                            XCTAssertGreaterThanOrEqual(text.rect.y + 1e-9, a.rect.y + a.rect.height, "\(label): teks menimpa foto")
                        }
                    }
                }
            }
        }
    }

    func testPlainFollowsPhotoOrientation() {
        let t = TemplateFactory.make(.plain)
        XCTAssertEqual(t.pixelSize(dpi: 300, photoAspect: 1.5), PixelSize(width: 1800, height: 1200))
        XCTAssertEqual(t.pixelSize(dpi: 300, photoAspect: 0.66), PixelSize(width: 1200, height: 1800))
    }

    func testMatcherPicksFrameByOrientation() {
        let library = TemplateFactory.starterLibrary()
        XCTAssertEqual(TemplateMatcher.best(forPhotoAspect: 1.5, among: library)?.name, "Klasik lanskap")
        XCTAssertEqual(TemplateMatcher.best(forPhotoAspect: 0.67, among: library)?.orientation, .portrait)
        let onlyLandscape = [library[0], library[1]]
        XCTAssertEqual(TemplateMatcher.best(forPhotoAspect: 0.67, among: onlyLandscape)?.isPlain, true)
        let strip = [TemplateFactory.make(.strip3)]
        XCTAssertEqual(TemplateMatcher.best(forPhotoAspect: 1.5, among: strip)?.id, strip[0].id)
        XCTAssertNil(TemplateMatcher.best(forPhotoAspect: 1, among: []))
    }

    func testDetectsHolesInReadingOrder() {
        let w = 100, h = 150
        var alpha = [UInt8](repeating: 255, count: w * h)
        func hole(_ x: Range<Int>, _ y: Range<Int>) { for yy in y { for xx in x { alpha[yy * w + xx] = 0 } } }
        hole(55..<95, 6..<60)
        hole(5..<45, 5..<60)
        hole(5..<95, 70..<120)
        hole(50..<52, 140..<142) // bintik, harus diabaikan
        let slots = SlotDetector.detect(alpha: alpha, width: w, height: h)
        XCTAssertEqual(slots.count, 3)
        XCTAssertEqual(slots[0].x, 0.04, accuracy: 0.001)
        XCTAssertEqual(slots[1].x, 0.54, accuracy: 0.001)
        XCTAssertEqual(slots[2].width, 0.92, accuracy: 0.001)
    }

    func testDetectorHandlesNoHolesAndFullyTransparent() {
        XCTAssertTrue(SlotDetector.detect(alpha: [UInt8](repeating: 255, count: 100), width: 10, height: 10).isEmpty)
        XCTAssertEqual(SlotDetector.detect(alpha: [UInt8](repeating: 0, count: 100), width: 10, height: 10), [.full])
        XCTAssertTrue(SlotDetector.detect(alpha: [], width: 10, height: 10).isEmpty)
    }
}

final class ModelTests: XCTestCase {
    private let jakarta = TimeZone(identifier: "Asia/Jakarta")!

    func testTokensAndNames() {
        let date = Date(timeIntervalSince1970: 1_798_200_000) // 25 Des 2026, 12.20 UTC
        let tokens = TextTokens(eventName: "Rani & Dimas", date: date, sessionNumber: 7, timeZone: jakarta)
        XCTAssertEqual(tokens.resolve("{acara} {sesi}, {tanggal} {jam}"),
                       "Rani & Dimas 007, \(IndonesianDate.long(date, timeZone: jakarta)) \(IndonesianDate.time(date, timeZone: jakarta))")
        XCTAssertTrue(IndonesianDate.long(date, timeZone: jakarta).hasSuffix("Desember 2026"))
        XCTAssertEqual(Naming.sanitize(" a/b:c\n  d. "), "a b c d")
        XCTAssertEqual(Naming.sanitize("///"), "Tanpa nama")
    }

    func testFileStoreRoundTripAndCorruptFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try FileStore<BoothEvent>(directory: dir)
        var event = BoothEvent(name: "A", date: Date(timeIntervalSince1970: 1000.5), createdAt: Date(timeIntervalSince1970: 1))
        event.print.sheet = .a4
        try store.save(event)
        try Data("rusak".utf8).write(to: dir.appendingPathComponent("x.json"))
        let loaded = store.loadAll()
        XCTAssertEqual(loaded.values, [event])
        XCTAssertEqual(loaded.unreadable, ["x.json"])
        try store.delete(event.id)
        XCTAssertTrue(store.loadAll().values.isEmpty)
    }

    func testOAuthURLAndCallback() throws {
        XCTAssertNil(GoogleOAuth(clientID: "MASUKKAN_CLIENT_ID"))
        let auth = try XCTUnwrap(GoogleOAuth(clientID: " 123-abc.apps.googleusercontent.com "))
        XCTAssertEqual(auth.redirectURI, "com.googleusercontent.apps.123-abc:/oauth2redirect")
        let url = auth.authorizationURL(challenge: "c", state: "s").absoluteString
        XCTAssertTrue(url.contains("code_challenge_method=S256"))
        XCTAssertFalse(url.contains("auth/drive%20"), "jangan pernah meminta akses seluruh Drive")
        let back = "com.googleusercontent.apps.123-abc:/oauth2redirect?state=s&code=4/xyz"
        XCTAssertEqual(try GoogleOAuth.code(from: URL(string: back)!, state: "s"), "4/xyz")
        XCTAssertThrowsError(try GoogleOAuth.code(from: URL(string: back)!, state: "lain"))
        XCTAssertThrowsError(try GoogleOAuth.code(from: URL(string: "x:/y?error=access_denied")!, state: "s"))
        let body = String(decoding: auth.exchange(code: "4/a+b", verifier: "v").1, as: UTF8.self)
        XCTAssertTrue(body.contains("code=4%2Fa%2Bb"))
    }

    func testTokenParsingKeepsRefreshToken() throws {
        let now = Date(timeIntervalSince1970: 0)
        let claims = GoogleOAuth.base64URL(Data(#"{"email":"studio@example.com"}"#.utf8))
        let first = try OAuthTokens.parse(status: 200, data: Data("""
        {"access_token":"a","refresh_token":"r","expires_in":3599,"scope":"openid https://www.googleapis.com/auth/drive.file","id_token":"h.\(claims).s"}
        """.utf8), previous: nil, now: now)
        XCTAssertEqual(first.email, "studio@example.com")
        XCTAssertTrue(first.canUseDrive)
        XCTAssertFalse(first.isFresh(now: now.addingTimeInterval(3550)))
        let second = try OAuthTokens.parse(status: 200, data: Data(#"{"access_token":"b","expires_in":3599}"#.utf8), previous: first, now: now)
        XCTAssertEqual(second.refreshToken, "r")
        XCTAssertTrue(second.canUseDrive)
        XCTAssertThrowsError(try OAuthTokens.parse(status: 400, data: Data(#"{"error":"invalid_grant"}"#.utf8), previous: first, now: now)) {
            XCTAssertEqual($0 as? OAuthError, .revoked)
        }
    }
}
