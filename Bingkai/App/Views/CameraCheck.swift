import BingkaiCore
import SwiftUI

/// Uji kamera sebelum acara. Pertanyaan yang dijawab: apakah foto dari kamera sampai ke iPhone?
struct CameraCheck: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var camera: CameraHub
    @Environment(\.dismiss) private var dismiss
    @State private var photo: URL?
    @State private var photoName = ""
    @State private var failure: String?
    @State private var isShooting = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(camera.status.title).font(.title3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                        if let transfer = camera.transfer {
                            Text(transfer).font(.subheadline).foregroundStyle(Theme.note)
                        } else if !camera.status.isReady {
                            Text(waitingText).font(.subheadline).foregroundStyle(Theme.note)
                        }
                        Button(isShooting ? "Memotret" : "Coba ambil foto", action: shoot)
                            .buttonStyle(PrimaryButtonStyle())
                            .disabled(!camera.canTrigger || isShooting)
                        if let failure {
                            Text(failure).font(.subheadline).foregroundStyle(Theme.alert)
                        }
                    }
                    .padding(.vertical, 6)
                }
                if let photo {
                    Section(title: "Foto uji") {
                        FileImage(url: photo).frame(maxWidth: .infinity).frame(height: 240)
                        Text("\(photoName) sampai di iPhone. Kamera siap dipakai.").font(.subheadline)
                    }
                }
                if !camera.advice.isEmpty {
                    Section(title: "Sebaiknya diubah di kamera") {
                        ForEach(camera.advice, id: \.self) { Text($0).font(.subheadline) }
                    }
                }
                if camera.source == .usb {
                    guide
                    Section {
                        ShareLink("Kirim catatan sambungan", item: report)
                    } footer: {
                        Text("Berisi balasan teknis kamera dan versi iOS, tanpa foto. Berguna bila kamera tetap tidak terbaca.")
                            .foregroundStyle(Theme.note)
                    }
                }
            }
            .navigationTitle("Cek kamera")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Selesai") { dismiss() } } }
        }
        .onAppear(perform: start)
        .onDisappear(perform: stop)
    }

    private var guide: some View {
        Section(title: "Setelan Sony a7 IV") {
            step("Mode USB", "MENU, Setup, USB, USB Connection Mode, pilih Remote Shooting.")
            step("Tempat simpan", "MENU, Network, Cnct./Remote Sht., Remote Shoot Setting, Still Img. Save Dest., pilih Dest.+Camera.")
            step("Ukuran foto", "File Format JPEG dan JPEG Image Size M.")
            step("Koneksi HP", "Putuskan kamera dari Creators' App. Kamera hanya mau dikendalikan satu perangkat.")
            step("Kabel", "Port Lightning: Apple Lightning to USB Camera Adapter lalu kabel USB kamera. Port USB-C: kabel data USB-C.")
            step("Izin iPhone", "Saat kabel terpasang, izinkan aksesori berkabel dan akses kamera eksternal.")
        }
    }

    private func step(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(detail).font(.subheadline).foregroundStyle(Theme.note)
        }
        .accessibilityElement(children: .combine)
    }

    private var waitingText: String {
        switch camera.status {
        case .searching: return "Nyalakan kamera lalu pasang kabelnya. Bila tetap tidak terbaca, ikuti setelan di bawah."
        case .denied: return "Buka Pengaturan iPhone, Bingkai, lalu izinkan akses kamera."
        case .failed: return "Bingkai mencoba lagi begitu kabel dipasang ulang."
        default: return "Tunggu beberapa detik."
        }
    }

    private var report: String {
        let device = UIDevice.current
        return (["Bingkai, \(device.model), iOS \(device.systemVersion)", "Status: \(camera.status.title)"] + camera.log).joined(separator: "\n")
    }

    private func start() {
        Trace.note("Cek kamera muncul")
        camera.onPhoto = { incoming in
            if let old = photo { try? FileManager.default.removeItem(at: old) }
            photo = incoming.fileURL
            photoName = incoming.originalName
            failure = nil
        }
        camera.start(settings.cameraSource)
    }

    private func stop() {
        Trace.note("Cek kamera hilang")
        camera.onPhoto = nil
        camera.stop()
        if let photo { try? FileManager.default.removeItem(at: photo) }
    }

    private func shoot() {
        isShooting = true
        failure = nil
        Task {
            failure = await camera.capture()
            isShooting = false
        }
    }
}
