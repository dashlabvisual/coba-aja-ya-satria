@testable import BingkaiCore
import XCTest

/// Tiruan Sony a7 IV di tingkat protokol. Daftar properti, tipe data, dan nilainya diambil
/// dari rekaman ILCE-7M4 asli di libgphoto2 (camlibs/ptp2/cameras/sony-a7m4.txt).
@MainActor
private final class FakeA7M4 {
    struct Shot { var name: String; var format: UInt16; var data: Data }

    var clock = Date(timeIntervalSince1970: 1_000)
    var memory: [Shot] = []
    var nextShot: [Shot] = [Shot(name: "DSC00001.JPG", format: 0x3801, data: Data(repeating: 7, count: 5000))]
    var destination: UInt16 = 1
    var transferFormat: UInt8 = 2
    var drive: UInt32 = 1
    var imageSize: UInt8 = 2
    var focusWorks = true
    var needsFraming = false
    var refusesGetObject = false
    var unplugged = false
    var emptyInfoReplies = 1
    var usesSecondList = true
    private(set) var phase = 0
    private(set) var priority: UInt8 = 0
    private(set) var isHalf = false
    private(set) var isFull = false
    private(set) var maxConcurrent = 0
    private var running = 0
    private var pendingReads = 0
    private var firedAt: Date?
    private var readTo = 0
    private(set) var readWhileWriting = false

    private let ok = PTPResponse(Data([12, 0, 0, 0, 3, 0, 0x01, 0x20, 0, 0, 0, 0]))
    private func fail(_ code: UInt16) -> PTPReply {
        PTPReply(response: PTPResponse(Data([12, 0, 0, 0, 3, 0, UInt8(code & 0xFF), UInt8(code >> 8), 0, 0, 0, 0])))
    }

    func pause(_ seconds: Double) async {
        clock += seconds
        await Task.yield()
    }

    func answer(_ command: PTPCommand, _ out: Data?) async -> PTPReply {
        running += 1
        maxConcurrent = max(maxConcurrent, running)
        await Task.yield()
        defer { running -= 1 }
        clock += 0.02
        if unplugged { return PTPReply(response: nil, problem: "Perangkat terputus") }

        var payload = out
        if needsFraming, let raw = out {
            guard raw.count > 12 else { return fail(0x2002) }
            payload = raw.dropFirst(12)
        }
        let bytes = [UInt8](payload ?? Data())
        switch command.code {
        case 0x9201:
            phase = Int(command.parameters[0])
            return PTPReply(response: ok, data: Data(count: 8))
        case 0x9202:
            guard phase == 2 else { return fail(0x2002) }
            if emptyInfoReplies > 0 { emptyInfoReplies -= 1; return PTPReply(response: ok) }
            return PTPReply(response: ok, data: Data([0x2C, 1, 1, 0, 0, 0, 0x15, 0xD2, 0, 0, 0, 0]))
        case 0x9205:
            switch UInt16(command.parameters[0]) {
            case 0xD25A: priority = bytes[0]
            case 0xD222: destination = UInt16(bytes[0])
            case 0xD269: transferFormat = bytes[0]
            default: return fail(0x200A)
            }
            return PTPReply(response: ok)
        case 0x9207:
            guard phase == 3, bytes.count == 2 else { return fail(0x2002) }
            if command.parameters[0] == 0xD2C1 { isHalf = bytes[0] == 2 }
            if command.parameters[0] == 0xD2C2 {
                isFull = bytes[0] == 2
                if isFull, isHalf, focusWorks { firedAt = clock }
            }
            return PTPReply(response: ok)
        case 0x9209:
            guard phase == 3 else { return fail(0x2002) }
            return PTPReply(response: ok, data: propertyData())
        case 0x1008:
            guard ready, let shot = memory.first else { readWhileWriting = true; return fail(0x2009) }
            readTo = 0
            return PTPReply(response: ok, data: Self.objectInfo(shot))
        case 0x1009:
            guard ready, let shot = memory.first else { readWhileWriting = true; return fail(0x2009) }
            if refusesGetObject { return fail(0x2002) }
            memory.removeFirst()
            return PTPReply(response: ok, data: shot.data)
        case 0x101B:
            guard ready, let shot = memory.first else { return fail(0x2009) }
            let start = Int(command.parameters[1])
            let part = shot.data.dropFirst(start).prefix(Int(command.parameters[2]))
            if start + part.count == shot.data.count { memory.removeFirst() }
            return PTPReply(response: ok, data: Data(part))
        default: return fail(0x2005)
        }
    }

