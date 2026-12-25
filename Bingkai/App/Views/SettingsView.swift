import BingkaiCore
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var account: GoogleAccount
    @EnvironmentObject private var uploads: UploadManager
    @EnvironmentObject private var printer: PrintService
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var confirmSignOut = false

    private var hasClientID: Bool { GoogleOAuth(clientID: settings.clientID) != nil }

    var body: some View {
        NavigationStack {
            Form {
                driveSection
                Section(title: "Printer") {
                    Button { Task { await printer.choosePrinter() } } label: {
                        LabeledContent("Printer AirPrint") { Text(settings.printerName ?? "Pilih") }
                    }
                    .foregroundStyle(.primary)
                    if settings.printerURL != nil {
                        Button("Lupakan printer", role: .destructive) {
                            settings.printerURL = nil
                            settings.printerName = nil
                        }
                    }
                }
                Section {
                    Picker("Resolusi hasil", selection: $settings.dpi) {
                        Text("300 dpi").tag(300)
                        Text("600 dpi").tag(600)
                    }
                } footer: { Text("300 dpi cukup untuk printer foto. 600 dpi membuat berkas lebih besar dan upload lebih lama.").foregroundStyle(Theme.note) }
                Section {
                    if settings.hasPIN {
                        Button("Hapus PIN", role: .destructive) { settings.setPIN(nil) }
                    } else {
                        LabeledField(title: "PIN baru") { SecureField("Minimal 4 angka", text: $pin).keyboardType(.numberPad) }
                        Button("Simpan PIN") {
                            settings.setPIN(pin)
                            pin = ""
                        }
                        .disabled(pin.count < 4)
                    }
                } header: { SectionTitle("PIN operator") } footer: {
                    Text("Diminta saat keluar dari mode Booth. Untuk mengunci iPhone sepenuhnya, nyalakan juga Akses Terpandu di Pengaturan iOS.")
                        .foregroundStyle(Theme.note)
                }
                Section(title: "Kabel kamera") {
                    Group {
                        Text("iPhone dengan port Lightning butuh Lightning to USB Camera Adapter, atau kabel USB-C ke Lightning yang ditandai OTG. Kabel pengisi daya biasa tidak membuat iPhone membaca kamera. iPhone 15 ke atas cukup kabel USB-C.")
                        Text("Sony a7 IV: pilih Remote Shooting di MENU, Setup, USB, USB Connection Mode. Langkah lengkapnya ada di Cek kamera pada layar acara.")
                        Text("Merek lain: pilih mode USB PTP atau PC Connect, dan kosongkan kartu memori sebelum acara agar kamera cepat siap.")
                    }
                    .font(.subheadline)
                }
            }
            .navigationTitle("Pengaturan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Selesai") { dismiss() } } }
        }
    }

    private var driveSection: some View {
        Section {
            if account.isSignedIn {
                LabeledContent("Akun", value: account.email ?? "Tersambung")
                Button("Keluar dari Google", role: .destructive) { confirmSignOut = true }
                    .confirmationDialog("Keluar dari akun Google?", isPresented: $confirmSignOut, titleVisibility: .visible) {
                        Button("Keluar", role: .destructive) {
                            Task {
                                await account.signOut()
                                uploads.accountChanged()
                            }
                        }
                    } message: { Text("Antrean upload berhenti sampai Anda masuk lagi.") }
            } else {
                LabeledField(title: "Client ID OAuth iOS") {
                    TextField("Tempel dari Google Cloud", text: $settings.clientID, axis: .vertical)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().font(.footnote.monospaced())
                }
                Button(account.isBusy ? "Menghubungkan" : "Masuk dengan Google") {
                    Task {
                        await account.signIn(clientID: settings.clientID)
                        uploads.accountChanged()
                    }
                }
                .disabled(!hasClientID || account.isBusy)
            }
            if let problem = account.problem { Text(problem).font(.footnote).foregroundStyle(Theme.alert) }
            Toggle("Upload lewat data seluler", isOn: $settings.allowCellular)
                .onChange(of: settings.allowCellular) { _ in uploads.start() }
        } header: { SectionTitle("Google Drive") } footer: {
            Text(account.isSignedIn
                 ? "Bingkai hanya bisa melihat berkas yang dibuatnya sendiri, bukan isi Drive Anda yang lain."
                 : "Client ID dibuat sekali di Google Cloud Console. Langkahnya ada di README proyek.")
                .foregroundStyle(Theme.note)
        }
    }
}
