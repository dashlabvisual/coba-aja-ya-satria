import BingkaiCore
import SwiftUI

@main
struct BingkaiApp: App {
    @StateObject private var launcher = Launcher()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            switch launcher.state {
            case .ready(let app):
                RootView()
                    .environmentObject(app)
                    .environmentObject(app.library)
                    .environmentObject(app.settings)
                    .environmentObject(app.account)
                    .environmentObject(app.uploads)
                    .environmentObject(app.camera)
                    .environmentObject(app.printer)
                    .onChange(of: scenePhase) { phase in
                        if phase == .active { app.uploads.start() }
                    }
            case .failed(let message):
                EmptyState(title: "Penyimpanan tidak bisa dibuka", message: message) {
                    Button("Coba lagi") { launcher.launch() }.buttonStyle(.borderedProminent)
                }
            }
        }
    }
}

@MainActor
final class Launcher: ObservableObject {
    enum State { case ready(AppModel), failed(String) }
    @Published private(set) var state: State = .failed("Memuat")

    init() { launch() }

    func launch() {
        do {
            #if DEBUG
            if let demo = Demo.requested {
                state = .ready(try demo.makeApp())
                return
            }
            #endif
            state = .ready(try AppModel())
        } catch {
            state = .failed("Kosongkan ruang penyimpanan iPhone lalu coba lagi. (\(error.localizedDescription))")
        }
    }
}
