import BingkaiCore
import ImageIO
import UIKit
import XCTest
@testable import Bingkai

final class RenderingTests: XCTestCase {
    private var folder: URL!
    private let tokens = TextTokens(eventName: "Rani & Dimas", date: Date(timeIntervalSince1970: 1_798_200_000), sessionNumber: 1)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func solid(_ color: UIColor, _ width: Int = 60, _ height: Int = 40) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image {
            color.setFill(); $0.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
    }

    private func pixel(_ image: CGImage, _ x: Double, _ y: Double) -> [Int] {
        var data = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let px = x * Double(image.width), py = y * Double(image.height)
        context.draw(image, in: CGRect(x: -px, y: py - Double(image.height) + 1, width: Double(image.width), height: Double(image.height)))
        return data.prefix(3).map(Int.init)
    }

    private func assertColor(_ actual: [Int], _ expected: [Int], _ message: String = "", line: UInt = #line) {
        for (a, e) in zip(actual, expected) { XCTAssertEqual(a, e, accuracy: 12, "\(message) \(actual)", line: line) }
    }

    func testPhotosLandInTheirSlotsUnderOverlay() throws {
        // PNG frame biru dengan dua lubang, seperti ekspor dari Canva.
        let size = CGSize(width: 1200, height: 1800)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let png = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            context.cgContext.clear(CGRect(x: 100, y: 100, width: 1000, height: 700))
            context.cgContext.clear(CGRect(x: 100, y: 900, width: 1000, height: 700))
        }
        let slots = FrameImporter.detectSlots(png.cgImage!)
        XCTAssertEqual(slots.count, 2)
        try png.pngData()!.write(to: folder.appendingPathComponent("f.png"))
        let template = TemplateFactory.custom(name: "x", paper: .r4, orientation: .portrait, overlayFile: "f.png", slots: slots)

        let result = Compositor.render(
            template: template, photos: [solid(.red).cgImage!, solid(.green).cgImage!],
            tokens: tokens, assets: .init(directory: folder), size: PixelSize(width: 1200, height: 1800)
        )
        assertColor(pixel(result, 0.5, 0.25), [255, 0, 0], "foto pertama di atas")
        assertColor(pixel(result, 0.5, 0.70), [0, 255, 0], "foto kedua di bawah")
        assertColor(pixel(result, 0.5, 0.97), [0, 0, 255], "frame menutup tepi")
        assertColor(pixel(result, 0.0845, 0.25), [255, 0, 0], "tidak ada celah di tepi lubang")
    }

    func testLongEventNameStaysInsideStripMargins() {
        let template = TemplateFactory.make(.strip3)
        let long = TextTokens(eventName: "Resepsi Pernikahan Rani Wulandari & Dimas", date: tokens.date, sessionNumber: 1)
        let image = Compositor.render(
            template: template, photos: [], tokens: long, assets: .init(directory: folder), size: PixelSize(width: 600, height: 1800)
        )
        let margin = template.texts[0].rect.x
        for x in [margin * 0.5, margin * 0.9, 1 - margin * 0.9, 1 - margin * 0.5] {
            for step in 0..<40 {
                let y = template.texts[0].rect.y + template.texts[0].rect.height * Double(step) / 40
                assertColor(pixel(image, x, y), [255, 255, 255], "teks keluar batas di x=\(x)")
            }
        }
    }

    func testFullPipelineWritesPrintReadyJPEGAndGIF() async throws {
        let shots = try [UIColor.red, .green, .blue].enumerated().map { index, color -> URL in
            let url = folder.appendingPathComponent("\(index).jpg")
            try solid(color, 900, 600).jpegData(compressionQuality: 0.9)!.write(to: url)
            return url
        }
        let result = folder.appendingPathComponent("hasil.jpg"), gif = folder.appendingPathComponent("hasil.gif")
        try await RenderWorker().run(.init(
            template: TemplateFactory.make(.strip3), shots: shots, filter: .original, tokens: tokens, assets: folder,
            dpi: 300, quality: 0.9, resultURL: result, gifURL: gif
        ))
        let source = CGImageSourceCreateWithURL(result as CFURL, nil)!
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
        XCTAssertEqual(info[kCGImagePropertyPixelWidth] as? Int, 600)
        XCTAssertEqual(info[kCGImagePropertyPixelHeight] as? Int, 1800)
        XCTAssertEqual((info[kCGImagePropertyDPIWidth] as? NSNumber)?.intValue, 300)
        XCTAssertEqual(CGImageSourceGetCount(CGImageSourceCreateWithURL(gif as CFURL, nil)!), 4)
    }

    func testPlainFollowsExifOrientation() async throws {
        let url = folder.appendingPathComponent("putar.jpg")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, solid(.red, 900, 600).cgImage!, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        XCTAssertEqual(ImageDecoder.aspect(url)!, 600.0 / 900.0, accuracy: 0.001)
        let image = try ImageDecoder.load(url, maxPixel: 300)
        XCTAssertLessThan(image.width, image.height)
    }

    func testUnreadablePhotoIsReported() {
        let url = folder.appendingPathComponent("rusak.jpg")
        try? Data("bukan foto".utf8).write(to: url)
        XCTAssertThrowsError(try ImageDecoder.load(url, maxPixel: 100))
    }

    func testEveryFilterKeepsSize() {
        let photo = solid(UIColor(red: 0.8, green: 0.5, blue: 0.3, alpha: 1)).cgImage!
        for filter in PhotoFilter.allCases {
            let out = FilterEngine.apply(filter, to: photo)
            XCTAssertEqual(out.width, photo.width, filter.rawValue)
            XCTAssertEqual(out.height, photo.height, filter.rawValue)
        }
        let source = pixel(photo, 0.5, 0.5)
        let warm = pixel(FilterEngine.apply(.warm, to: photo), 0.5, 0.5), cool = pixel(FilterEngine.apply(.cool, to: photo), 0.5, 0.5)
        XCTAssertGreaterThan(warm[0] - warm[2], source[0] - source[2], "hangat harus lebih merah daripada biru")
        XCTAssertLessThan(cool[0] - cool[2], source[0] - source[2], "sejuk harus lebih biru")
        let mono = pixel(FilterEngine.apply(.mono, to: photo), 0.5, 0.5)
        XCTAssertEqual(mono[0], mono[2], accuracy: 4)
    }

    @MainActor
    func testStripPrintsTwiceOn4RPage() {
        let art = solid(.red, 600, 1800)
        let sheet = PrintSheet.make(artwork: PixelSize(width: 600, height: 1800), artworkPaper: .strip)
        let renderer = SheetRenderer(image: art, sheet: sheet, copies: 2)
        XCTAssertEqual(renderer.numberOfPages, 2)
        let page = CGRect(x: 0, y: 0, width: 288, height: 432)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: page.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(page)
            renderer.draw(in: page)
        }.cgImage!
        for point in [(0.02, 0.02), (0.48, 0.5), (0.52, 0.5), (0.98, 0.98)] {
            assertColor(pixel(image, point.0, point.1), [255, 0, 0], "\(point)")
        }
    }
}

