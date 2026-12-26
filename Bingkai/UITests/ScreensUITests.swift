import XCTest

/// Menekan setiap kendali di alur tamu dan kru, tegak dan rebah, sambil menyimpan tangkapan layar.
/// CI menjalankannya di iPhone terkecil, iPhone terbesar, iPad mini, dan iPad terbesar.
final class ScreensUITests: XCTestCase {
    private var app: XCUIApplication!
    private var suffix = ""

    override func setUp() {
        continueAfterFailure = true
        app = XCUIApplication()
    }

    override func tearDown() {
        if let run = testRun, run.failureCount > 0 { shoot("gagal-\(name.filter(\.isLetter))", audit: false) }
        XCUIDevice.shared.orientation = .portrait
    }

    func testGuestPortrait() { guest(.portrait) }
    func testGuestLandscape() { guest(.landscapeLeft) }
    func testCrewPortrait() { crew(.portrait) }
    func testCrewLandscape() { crew(.landscapeLeft) }

    /// Tanpa kamera terpasang, layar uji harus tetap memandu, bukan menggantung.
    func testCameraGuide() {
        app.launchArguments = ["-demo", "cable"]
        suffix = "tegak"
        app.launch()
        let check = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cek kamera'")).firstMatch
        XCTAssertTrue(check.waitForExistence(timeout: 20))
        sleep(2) // kolom iPad masih bergerak sesaat setelah peluncuran
        reveal(check)
        tap(check)
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        if system.waitForExistence(timeout: 5) { system.buttons.element(boundBy: system.buttons.count - 1).tap() }
        // Simulator yang baru menyala kadang menelan ketukan pertama. Catat keadaannya, lalu ketuk sekali lagi.
        if !app.navigationBars["Cek kamera"].waitForExistence(timeout: 10) {
            print("AUDIT ketukan-ulang | bilah: \(app.navigationBars.allElementsBoundByIndex.map(\.identifier)) | tombol: \(check.exists ? "\(check.frame)" : "tidak ada") | pesan sistem: \(system.exists)")
            tap(check)
        }
        XCTAssertTrue(app.navigationBars["Cek kamera"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Coba ambil foto"].isEnabled, "tanpa kamera tombol uji harus mati")
        shoot("kru-12-kamera-kabel")
        let guide = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Remote Shooting'")).firstMatch
        for _ in 0..<4 where !guide.exists { scrollDown() }
        XCTAssertTrue(guide.exists)
        scrollDown()
        shoot("kru-13-panduan-a7iv")
        tap(app.navigationBars["Cek kamera"].buttons["Selesai"])
    }

    // MARK: Alur

    private func guest(_ orientation: UIDeviceOrientation) {
        open(orientation)
        tap(app.buttons["Mulai Booth tamu"])
        let begin = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Sentuh layar'")).firstMatch
        XCTAssertTrue(begin.waitForExistence(timeout: 15))
        sleep(2)
        shoot("tamu-1-awal")
        begin.tap()

        let start = app.buttons["Mulai foto"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        sleep(2)
        tap(app.buttons["Hitam putih"])
        let strip = app.buttons["Strip tiga foto, 3 foto"]
        for _ in 0..<8 where !isReachable(strip) { scrollFrames() }
        strip.tap()
        XCTAssertTrue(strip.isSelected, "frame yang diketuk harus terpilih")
        sleep(1)
        shoot("tamu-2-frame")
        tap(start)

        sleep(1)
        shoot("tamu-3-hitung", audit: false)
        let accept = app.buttons["Pakai foto ini"]
        XCTAssertTrue(accept.waitForExistence(timeout: 20))
        tap(app.buttons["Ulangi"])
        XCTAssertTrue(accept.waitForExistence(timeout: 20), "mengulang harus memotret lagi")
        shoot("tamu-4-tinjau", audit: false)
        for _ in 0..<3 where accept.waitForExistence(timeout: 20) { accept.tap(); sleep(1) }

        let printing = app.buttons["Cetak 1"]
        XCTAssertTrue(printing.waitForExistence(timeout: 40))
        sleep(2)
        for name in ["Bagikan", "Selesai", "Tambah lembar"] { assertUsable(app.buttons[name]) }
        shoot("tamu-5-hasil")
        tap(app.buttons["Tambah lembar"])
        XCTAssertTrue(app.buttons["Cetak 2"].waitForExistence(timeout: 5))
        tap(app.buttons["Kurangi lembar"])
        XCTAssertTrue(printing.waitForExistence(timeout: 5))
        tap(app.buttons["Selesai"])
        XCTAssertTrue(begin.waitForExistence(timeout: 10))
        tap(app.buttons["Keluar dari mode Booth"])
        tap(app.alerts.buttons["Keluar"])
        XCTAssertTrue(app.buttons["Mulai Booth tamu"].waitForExistence(timeout: 10))
    }

    private func crew(_ orientation: UIDeviceOrientation) {
        open(orientation)
        tap(app.buttons["Mulai Live fotografer"])
        let shutter = app.buttons["Ambil foto"]
        XCTAssertTrue(shutter.waitForExistence(timeout: 15))
        shoot("kru-1-live-kosong")
        for number in 1...4 {
            tap(shutter)
            XCTAssertTrue(app.buttons["Tampilkan sesi \(number)"].waitForExistence(timeout: 20))
        }
        sleep(1)
        for name in ["Cetak", "QR", "Bagikan"] { assertInside(app.buttons[name]) }
        shoot("kru-2-live")
        tap(app.buttons["Tampilkan sesi 3"])
        XCTAssertTrue(app.buttons["Tampilkan sesi 3"].isSelected)
        tap(app.buttons["Cetak"])
        XCTAssertTrue(app.navigationBars["Cetak sesi 3"].waitForExistence(timeout: 10))
        sleep(1)
        shoot("kru-3-cetak")
        tap(app.buttons["Batal"])
        tap(app.buttons["Tutup mode Live"])

        XCTAssertTrue(app.buttons["Mulai Booth tamu"].waitForExistence(timeout: 10))
        sleep(2)
        shoot("kru-4-acara")
        let main = app.buttons["Mulai Booth tamu"].frame.midX / app.windows.firstMatch.frame.width
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sesi 4'")).firstMatch
        reveal(tile)
        tap(tile)
        XCTAssertTrue(app.navigationBars["Sesi 4"].waitForExistence(timeout: 10))
        sleep(1)
        shoot("kru-5-sesi")
        tap(app.navigationBars["Sesi 4"].buttons["Selesai"])

        let check = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cek kamera'")).firstMatch
        for _ in 0..<3 { drag(x: main, from: 0.35, to: 0.85) } // kembali ke atas: baris yang terlewat dilepas dari daftar
        reveal(check, x: main)
        tap(check)
        tap(app.buttons["Coba ambil foto"])
        let arrived = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'sampai di iPhone'")).firstMatch
        for _ in 0..<4 where !arrived.waitForExistence(timeout: 4) { scrollDown() }
        XCTAssertTrue(arrived.exists, "foto uji harus tampil")
        shoot("kru-6-cek-kamera")
        tap(app.navigationBars["Cek kamera"].buttons["Selesai"])

        tap(app.buttons["Lainnya"])
        tap(app.buttons["Ubah acara"])
        XCTAssertTrue(app.navigationBars["Ubah acara"].waitForExistence(timeout: 10))
        shoot("kru-6-ubah-acara")
        tap(app.navigationBars["Ubah acara"].buttons["Batal"])
        for _ in 0..<20 where app.navigationBars["Ubah acara"].exists { usleep(300_000) }

        showEventList()
        shoot("kru-7-daftar")
        tap(app.buttons["Frame"])
        XCTAssertTrue(app.navigationBars["Frame"].waitForExistence(timeout: 10))
        sleep(2)
        shoot("kru-8-pustaka-frame")
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Klasik potret'")).firstMatch)
        XCTAssertTrue(app.navigationBars["Klasik potret"].waitForExistence(timeout: 10))
        sleep(2)
        shoot("kru-9-editor-frame")
        tap(app.navigationBars["Klasik potret"].buttons["Batal"])
        tap(app.navigationBars["Frame"].buttons["Selesai"])
        tap(app.buttons["Pengaturan"])
        XCTAssertTrue(app.navigationBars["Pengaturan"].waitForExistence(timeout: 10))
        shoot("kru-10-pengaturan")
        tap(app.navigationBars["Pengaturan"].buttons.firstMatch)

        tap(app.buttons["Acara baru"])
        let name = app.textFields["Nama acara"]
        XCTAssertTrue(name.waitForExistence(timeout: 10))
        XCTAssertFalse(app.navigationBars["Acara baru"].buttons["Simpan"].isEnabled, "acara tanpa nama tidak boleh disimpan")
        // Tegak: ketuk nama kolomnya. Rebah: ketuk isiannya. Keduanya harus membuka papan ketik.
        // Bingkai kolom sudah mencakup namanya: nama di atas, isian 28 pt di bawah.
        XCTAssertGreaterThanOrEqual(name.frame.height.rounded(), 44, "kolom terlalu pendek untuk jari")
        let onLabel = suffix == "tegak"
        name.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: onLabel ? 0 : 1))
            .withOffset(CGVector(dx: 0, dy: onLabel ? 9 : -14)).tap()
        name.typeText("Uji coba")
        tap(app.navigationBars["Acara baru"].buttons["Simpan"])
        XCTAssertTrue(app.staticTexts["Belum ada hasil"].waitForExistence(timeout: 10) || app.navigationBars["Uji coba"].exists)
        shoot("kru-11-acara-kosong")
    }

    // MARK: Alat bantu

    private func open(_ orientation: UIDeviceOrientation) {
        suffix = orientation == .portrait ? "tegak" : "rebah"
        app.launchArguments = ["-demo", "events"]
        app.launch()
        XCUIDevice.shared.orientation = orientation
        sleep(2)
        showEventList()
        let row = app.staticTexts["Contoh: Resepsi Aula Barat"].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        XCTAssertTrue(app.buttons["Mulai Booth tamu"].waitForExistence(timeout: 10))
    }

    /// Di iPhone daftar acara ada di balik tombol kembali; di iPad sudah terlihat di kolom kiri.
    private func showEventList() {
        // Lembar yang sedang menutup masih menghalangi. Tombol kembali di iPad menyembunyikan kolom, jadi jangan terburu-buru.
        let new = app.buttons["Acara baru"].firstMatch
        _ = new.waitForExistence(timeout: 3)
        for _ in 0..<10 where new.exists && !isReachable(new) { usleep(300_000) }
        if isReachable(new) { return }
        let back = app.navigationBars.buttons.element(boundBy: 0)
        if back.exists { back.tap() }
        XCTAssertTrue(app.buttons["Acara baru"].waitForExistence(timeout: 10))
    }

    /// Menggulir turun sampai elemen terlihat utuh di bawah bilah judul, seperti yang dilakukan orang sebelum mengetuk.
    /// Di layar lebar tiap kolom punya gulirannya sendiri, jadi `x` memilih kolomnya.
    /// Langkah naik lebih pendek dari langkah turun supaya tidak bolak-balik melewati elemen yang sama.
    private func reveal(_ element: XCUIElement, x: CGFloat = 0.55) {
        let window = app.windows.firstMatch.frame
        let top = app.navigationBars.firstMatch.frame.maxY
        let visible = CGRect(x: 0, y: top, width: window.width, height: window.height - top).insetBy(dx: -1, dy: -1)
        for _ in 0..<14 where !(isReachable(element) && visible.contains(element.frame)) {
            if element.exists, element.frame.minY < top { drag(x: x, from: 0.45, to: 0.6) } else { drag(x: x, from: 0.75, to: 0.45) }
        }
    }

    /// XCTest gagal, bukan menjawab tidak, bila ditanya `isHittable` untuk elemen di luar layar.
    private func isReachable(_ element: XCUIElement) -> Bool {
        guard element.exists else { return false }
        let center = CGPoint(x: element.frame.midX, y: element.frame.midY)
        return app.windows.firstMatch.frame.contains(center) && element.isHittable
    }

    /// Dari tengah agak kanan, supaya yang bergerak isi acara dan bukan kolom daftar.
    private func scrollDown() { drag(x: 0.55, from: 0.75, to: 0.35) }

    /// Berhenti sebelum jari diangkat, supaya daftar tidak meluncur melewati tujuan.
    private func drag(x: CGFloat, from: CGFloat, to: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: from)).press(
            forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: to)),
            withVelocity: .default, thenHoldForDuration: 0.2)
    }

    private func scrollFrames() {
        // Kisi di iPad digulir ke atas, korsel di iPhone digeser ke kiri.
        let window = app.windows.firstMatch.frame
        if min(window.width, window.height) >= 600 { app.swipeUp(); return }
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.45))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.45)))
    }

    private func tap(_ element: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "tidak ada: \(element)", line: line)
        guard element.exists else { return }
        assertInside(element, line: line)
        // Lembar yang baru ditutup masih menghalangi selama animasinya.
        for _ in 0..<10 where !isReachable(element) { usleep(300_000) }
        element.tap()
    }

    private func assertUsable(_ element: XCUIElement, line: UInt = #line) {
        assertInside(element, line: line)
        XCTAssertTrue(element.isHittable, "tertutup: \(element.label)", line: line)
        XCTAssertGreaterThanOrEqual(element.frame.height.rounded(), 44, "terlalu kecil: \(element.label)", line: line)
    }

    private func assertInside(_ element: XCUIElement, line: UInt = #line) {
        guard element.exists else { return XCTFail("tidak ada: \(element)", line: line) }
        let window = app.windows.firstMatch.frame.insetBy(dx: -1, dy: -1)
        XCTAssertTrue(window.contains(element.frame), "\(element.label) keluar layar: \(element.frame) dari \(window)", line: line)
    }

    private func shoot(_ name: String, audit: Bool = true) {
        if audit { sleep(1) } // tunggu guliran dan animasi berhenti
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "\(name)-\(suffix)"
        attachment.lifetime = .keepAlways
        add(attachment)
        guard audit, #available(iOS 17.0, *) else { return }
        // Temuan audit Apple dicatat di log untuk ditinjau, karena ikut memeriksa kendali bawaan iOS.
        try? app.performAccessibilityAudit(for: [.contrast, .hitRegion, .textClipped]) { issue in
            print("AUDIT \(name)-\(self.suffix) | \(issue.compactDescription) | \(issue.element?.label ?? "-") | \(issue.element.map { "\($0.frame)" } ?? "")")
            return true
        }
    }
}
