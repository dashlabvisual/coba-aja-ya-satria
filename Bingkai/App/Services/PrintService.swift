import BingkaiCore
import Combine
import UIKit

enum PrintOutcome: Equatable {
    case sent
    case cancelled
    case failed(String)
}

/// Mencetak lewat AirPrint. Halaman digambar sendiri supaya ukuran, potongan tepi,
/// dan strip ganda sama persis dengan pratinjau di layar.
@MainActor
final class PrintService: NSObject, ObservableObject {
    @Published private(set) var isPrinting = false

    private let settings: AppSettings
    private var delegate: PaperDelegate?

    init(settings: AppSettings) { self.settings = settings }

    /// - Parameter silent: langsung ke printer tersimpan tanpa dialog, bila printernya terjangkau.
    func print(_ url: URL, sheet: PrintSheet, copies: Int, name: String, silent: Bool) async -> PrintOutcome {
        guard UIPrintInteractionController.isPrintingAvailable else {
            return .failed("Perangkat ini tidak mendukung AirPrint.")
        }
        guard let image = UIImage(contentsOfFile: url.path) else { return .failed("Berkas hasil tidak ditemukan.") }
        isPrinting = true
        defer { isPrinting = false }

        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .photo
        info.orientation = sheet.orientation == .landscape ? .landscape : .portrait
        info.duplex = .none
        info.jobName = name
        controller.printInfo = info
        controller.showsNumberOfCopies = false
        controller.showsPaperSelectionForLoadedPapers = true
        controller.printPageRenderer = SheetRenderer(image: image, sheet: sheet, copies: copies)
        let paperDelegate = PaperDelegate(sheet: sheet)
        delegate = paperDelegate
        controller.delegate = paperDelegate

        if silent, let printerURL = settings.printerURL {
            let printer = UIPrinter(url: printerURL)
            guard await printer.contactPrinter() else {
                return .failed("Printer \(settings.printerName ?? "") tidak terjangkau. Pastikan menyala dan satu WiFi.")
            }
            return await run { controller.print(to: printer, completionHandler: $0) }
        }
        return await run { completion in
            if UIDevice.current.userInterfaceIdiom == .pad, let view = UIApplication.shared.topController?.view {
                let source = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
                return controller.present(from: source, in: view, animated: true, completionHandler: completion)
            }
            return controller.present(animated: true, completionHandler: completion)
        }
    }

    private func run(_ start: (@escaping UIPrintInteractionController.CompletionHandler) -> Bool) async -> PrintOutcome {
        await withCheckedContinuation { continuation in
            var finished = false
            let started = start { _, completed, error in
                guard !finished else { return }
                finished = true
                if let error {
                    continuation.resume(returning: .failed(error.localizedDescription))
                } else {
                    continuation.resume(returning: completed ? .sent : .cancelled)
                }
            }
            if !started, !finished {
                finished = true
                continuation.resume(returning: .failed("Dialog cetak tidak bisa dibuka. Coba lagi."))
            }
        }
    }

    func choosePrinter() async {
        let picker = UIPrinterPickerController(initiallySelectedPrinter: settings.printerURL.map { UIPrinter(url: $0) })
        let chosen: UIPrinter? = await withCheckedContinuation { continuation in
            var finished = false
            let completion: UIPrinterPickerController.CompletionHandler = { controller, selected, _ in
                guard !finished else { return }
                finished = true
                continuation.resume(returning: selected ? controller.selectedPrinter : nil)
            }
            let shown: Bool
            if UIDevice.current.userInterfaceIdiom == .pad, let view = UIApplication.shared.topController?.view {
                let source = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
                shown = picker.present(from: source, in: view, animated: true, completionHandler: completion)
            } else {
                shown = picker.present(animated: true, completionHandler: completion)
            }
            if !shown, !finished {
                finished = true
                continuation.resume(returning: nil)
            }
        }
        guard let chosen else { return }
        settings.printerURL = chosen.url
        settings.printerName = chosen.displayName
    }
}

final class SheetRenderer: UIPrintPageRenderer {
    private let image: UIImage
    private let sheet: PrintSheet
    private let copies: Int

    init(image: UIImage, sheet: PrintSheet, copies: Int) {
        self.image = image
        self.sheet = sheet
        self.copies = max(copies, 1)
        super.init()
    }

    override var numberOfPages: Int { copies }

    override func drawPage(at pageIndex: Int, in printableRect: CGRect) {
        draw(in: paperRect)
    }

    /// Kertas di printer bisa sedikit berbeda dari yang diminta (mis. 100x148 untuk 4R),
    /// jadi rancangan diskalakan ke kertas yang benar-benar dipilih.
    func draw(in paper: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        let design = sheet.paper.points(orientation: sheet.orientation)
        context.saveGState()
        context.clip(to: paper)
        // Selisih kecil ditutup penuh; kertas yang rasionya jauh berbeda menampilkan
        // rancangan utuh. Skala selalu seragam supaya wajah tidak gepeng.
        let sx = paper.width / design.width, sy = paper.height / design.height
        let scale = abs(sx / sy - 1) < 0.06 ? max(sx, sy) : min(sx, sy)
        context.translateBy(x: paper.midX - design.width * scale / 2, y: paper.midY - design.height * scale / 2)
        context.scaleBy(x: scale, y: scale)
        for placement in sheet.placements {
            context.saveGState()
            if sheet.placements.count > 1 {
                // Tiap strip dipotong pada bagiannya sendiri.
                let half = sheet.orientation == .portrait
                    ? CGRect(x: placement.midX < design.width / 2 ? 0 : design.width / 2, y: 0, width: design.width / 2, height: design.height)
                    : CGRect(x: 0, y: placement.midY < design.height / 2 ? 0 : design.height / 2, width: design.width, height: design.height / 2)
                context.clip(to: half)
            }
            image.draw(in: placement)
            context.restoreGState()
        }
        context.restoreGState()
    }
}

private final class PaperDelegate: NSObject, UIPrintInteractionControllerDelegate {
    let sheet: PrintSheet
    init(sheet: PrintSheet) { self.sheet = sheet }

    func printInteractionController(_ controller: UIPrintInteractionController, choosePaper papers: [UIPrintPaper]) -> UIPrintPaper {
        UIPrintPaper.bestPaper(forPageSize: sheet.paper.points(orientation: .portrait), withPapersFrom: papers)
    }
}
