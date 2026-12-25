import BingkaiCore
import Foundation
import ImageCaptureCore

/// Kamera DSLR/mirrorless yang tersambung lewat kabel (PTP), memakai ImageCaptureCore.
///
/// Semua status hanya disentuh di main queue. ImageCaptureCore memanggil balik dari
/// antrean mana saja, jadi tiap callback dipindahkan ke main lebih dulu.
final class TetheredCamera: NSObject {
    var onPhoto: ((IncomingPhoto) -> Void)?
    var onChange: ((CameraStatus, Bool, String?) -> Void)?

    private let browser = ICDeviceBrowser()
    private var camera: ICCameraDevice?
    private var isStarted = false
    private var tracker = CatalogTracker()
    private var pairs = RawPairFilter()
    private var files: [CameraItem: ICCameraFile] = [:]
    private var queue: [CameraItem] = []
    private var isDownloading = false
    private var flushTimer: Timer?
    private var catalogTimer: Timer?
    private var plan: ShutterPlan?
    private var transaction: UInt32 = 0
    private var isFiring = false

    private var status: CameraStatus = .off { didSet { publish() } }
    private var transfer: String? { didSet { publish() } }

    override init() {
        super.init()
        browser.delegate = self
    }

    private func publish() { onChange?(status, plan != nil && status.isReady, transfer) }

    // MARK: Siklus hidup

    func start() {
        isStarted = true
        status = .searching
        browser.requestContentsAuthorization { [weak self] contents in
            DispatchQueue.main.async {
                guard let self, self.isStarted else { return }
                guard contents == .authorized else {
                    self.status = .denied
                    return
                }
                // Izin kontrol hanya untuk menekan shutter; tanpa izin ini foto tetap masuk.
                self.browser.requestControlAuthorization { _ in
                    DispatchQueue.main.async {
                        guard self.isStarted else { return }
                        if self.browser.isBrowsing {
                            self.browser.devices?.first.map(self.attach)
                        } else {
                            self.browser.start()
                        }
                    }
                }
            }
        }
    }

    func stop() {
        isStarted = false
        if browser.isBrowsing { browser.stop() }
        camera?.requestCloseSession()
        detach()
        status = .off
    }

    private func attach(_ device: ICDevice) {
        guard isStarted, camera == nil, let device = device as? ICCameraDevice else { return }
        camera = device
        device.delegate = self
        status = .connecting(device.name ?? "kamera")
        tracker.connect(deviceID: device.persistentIDString ?? device.name ?? "kamera")
        device.requestOpenSession()
    }

    private func detach() {
        camera?.delegate = nil
        camera = nil
        plan = nil
        isDownloading = false
        isFiring = false
        queue = []
        files = [:]
        pairs = RawPairFilter()
        flushTimer?.invalidate()
        catalogTimer?.invalidate()
        transfer = nil
        tracker.disconnect()
    }

    // MARK: Foto masuk

    private func describe(_ file: ICCameraFile) -> CameraItem {
        CameraItem(
            name: file.name ?? file.originalFilename ?? "foto", size: Int64(file.fileSize),
            folder: file.parentFolder?.name ?? "", createdAt: file.creationDate
        )
    }

