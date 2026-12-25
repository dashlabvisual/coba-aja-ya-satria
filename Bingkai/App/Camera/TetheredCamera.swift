import BingkaiCore
import Foundation
import ImageCaptureCore
import UIKit

/// Kamera DSLR/mirrorless yang tersambung lewat kabel (PTP), memakai ImageCaptureCore.
///
/// Semua status hanya disentuh di main queue. ImageCaptureCore memanggil balik dari
/// antrean mana saja, jadi tiap callback dipindahkan ke main lebih dulu.
final class TetheredCamera: NSObject {
    var onPhoto: ((IncomingPhoto) -> Void)?
    var onChange: ((CameraStatus, Bool, String?) -> Void)?
    var onAdvice: (([String]) -> Void)?
    var onLog: ((String) -> Void)?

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
    private var sony: SonyRemote?
    private var sonyLoop: Task<Void, Never>?
    private var watchdog: Timer?
    private var openAttempts = 0
    private var isDiscovering = false
    private var hasLoggedProperties = false
    /// Kamera Sony yang mode USB-nya belum Remote Shooting.
    private var needsRemoteMode = false

    private static let remoteModeHelp = "Kamera belum di mode Remote Shooting. Di kamera: MENU, Setup, USB, USB Connection Mode, Remote Shooting. Lalu cabut dan pasang lagi kabelnya."

    private static let silentHelp = "Kamera tersambung tetapi belum menjawab. Pastikan layar kamera menyala dan mode USB-nya benar, lalu cabut dan pasang lagi kabelnya."

    private var status: CameraStatus = .off { didSet { publish() } }
    private var transfer: String? { didSet { publish() } }

