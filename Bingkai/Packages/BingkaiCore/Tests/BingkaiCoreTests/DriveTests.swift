import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import BingkaiCore

final class DriveTests: XCTestCase {
    private let chunk = 256 * 1024
    private var drive: FakeDrive!
    private var tokens: FakeTokens!
    private var client: DriveClient!
    private var folder: URL!
    private var savedMap: Box<DriveFolderMap>!

    override func setUpWithError() throws {
        drive = FakeDrive()
        tokens = FakeTokens()
        client = DriveClient(transport: drive, tokens: tokens, chunkSize: chunk)
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        savedMap = Box(DriveFolderMap(account: "a"))
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func file(_ bytes: Int) throws -> (URL, Data) {
        let data = Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0 &* 31 ^ ($0 >> 8)) })
        let url = folder.appendingPathComponent("\(UUID().uuidString).jpg")
        try data.write(to: url)
        return (url, data)
    }

    private func sync(_ map: DriveFolderMap? = nil) -> DriveSync {
        let saved = savedMap!
        return DriveSync(client: client, map: map ?? saved.value, save: { saved.value = $0 })
    }

    private func fixture(layout: DriveLayout = .perSession) -> (BoothEvent, BoothSession) {
        var event = BoothEvent(name: "Rani & Dimas", date: Date(timeIntervalSince1970: 1_798_200_000))
        event.drive.layout = layout
        return (event, BoothSession(eventID: event.id, number: 7, createdAt: event.date))
    }

    private func job(_ event: BoothEvent, _ session: BoothSession, _ url: URL, kind: UploadKind = .result, id: String? = nil) -> UploadJob {
        UploadJob(eventID: event.id, sessionID: session.id, kind: kind, path: url.lastPathComponent,
                  remoteName: Naming.result(session), driveID: id)
    }

    func testUploadsInChunksAndPreservesBytes() async throws {
        let (event, session) = fixture()
        let (url, data) = try file(chunk * 2 + 777)
        let seen = Box<[Double]>([])
        try await sync().run(job(event, session, url), event: event, session: session, fileURL: url,
                             update: { _ in }, progress: { seen.value.append($0) })
        XCTAssertEqual(drive.filePaths.count, 1)
        XCTAssertTrue(drive.filePaths[0].hasPrefix("Bingkai Photobooth/2026-12-"))
        XCTAssertTrue(drive.filePaths[0].hasSuffix("/sesi-007-hasil.jpg"))
        XCTAssertEqual(drive.items.values.first { !$0.isFolder }?.data, data)
        XCTAssertEqual(seen.value.count, 3)
        XCTAssertEqual(seen.value.last, 1)
    }

    func testFileThatIsExactMultipleOfChunk() async throws {
        let (event, session) = fixture()
        let (url, data) = try file(chunk * 2)
        try await sync().run(job(event, session, url), event: event, session: session, fileURL: url, update: { _ in })
        XCTAssertEqual(drive.items.values.first { !$0.isFolder }?.data, data)
    }

    func testResumesAfterConnectionDropsWithoutDuplicating() async throws {
        let (event, session) = fixture()
        let (url, data) = try file(chunk * 3 + 5)
        let stored = Box(job(event, session, url))
        var puts = 0
        drive.intercept = { request, _ in
            guard request.httpMethod == "PUT" else { return nil }
            puts += 1
            if puts == 3 { throw URLError(.networkConnectionLost) }
            return nil
        }
        do {
            try await sync().run(stored.value, event: event, session: session, fileURL: url, update: { stored.value = $0 })
            XCTFail("harus gagal")
        } catch let error as DriveError { XCTAssertEqual(error.disposition, .retry) }
        XCTAssertNotNil(stored.value.sessionURI)

        // Aplikasi dibuka lagi: hanya peta folder dan tugas tersimpan yang tersisa.
        let before = drive.log.count
        try await sync().run(stored.value, event: event, session: session, fileURL: url, update: { stored.value = $0 })
        XCTAssertEqual(drive.filePaths.count, 1)
        XCTAssertEqual(drive.items.values.first { !$0.isFolder }?.data, data)
        // Satu cek status dan dua potongan sisa, bukan mengulang dari nol.
        XCTAssertEqual(drive.log[before...].filter { $0.hasPrefix("PUT") }.count, 3)
    }

    func testExpiredSessionRestarts() async throws {
        let (event, session) = fixture()
        let (url, data) = try file(chunk + 9)
        var stale = job(event, session, url)
        stale.sessionURI = URL(string: "https://upload.fake/hilang")
        try await sync().run(stale, event: event, session: session, fileURL: url, update: { _ in })
        XCTAssertEqual(drive.items.values.first { !$0.isFolder }?.data, data)
    }

    func testLostResponseAfterFinishIsNotUploadedTwice() async throws {
        let (event, session) = fixture()
        let (url, _) = try file(100)
        let stored = Box(job(event, session, url))
        try await sync().run(stored.value, event: event, session: session, fileURL: url, update: { stored.value = $0 })
        // Jawaban sukses tidak pernah sampai dan alamat sesi hilang.
        stored.value.sessionURI = nil
        try await sync().run(stored.value, event: event, session: session, fileURL: url, update: { _ in })
        XCTAssertEqual(drive.filePaths.count, 1)
    }

    func testRefreshesExpiredTokenOnce() async throws {
        tokens.current = "basi"
        _ = try await client.generateIDs(count: 3)
        XCTAssertEqual(tokens.refreshes, 1)
    }

    func testGuestLinkIsKnownOfflineAndMatchesUploadedFolder() async throws {
        let (event, session) = fixture()
        let first = sync()
        try await first.refillReserveIfNeeded()
        drive.intercept = { _, _ in throw URLError(.notConnectedToInternet) }
        let target = await first.reserveGuestTarget(event: event, sessionID: session.id)
        let link = try XCTUnwrap(target?.link)

        drive.intercept = nil
        let (url, _) = try file(10)
        try await sync().run(job(event, session, url), event: event, session: session, fileURL: url, update: { _ in })
        let id = link.lastPathComponent
        XCTAssertEqual(drive.items[id]?.name.hasPrefix("Sesi 007 - "), true)
        // Hanya folder sesi yang dibuka untuk tamu, bukan folder acara.
        XCTAssertEqual(drive.shared, [id])
    }

    func testFlatLayoutSharesOnlyResultFile() async throws {
        let (event, session) = fixture(layout: .flat)
        let sync = sync()
        try await sync.refillReserveIfNeeded()
        let target = await sync.reserveGuestTarget(event: event, sessionID: session.id)
        let id = try XCTUnwrap(target?.resultFileID)
        let (url, _) = try file(10)
        try await sync.run(job(event, session, url, id: id), event: event, session: session, fileURL: url, update: { _ in })
        try await sync.run(job(event, session, url, kind: .original), event: event, session: session, fileURL: url, update: { _ in })
        XCTAssertEqual(drive.shared, [id])
        XCTAssertTrue(drive.path(id).contains("/Hasil/"))
        XCTAssertTrue(drive.filePaths.contains { $0.contains("/Foto asli/") })
    }

    func testNoPublicLinkWhenDisabled() async throws {
        var (event, session) = fixture()
        event.drive.guestLinks = false
        let sync = sync()
        try await sync.refillReserveIfNeeded()
        let target = await sync.reserveGuestTarget(event: event, sessionID: session.id)
        XCTAssertNil(target)
        let (url, _) = try file(10)
        try await sync.run(job(event, session, url), event: event, session: session, fileURL: url, update: { _ in })
        XCTAssertTrue(drive.shared.isEmpty)
    }

    func testRecreatesEventFolderDeletedByUser() async throws {
        let (event, session) = fixture()
        let (url, _) = try file(10)
        let sync = sync()
        try await sync.run(job(event, session, url), event: event, session: session, fileURL: url, update: { _ in })
        drive.remove(savedMap.value.entries[DriveFolderMap.eventKey(event.id)]!.id)

        let next = BoothSession(eventID: event.id, number: 8, createdAt: event.date)
        do {
            try await sync.run(job(event, next, url), event: event, session: next, fileURL: url, update: { _ in })
            XCTFail("harus meminta folder dibuat ulang")
        } catch let error as DriveError { XCTAssertEqual(error, .parentMissing) }
        try await sync.run(job(event, next, url), event: event, session: next, fileURL: url, update: { _ in })
        XCTAssertTrue(drive.filePaths.contains { $0.hasSuffix("sesi-008-hasil.jpg") })
        XCTAssertEqual(drive.items.values.filter { $0.tag == "root" }.count, 1, "folder akar tidak boleh ganda")
    }

    func testReusesRootAfterReinstall() async throws {
        let (event, session) = fixture()
        let (url, _) = try file(10)
        try await sync().run(job(event, session, url), event: event, session: session, fileURL: url, update: { _ in })
        let (other, otherSession) = fixture()
        try await sync(DriveFolderMap(account: "a")).run(job(other, otherSession, url), event: other, session: otherSession, fileURL: url, update: { _ in })
        XCTAssertEqual(drive.items.values.filter { $0.tag == "root" }.count, 1)
    }

    func testErrorClassification() {
        func classify(_ status: Int, _ reason: String) -> DriveError.Disposition {
            DriveClient.error(from: drive.error(status, reason)).disposition
        }
        XCTAssertEqual(classify(403, "storageQuotaExceeded"), .pause)
        XCTAssertEqual(classify(403, "userRateLimitExceeded"), .retry)
        XCTAssertEqual(classify(429, "x"), .retry)
        XCTAssertEqual(classify(503, "x"), .retry)
        XCTAssertEqual(classify(401, "x"), .pause)
        XCTAssertEqual(classify(403, "insufficientFilePermissions"), .fail)
    }

    func testMissingLocalFileFailsPermanently() async throws {
        let (event, session) = fixture()
        let gone = folder.appendingPathComponent("hilang.jpg")
        do {
            try await sync().run(job(event, session, gone), event: event, session: session, fileURL: gone, update: { _ in })
            XCTFail("harus gagal")
        } catch let error as DriveError { XCTAssertEqual(error.disposition, .fail) }
    }

    func testPlannerPrefersResultsAndRespectsBackoff() {
        let now = Date(timeIntervalSince1970: 1000)
        let e = UUID(), s = UUID()
        let original = UploadJob(eventID: e, sessionID: s, kind: .original, path: "a", remoteName: "a", createdAt: now)
        var result = UploadJob(eventID: e, sessionID: s, kind: .result, path: "b", remoteName: "b", createdAt: now.addingTimeInterval(5))
        XCTAssertEqual(UploadPlanner.next([original, result], now: now)?.kind, .result)
        result.fail(.offline(""), now: now)
        XCTAssertEqual(UploadPlanner.next([original, result], now: now)?.kind, .original)
        XCTAssertEqual(UploadPlanner.next([original, result], now: now.addingTimeInterval(3))?.kind, .result)
        XCTAssertEqual(UploadPlanner.backoff(50), 300)
        result.fail(.storageFull, now: now)
        XCTAssertEqual(result.state, .waiting, "penyimpanan penuh tidak boleh membuang tugas")
    }
}
