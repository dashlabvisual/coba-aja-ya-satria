import XCTest

/// Sementara: mencari sebab ketukan "Cek kamera" yang kadang tidak membuka layarnya di iPad.
final class SelidikUITests: XCTestCase {
    private let app = XCUIApplication()
    private var missed = 0

    func testTegak() { run(.portrait) }
    func testRebah() { run(.landscapeLeft) }

    private func run(_ orientation: UIDeviceOrientation) {
        continueAfterFailure = true
        app.launchArguments = ["-demo", "cable"]
        app.launch()
        XCUIDevice.shared.orientation = orientation
        let check = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cek kamera'")).firstMatch
        let drive = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Google Drive'")).firstMatch
        XCTAssertTrue(check.waitForExistence(timeout: 30))
        for n in 1...20 {
            open(check, bar: "Cek kamera", "kamera \(n)")
            open(drive, bar: "Pengaturan", "drive \(n)")
        }
        for n in 1...10 {
            let x = check.frame.midX / app.windows.firstMatch.frame.width
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.45))
            from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.8)), withVelocity: .default, thenHoldForDuration: 0.2)
            open(check, bar: "Cek kamera", "setelah guliran \(n)")
        }
        XCTAssertEqual(missed, 0, "ketukan yang tidak membuka layar")
    }

    private func open(_ button: XCUIElement, bar name: String, _ step: String) {
        let bar = app.navigationBars[name]
        guard button.waitForExistence(timeout: 10) else { return note("\(step): tombol tidak ada") }
        let frame = button.frame
        note("\(step): ketuk \(frame) hittable \(button.isHittable)")
        button.tap()
        if !bar.waitForExistence(timeout: 8) {
            missed += 1
            note("\(step): GAGAL, bilah \(app.navigationBars.allElementsBoundByIndex.map(\.identifier)), tombol kini \(button.exists ? "\(button.frame)" : "-")")
            if button.exists, button.isHittable { button.tap() }
            guard bar.waitForExistence(timeout: 8) else { return note("\(step): ketukan kedua juga GAGAL") }
        }
        let done = bar.buttons["Selesai"].firstMatch
        if done.waitForExistence(timeout: 5) { done.tap() }
        for _ in 0..<20 where bar.exists { usleep(200_000) }
        if bar.exists { note("\(step): layar tidak mau tutup") }
    }

    private func note(_ text: String) {
        print("JEJAK \(Date().formatted(.iso8601.time(includingFractionalSeconds: true))) \(text)")
    }
}