@MainActor
final class StudioTests: XCTestCase {
    private var root: URL!
    private var app: AppModel!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let defaults = UserDefaults(suiteName: "test")!
        defaults.removePersistentDomain(forName: "test")
        app = try AppModel(root: root, defaults: defaults)
        app.settings.cameraSource = .simulated
    }
    override func tearDown() async throws { try FileManager.default.removeItem(at: root) }

    private func wait(_ what: String, _ condition: () -> Bool) async throws {
        for _ in 0..<150 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTFail("Terlalu lama: \(what)")
    }

    private func makeEvent(_ layouts: [TemplateLayout]) -> BoothEvent {
        var event = BoothEvent(name: "Uji", date: Date())
        event.templateIDs = layouts.map { layout in
            let template = TemplateFactory.make(layout, orientation: .landscape)
            app.library.save(template)
            return template.id
        }
        event.capture.countdownSeconds = 1
        event.capture.reviewSeconds = 1
        event.capture.offerFilters = false
        app.library.save(event)
        return event
    }

    func testLiveModeFramesEveryPhotoAndQueuesUploads() async throws {
        let event = makeEvent([.classic])
        let studio = Studio(app: app, event: event)
        studio.enterLive()
        studio.triggerShutter()
        studio.triggerShutter()
        try await wait("dua hasil") { studio.sessions.count == 2 }
        studio.leave()
        XCTAssertEqual(studio.sessions.map(\.number), [2, 1])
        for session in studio.sessions {
            let url = app.library.url(event, result: try XCTUnwrap(session.resultFile))
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        }
        try await wait("antrean") { self.app.uploads.waitingCount == 4 }

        // Semua kembali utuh setelah aplikasi dibuka ulang.
        let reopened = try AppModel(root: root, defaults: UserDefaults(suiteName: "test")!)
        XCTAssertEqual(reopened.library.sessions(for: event.id).count, 2)
        XCTAssertEqual(reopened.uploads.waitingCount, 4)
        XCTAssertEqual(reopened.library.event(event.id)?.nextSessionNumber, 3)
    }

    func testBoothRunsStripFromStartToResult() async throws {
        let studio = Studio(app: app, event: makeEvent([.strip3]))
        studio.enterBooth()
        studio.startGuestSession()
        try await wait("layar hasil") { if case .result = studio.machine.phase { return true } else { return false } }
        XCTAssertEqual(studio.latest?.shots.count, 3)
        XCTAssertNotNil(studio.latest?.gifFile)
        studio.send(.finish)
        XCTAssertEqual(studio.machine.phase, .attract)
        XCTAssertEqual(studio.sessions.count, 1)
        studio.leave()
    }

    func testRemakeKeepsOriginalWhenFirstSessionDeleted() async throws {
        let event = makeEvent([.classic, .plain])
        let studio = Studio(app: app, event: event)
        studio.enterLive()
        studio.triggerShutter()
        try await wait("hasil pertama") { studio.sessions.count == 1 && !studio.isRendering }
        let first = studio.sessions[0]
        let remade = await studio.remake(first, template: TemplateFactory.make(.plain), filter: .mono)
        XCTAssertNotNil(remade)
        studio.delete(first)
        let original = app.library.url(event, original: first.shots[0].file)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path), "foto asli masih dipakai sesi kedua")
        studio.leave()
    }
}
