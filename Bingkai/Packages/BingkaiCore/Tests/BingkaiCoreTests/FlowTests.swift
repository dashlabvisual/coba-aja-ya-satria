import XCTest
@testable import BingkaiCore

final class BoothMachineTests: XCTestCase {
    private func machine(review: Int = 2) -> BoothMachine {
        BoothMachine(config: .init(countdown: 2, review: review, resultTimeout: 3, photoTimeout: 4))
    }

    func testFullStripSessionWithRetake() {
        var m = machine()
        let a = UUID(), b = UUID(), c = UUID()
        XCTAssertEqual(m.handle(.start(templateCount: 1, shotCount: 2)), [])
        XCTAssertEqual(m.phase, .countdown(shot: 0, remaining: 2))
        XCTAssertEqual(m.handle(.tick), [])
        XCTAssertEqual(m.handle(.tick), [.fireShutter])
        XCTAssertEqual(m.handle(.photo(a)), [])
        XCTAssertEqual(m.handle(.retake), [.discard(a)])
        XCTAssertEqual(m.phase, .countdown(shot: 0, remaining: 2))
        _ = m.handle(.tick); _ = m.handle(.tick)
        _ = m.handle(.photo(b))
        XCTAssertEqual(m.handle(.accept), [])
        XCTAssertEqual(m.phase, .countdown(shot: 1, remaining: 2))
        _ = m.handle(.tick); _ = m.handle(.tick)
        _ = m.handle(.photo(c))
        _ = m.handle(.tick)
        XCTAssertEqual(m.handle(.tick), [.compose([b, c])])
        _ = m.handle(.composed)
        XCTAssertEqual(m.phase, .result(remaining: 3))
        _ = m.handle(.tick); _ = m.handle(.interact); _ = m.handle(.tick); _ = m.handle(.tick)
        XCTAssertEqual(m.handle(.tick), [.reset])
        XCTAssertEqual(m.phase, .attract)
    }

    func testPhotographerFiresDuringCountdown() {
        var m = machine(review: 0)
        let a = UUID()
        _ = m.handle(.start(templateCount: 1, shotCount: 1))
        XCTAssertEqual(m.handle(.photo(a)), [.compose([a])])
    }

    func testSecondShotDuringReviewReplacesFirst() {
        var m = machine()
        let a = UUID(), b = UUID()
        _ = m.handle(.start(templateCount: 1, shotCount: 1))
        _ = m.handle(.photo(a))
        XCTAssertEqual(m.handle(.photo(b)), [.discard(a)])
        XCTAssertEqual(m.handle(.accept), [.compose([b])])
    }

    func testMissingPhotoFailsThenRetriesSameShot() {
        var m = machine(review: 0)
        let a = UUID()
        _ = m.handle(.start(templateCount: 1, shotCount: 2))
        _ = m.handle(.photo(a))
        _ = m.handle(.tick); _ = m.handle(.tick)
        for _ in 0..<4 { _ = m.handle(.tick) }
        guard case .failed = m.phase else { return XCTFail("harus gagal, bukan menunggu selamanya") }
        _ = m.handle(.retry)
        XCTAssertEqual(m.phase, .countdown(shot: 1, remaining: 2))
        XCTAssertEqual(m.shots, [a], "foto pertama tidak boleh hilang")
    }

    func testPhotoArrivingAfterTimeoutIsStillUsed() {
        var m = machine(review: 0)
        let a = UUID()
        _ = m.handle(.start(templateCount: 1, shotCount: 1))
        for _ in 0..<6 { _ = m.handle(.tick) }
        guard case .failed = m.phase else { return XCTFail() }
        XCTAssertEqual(m.handle(.photo(a)), [.compose([a])])
    }

    func testComposeFailureRetriesComposition() {
        var m = machine(review: 0)
        let a = UUID()
        _ = m.handle(.start(templateCount: 1, shotCount: 1))
        _ = m.handle(.photo(a))
        _ = m.handle(.failure("memori"))
        XCTAssertEqual(m.handle(.retry), [.compose([a])])
    }

