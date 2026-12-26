import XCTest

/// Sementara: mencari sebab ketukan "Cek kamera" yang kadang tidak membuka layarnya di iPad tegak.
final class SelidikUITests: XCTestCase {
    private let app = XCUIApplication()
    private var missed = 0
    private var check: XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cek kamera'")).firstMatch }

    /// Aplikasi baru dibuka; putaran pertama jatuh tepat setelah simulator menyala.
    func testA_BaruDibuka() {
        continueAfterFailure = true
        for n in 1...15 {
            app.launchArguments = ["-demo", "cable"]
            app.launch()
            XCTAssertTrue(check.waitForExistence(timeout: 30))
            sleep(2)
            open("baru dibuka \(n)")
        }
        XCTAssertEqual(missed, 0, "ketukan yang tidak membuka layar")
    }

    /// Urutan alur kru: detail sesi ditutup, tiga geseran dari baris "Sumber foto", lalu ketuk.
    func testB_GeserDariPilihan() { afterDrags(from: 0.35) }

    /// Pembanding: geseran yang sama dari baris lain.
    func testC_GeserDariBarisLain() { afterDrags(from: 0.5) }

    private func afterDrags(from start: CGFloat) {
        continueAfterFailure = true
        app.launchArguments = ["-demo", "dashboard"]
        app.launch()
        let tile = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sesi 4'")).firstMatch
        XCTAssertTrue(tile.waitForExistence(timeout: 90))
        sleep(6)
        for n in 1...12 {
            tile.tap()
            let session = app.navigationBars["Sesi 4"]
            if session.waitForExistence(timeout: 10) { session.buttons["Selesai"].firstMatch.tap() } else { note("sesi 4 tidak terbuka \(n)") }
            for _ in 0..<20 where session.exists { usleep(200_000) }
            let x = check.frame.midX / app.windows.firstMatch.frame.width
            for d in 1...3 {
                app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: start)).press(
                    forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.85)),
                    withVelocity: .default, thenHoldForDuration: 0.2)
                if app.buttons["Kamera iPhone"].exists { note("geser \(start) \(n).\(d): MENU SUMBER FOTO TERBUKA") }
            }
            open("geser \(start) \(n)")
        }
        XCTAssertEqual(missed, 0, "ketukan yang tidak membuka layar")
    }

    private func open(_ step: String) {
        let bar = app.navigationBars["Cek kamera"]
        guard check.waitForExistence(timeout: 10) else { return note("\(step): tombol tidak ada") }
        note("\(step): ketuk \(check.frame) hittable \(check.isHittable), menu \(app.buttons["Kamera iPhone"].exists)")
        check.tap()
        if !bar.waitForExistence(timeout: 8) {
            missed += 1
            note("\(step): GAGAL, bilah \(app.navigationBars.allElementsBoundByIndex.map(\.identifier)), menu \(app.buttons["Kamera iPhone"].exists)")
            check.tap()
            guard bar.waitForExistence(timeout: 8) else { return note("\(step): ketukan kedua juga GAGAL") }
        }
        let done = bar.buttons["Selesai"].firstMatch
        if done.waitForExistence(timeout: 5) { done.tap() }
        for _ in 0..<20 where bar.exists { usleep(200_000) }
    }

    private func note(_ text: String) {
        print("JEJAK \(Date().formatted(.iso8601.time(includingFractionalSeconds: true))) \(text)")
    }
}