    override init() {
        super.init()
        browser.delegate = self
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.resume() }
    }

    /// Kembali dari latar belakang: kamera yang sesinya gagal dibuka dicoba lagi tanpa cabut kabel.
    private func resume() {
        guard isStarted, let camera, !camera.hasOpenSession else { return }
        log("Aplikasi aktif lagi, membuka sesi")
        openAttempts = 0
        status = .connecting(camera.name ?? "kamera")
        camera.requestOpenSession()
    }

    private func publish() { onChange?(status, (plan != nil || sony != nil) && status.isReady, transfer) }

    private func log(_ line: String) { onLog?(line) }

    // MARK: Siklus hidup

    func start() {
        #if targetEnvironment(simulator)
        // Simulator punya kelas ini tanpa fungsi izinnya; memanggilnya menghentikan aplikasi.
        log("Simulator tidak menyediakan akses kamera kabel")
        status = .failed("Kamera kabel hanya bisa dipakai di iPhone atau iPad asli. Pilih Simulasi untuk mencoba alurnya.")
        #else
        requestAccess()
        #endif
    }

    private func requestAccess() {
        isStarted = true
        status = .searching
        browser.requestContentsAuthorization { [weak self] contents in
            DispatchQueue.main.async {
                guard let self, self.isStarted else { return }
                guard contents == .authorized else {
                    self.log("Izin baca kamera ditolak (\(contents.rawValue))")
                    self.status = .denied
                    return
                }
                // Izin kontrol hanya untuk menekan shutter; tanpa izin ini foto tetap masuk.
                self.browser.requestControlAuthorization { control in
                    DispatchQueue.main.async {
                        guard self.isStarted else { return }
                        self.log("Izin kendali: \(control.rawValue). Mencari kamera")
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
        guard isStarted else { return status = .off }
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
        tracker.connect(deviceID: device.name ?? "kamera")
        log("Kamera terlihat: \(device.name ?? "tanpa nama")")
        openAttempts = 0
        device.requestOpenSession()
        watchdog = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            guard let self, case .connecting(let name) = self.status else { return }
            self.log("Sesi tidak terbuka dalam 12 detik")
            self.status = .failed("\(name) tidak menjawab. Matikan kamera, cabut kabel, nyalakan lagi, lalu pasang kabelnya.")
        }
    }

    private func detach() {
        camera?.delegate = nil
        camera = nil
        sonyLoop?.cancel()
        sonyLoop = nil
        sony = nil
        needsRemoteMode = false
        isDiscovering = false
        hasLoggedProperties = false
        watchdog?.invalidate()
        onAdvice?([])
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

    /// Satu transaksi PTP. Selalu kembali, juga bila kamera berhenti menjawab.
    @MainActor
    private func send(_ command: PTPCommand, outData: Data? = nil) async -> PTPReply {
        guard let camera else { return PTPReply(response: nil, problem: "Kamera terputus") }
        transaction &+= 1
        let packet = command.encoded(transaction: transaction)
        let limit: Double = command.code == 0x1009 ? 60 : 15
        let reply: PTPReply = await withCheckedContinuation { continuation in
            var isDone = false
            let finish: (PTPReply) -> Void = { reply in
                guard !isDone else { return }
                isDone = true
                continuation.resume(returning: reply)
            }
            camera.requestSendPTPCommand(packet, outData: outData) { first, second, error in
                // Urutan data dan respons berbeda di dokumentasi dan header, jadi dikenali dari isinya.
                let response = PTPResponse(second) ?? PTPResponse(first)
                let data: Data
                if PTPResponse(second) != nil { data = first }
                else if PTPResponse(first) != nil { data = second }
                else { data = first.count >= second.count ? first : second }
                let reply = PTPReply(
                    response: response, data: PTPReply.payload(data, of: command.code), problem: error?.localizedDescription
                )
                DispatchQueue.main.async { finish(reply) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + limit) {
                finish(PTPReply(response: nil, problem: "Kamera tidak menjawab dalam \(Int(limit)) detik"))
            }
        }
        record(command, outData, reply)
        return reply
    }

    /// Status dibaca beberapa kali per detik, jadi hanya bacaan pertama dan kegagalannya yang dicatat.
    private func record(_ command: PTPCommand, _ outData: Data?, _ reply: PTPReply) {
        let isStatus = command.code == 0x9209
        if isStatus, reply.isOK, hasLoggedProperties { return }
        var line = String(format: "%04X", command.code)
        line += command.parameters.map { String(format: " %X", $0) }.joined()
        if let outData { line += " kirim " + outData.hex(limit: 16) }
        line += reply.response.map { String(format: " > %04X", $0.code) } ?? " > tanpa kode"
        if let problem = reply.problem { line += " (\(problem))" }
        if !reply.data.isEmpty { line += " \(reply.data.count) byte " + reply.data.hex(limit: isStatus ? 6000 : 24) }
        if isStatus, reply.isOK { hasLoggedProperties = true }
        log(line)
    }

    /// Menanyakan kemampuan kamera, lalu memilih cara kerjanya.
    @MainActor
    private func discover() async {
        guard sony == nil, plan == nil, !isDiscovering else { return }
        isDiscovering = true
        defer { isDiscovering = false }
        let device = camera
        var found: PTPDeviceInfo?
        // Tepat setelah sesi terbuka, kamera kadang belum mau menjawab. Terus dicoba selama kabel terpasang.
        var attempt = 0
        while found == nil {
            if attempt > 0 { try? await Task.sleep(nanoseconds: attempt < 5 ? 1_000_000_000 : 3_000_000_000) }
            attempt += 1
            guard let device, device === camera, device.hasOpenSession else { return }
            found = PTPDeviceInfo(await send(PTPCommand(PTPCode.getDeviceInfo)).data)
            if found == nil, attempt == 5 { onAdvice?([Self.silentHelp]) }
        }
        // Kabel bisa dilepas dan dipasang lagi selama menunggu; jangan sampai ada dua pembaca.
        guard device === camera, sony == nil, plan == nil, let info = found else { return }
        onAdvice?([])
        log("\(info.manufacturer) \(info.model), \(info.operations.count) operasi")
        if SonyRemote.isRemoteMode(info) {
            startSony(name: device?.name ?? info.model)
        } else if SonyRemote.isSony(info) {
            needsRemoteMode = true
            status = .failed(Self.remoteModeHelp)
        } else {
            plan = ShutterPlan.choose(for: info)
            publish()
        }
    }

    /// Sony: foto diambil dari memori kamera, bukan dari kartu, jadi katalog kartu diabaikan.
    @MainActor
    private func startSony(name: String) {
        catalogTimer?.invalidate()
        watchdog?.invalidate()
        let remote = SonyRemote(link: { [weak self] command, data in
            await self?.send(command, outData: data) ?? PTPReply(response: nil, problem: "Kamera terputus")
        })
        remote.onPhoto = { [weak self] name, data in self?.receive(data, name: name) }
        remote.onTransfer = { [weak self] name in self?.transfer = name.map { "Mengambil \($0)" } }
        sony = remote
        status = .connecting(name)
        sonyLoop = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                do {
                    try await remote.connect()
                    while !Task.isCancelled {
                        try await remote.poll()
                        guard let self, !Task.isCancelled else { return }
                        if self.status != .ready(name) { self.status = .ready(name) }
                        self.onAdvice?(remote.advice)
                        try? await Task.sleep(nanoseconds: 300_000_000)
                    }
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    let reason = (error as? SonyRemote.Failure)?.message ?? error.localizedDescription
                    self.log("Terputus: \(reason)")
                    self.status = .failed("\(reason). Menyambung ulang.")
                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                }
            }
        }
    }

    private func receive(_ data: Data, name: String) {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension((name as NSString).pathExtension)
        do {
            try data.write(to: url)
            onPhoto?(IncomingPhoto(fileURL: url, originalName: name))
        } catch {
            status = .failed("\(name) tidak bisa disimpan. Cek ruang kosong iPhone")
        }
    }

    @MainActor
    func capture() async -> String? {
        guard camera != nil, status.isReady else { return "Kamera belum siap." }
        if let sony {
            guard !isFiring else { return nil }
            isFiring = true
            defer { isFiring = false }
            return await sony.capture()
        }
        guard let plan else { return "Tekan shutter di kamera. Model ini tidak menerima perintah dari iPhone." }
        guard !isFiring else { return nil }
        isFiring = true
        defer { isFiring = false }
        var failure: String?
        for command in plan.commands {
            var tries = 0
            while true {
                let result = await send(command)
                if result.isOK { break }
                if result.response?.code == PTPCode.deviceBusy, tries < 10 {
                    tries += 1
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    continue
                }
                failure = result.response.map { PTPCode.describe($0.code) }
                    ?? result.problem ?? "Kamera tidak menjawab"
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
                self.log("Sesi gagal dibuka: \(error.localizedDescription)")
                self.openAttempts += 1
                if self.openAttempts < 3 {
                    self.reopen(device)
                } else {
                    self.status = .failed("Kamera tidak bisa dibuka: \(error.localizedDescription)")
                }
                return
            }
            self.log("Sesi terbuka")
            self.watchdog?.invalidate()
            let name = device.name ?? "kamera"
            self.status = .reading(name, percent: 0)
            self.catalogTimer?.invalidate()
            self.catalogTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] timer in
                guard let self, let camera = self.camera, case .reading = self.status else { return timer.invalidate() }
                self.status = .reading(name, percent: camera.contentCatalogPercentCompleted)
            }
            Task { @MainActor in await self.discover() }
        }
    }

    /// iOS menutup sesi saat aplikasi ke latar belakang; kamera masih terpasang ketika kembali.
    func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        DispatchQueue.main.async {
            guard device === self.camera, self.isStarted else { return }
            self.log("Sesi ditutup sistem")
            self.sonyLoop?.cancel()
            self.sonyLoop = nil
            self.sony = nil
            self.plan = nil
            self.status = .connecting(device.name ?? "kamera")
            self.reopen(device)
        }
    }

    private func reopen(_ device: ICDevice) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, device === self.camera, self.isStarted, !device.hasOpenSession else { return }
            device.requestOpenSession()
        }
    }

    func didRemove(_ device: ICDevice) {
        DispatchQueue.main.async { self.removed(device) }
    }

    func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {
        DispatchQueue.main.async {
            guard device === self.camera, self.sony == nil else { return }
            self.catalogTimer?.invalidate()
            self.log("Katalog kartu selesai dibaca")
            self.status = self.needsRemoteMode ? .failed(Self.remoteModeHelp) : .ready(device.name ?? "Kamera")
            self.enqueue(self.tracker.catalogReady())
            Task { @MainActor in await self.discover() }
        }
    }

    func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {
        DispatchQueue.main.async {
            guard camera === self.camera, self.sony == nil else { return }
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

private extension Data {
    func hex(limit: Int) -> String {
        prefix(limit).map { String(format: "%02X", $0) }.joined() + (count > limit ? "..." : "")
    }
}