    func testChoosesTemplateWhenSeveral() {
        var m = machine()
        _ = m.handle(.start(templateCount: 3, shotCount: 1))
        XCTAssertEqual(m.phase, .choosingTemplate)
        _ = m.handle(.choose(shotCount: 4))
        XCTAssertEqual(m.shotCount, 4)
        XCTAssertEqual(m.handle(.finish), [.reset])
    }

    func testPhotoOnAttractScreenIsIgnored() {
        var m = machine()
        XCTAssertEqual(m.handle(.photo(UUID())), [])
        XCTAssertEqual(m.phase, .attract)
    }
}

final class CameraCatalogTests: XCTestCase {
    private func item(_ name: String, _ t: Double = 1) -> CameraItem {
        CameraItem(name: name, size: 10, folder: "100CANON", createdAt: Date(timeIntervalSince1970: t))
    }

    func testOldCardContentIsNotImported() {
        var tracker = CatalogTracker()
        tracker.connect(deviceID: "cam")
        XCTAssertTrue(tracker.added([item("IMG_1.JPG"), item("IMG_2.JPG")]).isEmpty)
        XCTAssertTrue(tracker.catalogReady().isEmpty)
        XCTAssertEqual(tracker.added([item("IMG_3.JPG")]).map(\.name), ["IMG_3.JPG"])
        XCTAssertTrue(tracker.added([item("IMG_3.JPG")]).isEmpty, "laporan ganda tidak boleh mengimpor dua kali")
        XCTAssertTrue(tracker.added([item("MVI_4.MP4")]).isEmpty)
    }

    func testPhotosTakenWhileCableWasLooseAreRecovered() {
        var tracker = CatalogTracker()
        tracker.connect(deviceID: "cam")
        _ = tracker.added([item("IMG_1.JPG")])
        _ = tracker.catalogReady()
        tracker.disconnect()
        tracker.connect(deviceID: "cam")
        _ = tracker.added([item("IMG_1.JPG"), item("IMG_2.JPG")])
        XCTAssertEqual(tracker.catalogReady().map(\.name), ["IMG_2.JPG"])
    }

    func testOldPhotosOnAnotherCardAreNotImported() {
        var tracker = CatalogTracker()
        tracker.connect(deviceID: "cam")
        _ = tracker.added([item("IMG_1.JPG")])
        _ = tracker.catalogReady()
        tracker.disconnect()
        // Bodi kedua dengan model sama, atau kartu yang ditukar.
        tracker.connect(deviceID: "cam")
        _ = tracker.added([item("IMG_801.JPG"), item("IMG_802.JPG")])
        XCTAssertTrue(tracker.catalogReady().isEmpty)
        XCTAssertEqual(tracker.added([item("IMG_803.JPG")]).map(\.name), ["IMG_803.JPG"])
    }

    func testFirstPhotosOnEmptyCardAreRecovered() {
        var tracker = CatalogTracker()
        tracker.connect(deviceID: "cam")
        _ = tracker.catalogReady()
        tracker.disconnect()
        tracker.connect(deviceID: "cam")
        _ = tracker.added([item("IMG_1.JPG")])
        XCTAssertEqual(tracker.catalogReady().map(\.name), ["IMG_1.JPG"])
    }

    func testReusedFileNameAfterFormatIsNew() {
        var tracker = CatalogTracker()
        tracker.connect(deviceID: "cam")
        _ = tracker.added([item("IMG_1.JPG", 1)])
        _ = tracker.catalogReady()
        XCTAssertEqual(tracker.added([item("IMG_1.JPG", 99)]).count, 1)
    }

    func testRawJpegPairDeliversJpegOnceInEitherOrder() {
        let now = Date(timeIntervalSince1970: 0)
        for names in [["A.CR3", "A.JPG"], ["A.JPG", "A.CR3"]] {
            var filter = RawPairFilter()
            var out = names.flatMap { filter.push([item($0)], now: now) }
            out += filter.flush(now: now.addingTimeInterval(10))
            XCTAssertEqual(out.map(\.name), ["A.JPG"])
        }
    }

