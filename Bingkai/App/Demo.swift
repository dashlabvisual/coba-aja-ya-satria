#if DEBUG
import BingkaiCore
import SwiftUI

/// Data contoh untuk tangkapan layar dan pengujian otomatis.
/// Jalankan dengan argumen `-demo events|dashboard|live|booth|frames|editor`.
struct Demo {
    enum Screen: String { case events, dashboard, cable, live, booth, choose, result, frames, editor, eventForm, print }
    let screen: Screen

    static var requested: Demo? {
        UserDefaults.standard.string(forKey: "demo").flatMap(Screen.init(rawValue:)).map(Demo.init)
    }

    @MainActor
    func makeApp() throws -> AppModel {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("demo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let defaults = UserDefaults(suiteName: "demo")!
        defaults.removePersistentDomain(forName: "demo")
        let app = try AppModel(root: root, defaults: defaults)
        app.settings.cameraSource = screen == .cable ? .usb : .simulated
        var event = BoothEvent(name: "Contoh: Resepsi Aula Barat", date: Date(), mode: screen == .live ? .live : .booth)
        event.templateIDs = app.library.templates.map(\.id)
        event.capture.countdownSeconds = 3
        // Simulator CI butuh beberapa detik per ketukan; waktu bawaan untuk tamu ada di CaptureSettings.
        event.capture.reviewSeconds = 20
        event.print.sheet = .r4
        app.library.save(event)
        app.library.save(BoothEvent(name: "Contoh: Wisuda", date: Date().addingTimeInterval(-86_400 * 9)))
        return app
    }
}
#endif
