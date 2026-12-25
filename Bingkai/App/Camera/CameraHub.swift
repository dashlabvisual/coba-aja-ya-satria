import BingkaiCore
import Combine
import UIKit

struct IncomingPhoto {
    /// Berkas sementara; penerima memindahkannya.
    var fileURL: URL
    var originalName: String
}

enum CameraSource: String, CaseIterable, Identifiable {
    case usb, builtIn, simulated

    var id: String { rawValue }
    var label: String {
        switch self {
        case .usb: return "Kamera lewat kabel"
        case .builtIn: return "Kamera iPhone"
        case .simulated: return "Simulasi (tanpa kamera)"
        }
    }
}

enum CameraStatus: Equatable {
    case off
    case searching
    case denied
    case connecting(String)
    case reading(String, percent: Int)
    case ready(String)
    case failed(String)

    var isReady: Bool { if case .ready = self { return true } else { return false } }

    var title: String {
        switch self {
        case .off: return "Kamera belum aktif"
        case .searching: return "Mencari kamera"
        case .denied: return "Izin kamera ditolak"
        case .connecting(let name): return "Menyambung ke \(name)"
        case .reading(let name, let percent): return percent > 0 ? "Membaca kartu \(name), \(percent)%" : "Membaca kartu \(name)"
        case .ready(let name): return name
        case .failed(let message): return message
        }
    }
}

@MainActor
final class CameraHub: ObservableObject {
    @Published private(set) var status: CameraStatus = .off
    @Published private(set) var canTrigger = false
    @Published private(set) var transfer: String?
    @Published private(set) var source: CameraSource = .usb
    /// Setelan kamera yang sebaiknya diubah sebelum acara.
    @Published private(set) var advice: [String] = []
    /// Catatan sambungan untuk mencari sebab bila kamera tidak terbaca. Tidak berisi foto.
    private(set) var log: [String] = []

    let phone = PhoneCamera()
    private let usb = TetheredCamera()
    private var simulatedIndex = 0
    private var running = false
    /// Layar yang sedang aktif menerima foto.
    var onPhoto: ((IncomingPhoto) -> Void)?

    init() {
        let deliver: (IncomingPhoto) -> Void = { [weak self] photo in
            guard let self, let onPhoto = self.onPhoto else {
                try? FileManager.default.removeItem(at: photo.fileURL)
                return
            }
            onPhoto(photo)
        }
        usb.onPhoto = deliver
        phone.onPhoto = deliver
        usb.onChange = { [weak self] status, trigger, transfer in
            guard let self, self.source == .usb, self.running else { return }
            self.status = status
            self.canTrigger = trigger
            self.transfer = transfer
        }
        usb.onAdvice = { [weak self] lines in
            guard let self, self.advice != lines else { return }
            self.advice = lines
        }
        usb.onLog = { [weak self] line in
            guard let self else { return }
            self.log.append("\(Date().formatted(date: .omitted, time: .standard)) \(line)")
            if self.log.count > 400 { self.log.removeFirst(100) }
        }
        phone.onStatus = { [weak self] status in
            guard let self, self.source == .builtIn, self.running else { return }
            self.status = status
            self.canTrigger = status.isReady
        }
    }

    func start(_ source: CameraSource) {
        if running, self.source == source { return }
        stop()
        self.source = source
        running = true
        switch source {
        case .usb:
            status = .searching
            usb.start()
        case .builtIn:
            status = .connecting("kamera iPhone")
            phone.start()
        case .simulated:
            status = .ready("Kamera simulasi")
            canTrigger = true
        }
    }

    func stop() {
        guard running else { return }
        running = false
        usb.stop()
        phone.stop()
        status = .off
        canTrigger = false
        transfer = nil
        advice = []
    }

    /// Menekan shutter dari aplikasi. Pesan kesalahan dikembalikan untuk ditampilkan.
    func capture() async -> String? {
        switch source {
        case .usb: return await usb.capture()
        case .builtIn: return phone.capture()
        case .simulated:
            simulatedIndex += 1
            let index = simulatedIndex
            // Bergantian lanskap dan potret agar pemilihan frame otomatis ikut teruji.
            let size = index % 3 == 0 ? CGSize(width: 1600, height: 2400) : CGSize(width: 2400, height: 1600)
            let name = String(format: "SIM_%04d.JPG", index)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
            let data = await Task.detached { SamplePhoto.make(index: index, size: size, label: name).jpegData(compressionQuality: 0.9) }.value
            guard let data, (try? data.write(to: url)) != nil else { return "Simulasi gagal membuat foto." }
            onPhoto?(IncomingPhoto(fileURL: url, originalName: name))
            return nil
        }
    }
}