    /// Foto baru boleh dibaca 0,6 detik setelah shutter.
    private var ready: Bool { firedAt == nil }
    private var memoryStatus: UInt16 {
        if let firedAt {
            guard clock.timeIntervalSince(firedAt) > 0.6 else { return clock.timeIntervalSince(firedAt) > 0.2 ? 1 : 0 }
            self.firedAt = nil
            memory += nextShot
        }
        return memory.isEmpty ? 0 : 0x8000 + UInt16(memory.count)
    }

    func shootOnBody() { firedAt = clock }

    private func propertyData() -> Data {
        var body = Data(), count: UInt32 = 0
        func add(_ code: UInt16, _ type: UInt16, form: UInt8, _ write: (inout Data) -> Void) {
            count += 1
            body.appendLE(code); body.appendLE(type); body.append(1); body.append(1)
            write(&body); write(&body) // bawaan, lalu sekarang
            body.append(form)
        }
        func list(_ values: [UInt8]) { body.appendLE(UInt16(values.count)); body.append(contentsOf: values) }
        add(0x5004, 2, form: 2) { $0.append(20) }
        list([16, 20, 19, 18, 17, 4, 3, 2, 1])
        if usesSecondList { list([16, 20]) }
        add(0x5007, 4, form: 1) { $0.appendLE(UInt16(800)) }
        for value: UInt16 in [560, 3200, 1] { body.appendLE(value) }
        add(0x5013, 6, form: 2) { $0.appendLE(self.drive) }
        body.appendLE(UInt16(2)); body.appendLE(UInt32(1)); body.appendLE(UInt32(0x8010))
        if usesSecondList { body.appendLE(UInt16(0)) }
        add(0xD203, 2, form: 0) { $0.append(self.imageSize) }
        add(0xD2FF, 0xFFFF, form: 0) { $0.append(2); $0.appendLE(UInt16(65)); $0.appendLE(UInt16(0)) } // teks "A"
        add(0xD2FE, 0x4004, form: 0) { $0.appendLE(UInt32(2)); $0.appendLE(UInt16(9)); $0.appendLE(UInt16(9)) }
        add(0xD213, 2, form: 0) { $0.append(self.isHalf ? (self.focusWorks ? 2 : 3) : 1) }
        add(0xD218, 2, form: 1) { $0.append(80) }
        body.append(contentsOf: [255, 100, 1])
        add(0xD222, 4, form: 0) { $0.appendLE(self.destination) }
        add(0xD269, 2, form: 0) { $0.append(self.transferFormat) }
        let status = memoryStatus
        add(0xD215, 4, form: 0) { $0.appendLE(status) }
        var data = Data()
        data.appendLE(count); data.appendLE(UInt32(0))
        return data + body
    }

    private static func objectInfo(_ shot: Shot) -> Data {
        var d = Data()
        d.appendLE(UInt32(0x10001)); d.appendLE(shot.format); d.appendLE(UInt16(0)); d.appendLE(UInt32(shot.data.count))
        d.append(Data(count: 40))
        d.append(UInt8(shot.name.count + 1))
        shot.name.utf16.forEach { d.appendLE($0) }
        d.appendLE(UInt16(0))
        return d
    }
}

