import BingkaiCore
import Combine
import Foundation

/// Akar ketergantungan aplikasi. Dibuat sekali saat peluncuran.
@MainActor
final class AppModel: ObservableObject {
    let library: Library
    let settings: AppSettings
    let account: GoogleAccount
    let uploads: UploadManager
    let printer: PrintService
    let camera = CameraHub()
    let renderer = RenderWorker()

    init(root: URL? = nil, defaults: UserDefaults = .standard) throws {
        library = try Library(root: root)
        settings = AppSettings(defaults: defaults)
        account = GoogleAccount(clientID: settings.clientID)
        let support = try root ?? FileManager.default
            .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Bingkai", isDirectory: true)
        uploads = try UploadManager(directory: support, account: account, settings: settings, library: library)
        printer = PrintService(settings: settings)
        uploads.start()
    }
}
