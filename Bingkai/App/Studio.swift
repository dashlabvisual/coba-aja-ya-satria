import BingkaiCore
import Combine
import Foundation
import UIKit

/// Mengubah foto yang masuk menjadi hasil: memilih frame, menyusun gambar,
/// menyimpan sesi, mengantre upload, dan mencetak otomatis.
@MainActor
final class Studio: ObservableObject {
    @Published private(set) var sessions: [BoothSession]
    @Published private(set) var latest: BoothSession?
    @Published private(set) var isRendering = false
    /// Foto yang sudah masuk tetapi frame-nya masih menunggu foto berikutnya.
    @Published private(set) var pending: [Shot] = []
    @Published private(set) var machine: BoothMachine
    @Published private(set) var hint: String?
    @Published var notice: String?
    /// `nil` berarti frame dipilih otomatis menurut orientasi foto.
    @Published var liveTemplateID: UUID?
    @Published var filter: PhotoFilter

    let app: AppModel
    let eventID: UUID
    private var lastKnown: BoothEvent
    private var boothTemplate: FrameTemplate?
    private var boothShots: [UUID: Shot] = [:]
    private var ticker: Timer?

    init(app: AppModel, event: BoothEvent) {
        self.app = app
        eventID = event.id
        lastKnown = event
        sessions = app.library.sessions(for: event.id)
        latest = nil
        filter = event.capture.defaultFilter
        machine = BoothMachine(config: .init(event.capture))
    }

    var event: BoothEvent {
        if let current = app.library.event(eventID) { lastKnown = current }
        return lastKnown
    }

    var templates: [FrameTemplate] {
        let chosen = app.library.templates(for: event)
        return chosen.isEmpty ? [TemplateFactory.make(.plain, paper: event.print.sheet ?? .r4)] : chosen
    }

    var liveTemplate: FrameTemplate? { templates.first { $0.id == liveTemplateID } }

    // MARK: Mode Live

    func enterLive() {
        app.camera.onPhoto = { [weak self] in self?.receiveLive($0) }
        app.camera.start(app.settings.cameraSource)
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func leave() {
        ticker?.invalidate()
        ticker = nil
        app.camera.onPhoto = nil
        app.camera.stop()
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func receiveLive(_ photo: IncomingPhoto) {
        do {
            pending.append(try app.library.adopt(photo, into: event))
            composePending()
        } catch {
            notice = "Foto \(photo.originalName) gagal disimpan: \(error.localizedDescription)"
        }
    }

    /// Foto dari galeri diperlakukan sama seperti foto dari kamera.
    func importPhoto(_ data: Data, name: String) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            try data.write(to: url)
            receiveLive(IncomingPhoto(fileURL: url, originalName: name))
        } catch {
            notice = "Foto gagal diimpor: \(error.localizedDescription)"
        }
    }

    func triggerShutter() {
        Task { if let failure = await app.camera.capture() { notice = failure } }
    }

    func clearPending() {
        for shot in pending { try? FileManager.default.removeItem(at: app.library.url(event, original: shot.file)) }
        pending = []
    }

    func liveTemplateChanged() { composePending() }

    private func composePending() {
        guard !isRendering, let first = pending.first else { return }
        let aspect = ImageDecoder.aspect(app.library.url(event, original: first.file)) ?? 1.5
        guard let template = liveTemplate ?? TemplateMatcher.best(forPhotoAspect: aspect, among: templates),
              pending.count >= template.shotCount else { return }
        let shots = Array(pending.prefix(template.shotCount))
        pending.removeFirst(template.shotCount)
        isRendering = true
        Task {
            if case .failure(let error) = await produce(shots, template: template, filter: filter, keepFailed: true) {
                notice = error.localizedDescription
            }
            isRendering = false
            composePending()
        }
    }

    // MARK: Mode Booth