@MainActor
final class SonyRemoteTests: XCTestCase {
    private func make(_ camera: FakeA7M4) -> (SonyRemote, () -> [String]) {
        let remote = SonyRemote(link: camera.answer, pause: camera.pause, now: { camera.clock })
        var names: [String] = []
        remote.onPhoto = { name, _ in names.append(name) }
        return (remote, { names })
    }

    func testRemoteModeIsRecognisedFromOperations() {
        func info(_ ops: Set<UInt16>, _ maker: String = "Sony Corporation") -> PTPDeviceInfo {
            PTPDeviceInfo(vendorExtension: 0x11, operations: ops, manufacturer: maker, model: "ILCE-7M4")
        }
        XCTAssertTrue(SonyRemote.isRemoteMode(info([0x1001, 0x9201, 0x9202, 0x9207])))
        XCTAssertFalse(SonyRemote.isRemoteMode(info([0x1001, 0x1009])), "mode MTP")
        XCTAssertFalse(SonyRemote.isRemoteMode(info([0x9201, 0x9202], "Nikon Corporation")), "kode yang sama milik Nikon")
    }

    func testCaptureDeliversPhotoAndReleasesButtons() async throws {
        let camera = FakeA7M4()
        let (remote, names) = make(camera)
        try await remote.connect()
        XCTAssertEqual(camera.priority, 1)
        let started = camera.clock
        let message = await remote.capture()
        XCTAssertNil(message)
        XCTAssertGreaterThan(camera.clock.timeIntervalSince(started), 2.5, "bodi butuh jeda setelah tersambung")
        XCTAssertFalse(camera.isHalf || camera.isFull)
        for _ in 0..<10 { try await remote.poll(); await camera.pause(0.3) }
        XCTAssertEqual(names(), ["DSC00001.JPG"])
        XCTAssertFalse(camera.readWhileWriting, "foto tidak boleh dibaca saat masih ditulis")
    }

    func testShutterOnCameraBodyAlsoArrives() async throws {
        let camera = FakeA7M4()
        let (remote, names) = make(camera)
        try await remote.connect()
        for shot in 1...3 {
            camera.nextShot = [.init(name: "DSC0000\(shot).JPG", format: 0x3801, data: Data([1, 2, 3]))]
            camera.shootOnBody()
            for _ in 0..<6 { try await remote.poll(); await camera.pause(0.3) }
        }
        XCTAssertEqual(names(), ["DSC00001.JPG", "DSC00002.JPG", "DSC00003.JPG"])
    }

    func testRawIsDroppedWhenJpegArrivesButKeptAlone() async throws {
        let camera = FakeA7M4()
        let (remote, names) = make(camera)
        try await remote.connect()
        camera.nextShot = [.init(name: "DSC1.ARW", format: 0xB101, data: Data([1])), .init(name: "DSC1.JPG", format: 0x3801, data: Data([2]))]
        camera.shootOnBody()
        for _ in 0..<6 { try await remote.poll(); await camera.pause(0.3) }
        camera.nextShot = [.init(name: "", format: 0xB101, data: Data([1]))]
        camera.shootOnBody()
        for _ in 0..<6 { try await remote.poll(); await camera.pause(0.3) }
        XCTAssertEqual(names(), ["DSC1.JPG", "SONY_0003.ARW"])
    }

    func testLargePhotoFallsBackToChunks() async throws {
        let camera = FakeA7M4()
        camera.refusesGetObject = true
        let photo = Data((0..<(3 * SonyRemote.chunk + 77)).map { UInt8(truncatingIfNeeded: $0) })
        camera.nextShot = [.init(name: "A.JPG", format: 0x3801, data: photo)]
        let remote = SonyRemote(link: camera.answer, pause: camera.pause, now: { camera.clock })
        var received = Data()
        remote.onPhoto = { received = $1 }
        try await remote.connect()
        camera.shootOnBody()
        for _ in 0..<6 { try await remote.poll(); await camera.pause(0.3) }
        XCTAssertEqual(received, photo)
    }