    private func enqueue(_ items: [CameraItem]) {
        queue += pairs.push(items, now: Date())
        if pairs.isHolding, flushTimer?.isValid != true {
            flushTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
                guard let self else { return timer.invalidate() }
                self.queue += self.pairs.flush(now: Date())
                if !self.pairs.isHolding { timer.invalidate() }
                self.downloadNext()
            }
        }
        downloadNext()
    }

    private func downloadNext(attempt: Int = 0) {
        guard !isDownloading, let item = queue.first else {
            if queue.isEmpty { transfer = nil }
            return
        }
        guard let file = files[item] else {
            queue.removeFirst()
            return downloadNext()
        }
        isDownloading = true
        transfer = queue.count > 1 ? "Mengambil \(item.name), \(queue.count - 1) lagi menunggu" : "Mengambil \(item.name)"

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let options: [ICDownloadOption: Any] = [.downloadsDirectoryURL: folder, .saveAsFilename: item.name, .overwrite: true]
        file.requestDownload(options: options) { [weak self] saved, error in
            DispatchQueue.main.async {
                guard let self, self.camera != nil else { return }
                let found = saved.map { folder.appendingPathComponent(($0 as NSString).lastPathComponent) }
                    .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
                    ?? (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))?.first
                if error == nil, let found {
                    self.finish(item, url: found)
                } else {
                    self.readDirectly(file, item: item, folder: folder, attempt: attempt)
                }
            }
        }
    }

    /// Jalur kedua: sebagian kamera menolak unduhan berkas tetapi mau dibaca sebagai data.
    private func readDirectly(_ file: ICCameraFile, item: CameraItem, folder: URL, attempt: Int) {
        file.requestReadData(atOffset: 0, length: file.fileSize) { [weak self] data, _ in
            DispatchQueue.main.async {
                guard let self, self.camera != nil else { return }
                let url = folder.appendingPathComponent(item.name)
                if let data, !data.isEmpty, (try? data.write(to: url)) != nil {
                    return self.finish(item, url: url)
                }
                self.isDownloading = false
                if attempt < 2 {
                    // Berkas kadang diumumkan sebelum kamera selesai menulisnya ke kartu.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.downloadNext(attempt: attempt + 1) }
                } else {
                    self.queue.removeAll { $0 == item }
                    self.files[item] = nil
                    self.status = .failed("\(item.name) gagal diambil. Foto tetap ada di kartu memori.")
                    self.restoreReadyStatus(after: 6)
                    self.downloadNext()
                }
            }
        }
    }

    private func finish(_ item: CameraItem, url: URL) {
        isDownloading = false
        queue.removeAll { $0 == item }
        files[item] = nil
        onPhoto?(IncomingPhoto(fileURL: url, originalName: item.name))
        downloadNext()
    }

    private func restoreReadyStatus(after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, let camera = self.camera, case .failed = self.status else { return }
            self.status = .ready(camera.name ?? "Kamera")
        }
    }

    // MARK: Shutter jarak jauh

    private func send(_ command: PTPCommand) async -> (response: PTPResponse?, data: Data, error: Error?) {
        guard let camera else { return (nil, Data(), nil) }
        transaction &+= 1
        let packet = command.encoded(transaction: transaction)
        return await withCheckedContinuation { continuation in
            camera.requestSendPTPCommand(packet, outData: nil) { first, second, error in
                // Urutan data dan respons berbeda di dokumentasi dan header, jadi dikenali dari isinya.
                let response = PTPResponse(second) ?? PTPResponse(first)
                let data = PTPResponse(second) != nil ? first : second
                continuation.resume(returning: (response, data, error))
            }
        }
    }

    @MainActor
    private func discoverShutter() async {
        let result = await send(PTPCommand(PTPCode.getDeviceInfo))
        plan = PTPDeviceInfo(result.data).flatMap(ShutterPlan.choose)
        publish()
    }

    @MainActor
    func capture() async -> String? {
        guard camera != nil, status.isReady else { return "Kamera belum siap." }
        guard let plan else { return "Tekan shutter di kamera. Model ini tidak menerima perintah dari iPhone." }
        guard !isFiring else { return nil }
        isFiring = true
        defer { isFiring = false }
        var failure: String?
        for command in plan.commands {
            var tries = 0
            while true {
                let result = await send(command)
                if result.response?.isOK == true { break }
                if result.response?.code == PTPCode.deviceBusy, tries < 10 {
                    tries += 1
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    continue
                }
                failure = result.response.map { PTPCode.describe($0.code) }
                    ?? result.error?.localizedDescription ?? "Kamera tidak menjawab"
                break
            }
            if failure != nil { break }
        }
        for command in plan.cleanup { _ = await send(command) }
        return failure.map { "\($0). Tekan shutter di kamera." }
    }
}

// MARK: - ImageCaptureCore

extension TetheredCamera: ICDeviceBrowserDelegate {
    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        DispatchQueue.main.async { self.attach(device) }
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        DispatchQueue.main.async { self.removed(device) }
    }

    private func removed(_ device: ICDevice) {
        guard device === camera else { return }
        detach()
        if isStarted { status = .searching }
    }
}

extension TetheredCamera: ICCameraDeviceDelegate {
    func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        DispatchQueue.main.async {
            guard device === self.camera else { return }
            if let error {
                self.status = .failed("Kamera tidak bisa dibuka: \(error.localizedDescription)")
                return
            }
            let name = device.name ?? "kamera"
            self.status = .reading(name, percent: 0)
            self.catalogTimer?.invalidate()
            self.catalogTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
                guard let self, let camera = self.camera, case .reading = self.status else { return timer.invalidate() }
                self.status = .reading(name, percent: camera.contentCatalogPercentCompleted)
            }
        }
    }

    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {}

    func didRemove(_ device: ICDevice) {
        DispatchQueue.main.async { self.removed(device) }
    }

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        DispatchQueue.main.async {
            guard device === self.camera else { return }
            self.catalogTimer?.invalidate()
            self.status = .ready(device.name ?? "Kamera")
            self.enqueue(self.tracker.catalogReady())
            Task { @MainActor in await self.discoverShutter() }
        }
    }

    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        DispatchQueue.main.async {
            guard camera === self.camera else { return }
            var described: [CameraItem] = []
            for case let file as ICCameraFile in items {
                let item = self.describe(file)
                self.files[item] = file
                described.append(item)
            }
            self.enqueue(self.tracker.added(described))
        }
    }

    func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}
    func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}
    func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
    func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
    func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {
        DispatchQueue.main.async { self.status = .failed("Perangkat terkunci. Buka kuncinya lalu sambungkan lagi.") }
    }
}