    func testRawOnlyIsDeliveredAfterHold() {
        var filter = RawPairFilter(holdSeconds: 2)
        let now = Date(timeIntervalSince1970: 0)
        XCTAssertTrue(filter.push([item("B.ARW")], now: now).isEmpty)
        XCTAssertTrue(filter.flush(now: now.addingTimeInterval(1)).isEmpty)
        XCTAssertEqual(filter.flush(now: now.addingTimeInterval(2)).map(\.name), ["B.ARW"])
        XCTAssertFalse(filter.isHolding)
    }
}

final class PTPTests: XCTestCase {
    func testCommandContainerLayout() {
        let data = PTPCommand(PTPCode.initiateCapture, [0, 1]).encoded(transaction: 5)
        XCTAssertEqual([UInt8](data), [20, 0, 0, 0, 1, 0, 0x0E, 0x10, 5, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0])
    }

    func testResponseParsing() {
        XCTAssertEqual(PTPResponse(Data([12, 0, 0, 0, 3, 0, 0x01, 0x20, 1, 0, 0, 0]))?.isOK, true)
        XCTAssertEqual(PTPResponse(Data([12, 0, 0, 0, 3, 0, 0x19, 0x20, 1, 0, 0, 0]))?.code, PTPCode.deviceBusy)
        XCTAssertNil(PTPResponse(Data([12, 0, 0, 0, 2, 0, 1, 0x20, 1, 0, 0, 0])))
        XCTAssertNil(PTPResponse(Data([1, 2])))
    }

    private func deviceInfo(ops: [UInt16], maker: String, model: String) -> Data {
        func string(_ s: String) -> Data {
            var d = Data([UInt8(s.utf16.count + 1)])
            s.utf16.forEach { d.appendLE($0) }
            d.appendLE(UInt16(0))
            return d
        }
        func array(_ a: [UInt16]) -> Data {
            var d = Data(); d.appendLE(UInt32(a.count)); a.forEach { d.appendLE($0) }; return d
        }
        var d = Data()
        d.appendLE(UInt16(100)); d.appendLE(UInt32(0xB)); d.appendLE(UInt16(100))
        d += string("ext"); d.appendLE(UInt16(0))
        d += array(ops) + array([0x4002]) + array([]) + array([0x3801]) + array([0x3801])
        d += string(maker) + string(model)
        return d
    }

    func testDeviceInfoWithAndWithoutHeader() throws {
        let body = deviceInfo(ops: [0x1001, 0x100E], maker: "Canon Inc.", model: "EOS R6")
        XCTAssertEqual(PTPDeviceInfo(body)?.model, "EOS R6")
        var framed = Data()
        framed.appendLE(UInt32(body.count + 12)); framed.appendLE(UInt16(2)); framed.appendLE(PTPCode.getDeviceInfo); framed.appendLE(UInt32(1))
        framed += body
        XCTAssertEqual(PTPDeviceInfo(framed)?.operations, [0x1001, 0x100E])
        XCTAssertNil(PTPDeviceInfo(body.prefix(30)), "data terpotong tidak boleh membuat aplikasi berhenti")
    }

    func testShutterPlanPerVendor() {
        func plan(_ ops: Set<UInt16>, _ maker: String) -> ShutterPlan? {
            .choose(for: PTPDeviceInfo(vendorExtension: 0, operations: ops, manufacturer: maker, model: ""))
        }
        let canon = plan([0x9114, 0x9115, 0x9128, 0x9129, 0x100E], "Canon")
        XCTAssertEqual(canon?.commands.last?.code, PTPCode.canonReleaseOn)
        XCTAssertEqual(canon?.cleanup.last, PTPCommand(PTPCode.canonSetRemoteMode, [0]), "tombol bodi harus dilepas lagi")
        XCTAssertEqual(plan([0x9207, 0x100E], "Nikon Corporation")?.name, "Nikon")
        XCTAssertEqual(plan([0x100E], "FUJIFILM")?.name, "PTP standar")
        XCTAssertNil(plan([0x1001], "Sony"))
    }
}