    func enterBooth() {
        machine = BoothMachine(config: .init(event.capture))
        app.camera.onPhoto = { [weak self] in self?.receiveBooth($0) }
        app.camera.start(app.settings.cameraSource)
        UIApplication.shared.isIdleTimerDisabled = true
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.send(.tick) }
        }
    }

    func startGuestSession() {
        filter = event.capture.defaultFilter
        let choices = templates
        boothTemplate = choices[0]
        // Pilihan filter tetap perlu layar pilih walau frame-nya hanya satu.
        send(.start(templateCount: event.capture.offerFilters ? 2 : choices.count, shotCount: choices[0].shotCount))
    }

    func choose(_ template: FrameTemplate) {
        boothTemplate = template
        send(.choose(shotCount: template.shotCount))
    }

    var boothTemplateAspect: Double? {
        guard case .countdown(let shot, _) = machine.phase else { return nil }
        return boothTemplate.flatMap { $0.isPlain ? nil : $0.slotAspect(at: shot) }
    }

    /// Bentuk tempat foto ke-`index` di frame yang dipilih tamu.
    func slotAspect(at index: Int) -> Double { boothTemplate?.slotAspect(at: index) ?? 1.5 }

    func shotURL(at index: Int) -> URL? {
        guard machine.shots.indices.contains(index), let shot = boothShots[machine.shots[index]] else { return nil }
        return app.library.url(event, original: shot.file)
    }

    private func receiveBooth(_ photo: IncomingPhoto) {
        switch machine.phase {
        case .countdown, .waiting, .review, .failed: break
        default:
            // Jepretan di luar sesi tamu tidak masuk hasil siapa pun; aslinya tetap di kartu.
            try? FileManager.default.removeItem(at: photo.fileURL)
            return
        }
        do {
            let shot = try app.library.adopt(photo, into: event)
            boothShots[shot.id] = shot
            hint = nil
            send(.photo(shot.id))
        } catch {
            send(.failure("Foto gagal disimpan: \(error.localizedDescription)"))
        }
    }

    func send(_ input: BoothMachine.Input) {
        let before = machine.phase
        let effects = machine.handle(input)
        if case .countdown = machine.phase, before != machine.phase { Feedback.tick() }
        for effect in effects {
            switch effect {
            case .fireShutter:
                Feedback.shutter()
                hint = nil
                Task {
                    let failure = await app.camera.capture()
                    if case .waiting = machine.phase { hint = failure }
                }
            case .discard(let id):
                if let shot = boothShots.removeValue(forKey: id) {
                    try? FileManager.default.removeItem(at: app.library.url(event, original: shot.file))
                }
            case .compose(let ids):
                let shots = ids.compactMap { boothShots[$0] }
                guard let template = boothTemplate else { continue }
                Task {
                    switch await produce(shots, template: template, filter: filter, keepFailed: false) {
                    case .success: send(.composed)
                    case .failure(let error): send(.failure(error.localizedDescription))
                    }
                }
            case .reset:
                boothShots = [:]
                boothTemplate = nil
                hint = nil
                latest = nil
            }
        }
    }

    // MARK: Produksi hasil

    /// Membuat hasil baru dari foto sesi lama, misalnya dengan frame lain.
    func remake(_ session: BoothSession, template: FrameTemplate, filter: PhotoFilter) async -> BoothSession? {
        guard session.shots.count >= template.shotCount else {
            notice = "Frame ini butuh \(template.shotCount) foto, sesi ini punya \(session.shots.count)."
            return nil
        }
        isRendering = true
        defer { isRendering = false }
        switch await produce(Array(session.shots.prefix(template.shotCount)), template: template, filter: filter, keepFailed: false) {
        case .success(let made): return made
        case .failure(let error):
            notice = error.localizedDescription
            return nil
        }
    }

    private func produce(_ shots: [Shot], template: FrameTemplate, filter: PhotoFilter, keepFailed: Bool) async -> Result<BoothSession, Error> {
        let event = self.event
        var session = BoothSession(eventID: event.id, number: event.nextSessionNumber, templateID: template.id, filter: filter, shots: shots)
        app.library.update(event.id) { $0.nextSessionNumber += 1 }
        session.artworkPaper = template.paper
        let result = Naming.result(session)
        let gif = event.capture.makeGIF && shots.count > 1 ? Naming.result(session, ext: "gif") : nil
        do {
            try app.library.prepareFolders(event)
            try await app.renderer.run(.init(
                template: template,
                shots: shots.map { app.library.url(event, original: $0.file) },
                filter: filter,
                tokens: TextTokens(eventName: event.name, date: event.date, sessionNumber: session.number),
                assets: app.library.assetsURL,
                dpi: app.settings.dpi, quality: 0.93,
                resultURL: app.library.url(event, result: result),
                gifURL: gif.map { app.library.url(event, result: $0) }
            ))
        } catch {
            if keepFailed {
                app.library.save(session)
                sessions.insert(session, at: 0)
            }
            return .failure(error)
        }
        session.resultFile = result
        session.gifFile = gif
        app.library.save(session)
        sessions.insert(session, at: 0)
        latest = session
        if let link = await app.uploads.enqueue(session, event: event) {
            session.guestLink = link
            store(session)
        }
        if event.print.enabled, event.print.autoPrint {
            let target = session
            Task { await self.print(target, copies: event.print.defaultCopies, silent: true) }
        }
        return .success(session)
    }

    private func store(_ session: BoothSession) {
        app.library.save(session)
        if let index = sessions.firstIndex(where: { $0.id == session.id }) { sessions[index] = session }
        if latest?.id == session.id { latest = session }
    }

    func current(_ session: BoothSession) -> BoothSession { sessions.first { $0.id == session.id } ?? session }

    func delete(_ session: BoothSession) {
        app.uploads.removeJobs { $0.sessionID == session.id }
        app.library.delete(session, in: event)
        sessions.removeAll { $0.id == session.id }
        if latest?.id == session.id { latest = nil }
    }

    // MARK: Cetak

    func remainingCopies(for session: BoothSession) -> Int {
        max(event.print.maxCopiesPerSession - current(session).printedCopies, 0)
    }

    func sheet(for session: BoothSession, paper: PaperSize? = nil, scaling: PrintScaling? = nil) -> PrintSheet {
        let paperOfArt = session.artworkPaper ?? .r4
        var orientation = Orientation.portrait
        if let file = session.resultFile, let aspect = ImageDecoder.aspect(app.library.url(event, result: file)) {
            orientation = Orientation(aspect: aspect)
        }
        return PrintSheet.make(
            artwork: paperOfArt.pixels(dpi: 300, orientation: orientation), artworkPaper: paperOfArt,
            sheet: paper ?? event.print.sheet, scaling: scaling ?? event.print.scaling, overscanMM: event.print.overscanMM
        )
    }

    func print(_ session: BoothSession, copies: Int, sheet: PrintSheet? = nil, silent: Bool) async {
        guard let file = session.resultFile else { return }
        if silent, app.settings.printerURL == nil {
            notice = "Cetak otomatis menunggu printer. Pilih printer di layar acara."
            return
        }
        if let left = event.print.sheetsRemaining, left < copies {
            notice = left == 0 ? "Kertas habis. Isi printer lalu perbarui sisa kertas." : "Kertas tinggal \(left) lembar."
            return
        }
        let outcome = await app.printer.print(
            app.library.url(event, result: file), sheet: sheet ?? self.sheet(for: session),
            copies: copies, name: "\(event.name) \(session.number)", silent: silent
        )
        switch outcome {
        case .sent:
            var updated = current(session)
            updated.printedCopies += copies
            store(updated)
            app.library.update(eventID) { event in
                event.print.sheetsRemaining = event.print.sheetsRemaining.map { max($0 - copies, 0) }
            }
            notice = "\(copies) lembar dikirim ke printer."
        case .cancelled: break
        case .failed(let message): notice = message
        }
    }
}