    func testCardOnlyDestinationIsCorrected() async throws {
        let camera = FakeA7M4()
        camera.destination = 0x10
        camera.transferFormat = 1
        let (remote, _) = make(camera)
        try await remote.connect()
        XCTAssertEqual(camera.destination, 0x11, "tanpa ini foto tidak pernah dikirim ke iPhone")
        XCTAssertEqual(camera.transferFormat, 2)
    }

    func testFramedOutDataIsLearned() async throws {
        let camera = FakeA7M4()
        camera.needsFraming = true
        let (remote, _) = make(camera)
        try await remote.connect()
        XCTAssertEqual(camera.priority, 1)
        let message = await remote.capture()
        XCTAssertNil(message)
    }

    func testFocusFailureIsExplained() async throws {
        let camera = FakeA7M4()
        camera.focusWorks = false
        let (remote, _) = make(camera)
        try await remote.connect()
        let message = await remote.capture()
        XCTAssertEqual(message?.contains("fokus"), true)
        XCTAssertFalse(camera.isHalf || camera.isFull, "tombol harus dilepas juga saat gagal")
    }

    func testUnplugAndReconnect() async throws {
        let camera = FakeA7M4()
        let (remote, names) = make(camera)
        try await remote.connect()
        camera.unplugged = true
        do { try await remote.poll(); XCTFail("harus gagal") } catch {}
        let message = await remote.capture()
        XCTAssertNotNil(message)
        camera.unplugged = false
        try await remote.connect()
        let retry = await remote.capture()
        XCTAssertNil(retry)
        for _ in 0..<6 { try await remote.poll(); await camera.pause(0.3) }
        XCTAssertEqual(names().count, 1)
    }

    func testPollingAndCaptureNeverOverlap() async throws {
        let camera = FakeA7M4()
        let (remote, names) = make(camera)
        try await remote.connect()
        async let first = remote.capture()
        async let second = remote.capture()
        for _ in 0..<200 { try await remote.poll(); await camera.pause(0.05) }
        let messages = await [first, second]
        for _ in 0..<10 { try await remote.poll(); await camera.pause(0.3) }
        XCTAssertEqual(messages, [nil, nil])
        XCTAssertEqual(names().count, 2)
        XCTAssertEqual(camera.maxConcurrent, 1, "satu transaksi PTP pada satu waktu")
    }

    func testAdviceNamesRiskySettings() async throws {
        let camera = FakeA7M4()
        camera.imageSize = 1
        camera.drive = 0x8010
        let (remote, _) = make(camera)
        try await remote.connect()
        XCTAssertEqual(remote.advice.count, 3, "ukuran L, bukan Single, tanpa cadangan kartu")
        camera.imageSize = 2; camera.drive = 1; camera.destination = 0x11; camera.usesSecondList = false
        try await remote.poll()
        XCTAssertEqual(remote.advice, [])
    }

    func testTruncatedDataNeverCrashes() async throws {
        let camera = FakeA7M4()
        _ = await camera.answer(PTPCommand(0x9201, [3, 0, 0]), nil)
        let full = await camera.answer(PTPCommand(0x9209), nil).data
        for length in 0...full.count { _ = SonyProperties(full.prefix(length)); _ = PTPObjectInfo(full.prefix(length)) }
        XCTAssertEqual(SonyProperties(full)?[SonyProperties.battery], 80)
        var framed = Data()
        framed.appendLE(UInt32(full.count + 12)); framed.appendLE(UInt16(2)); framed.appendLE(UInt16(0x9209)); framed.appendLE(UInt32(4))
        XCTAssertEqual(PTPReply.payload(framed + full, of: 0x9209), full)
        XCTAssertEqual(PTPReply.payload(full, of: 0x9209), full)
    }
}
