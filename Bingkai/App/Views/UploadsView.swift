import BingkaiCore
import SwiftUI

struct UploadsView: View {
    @EnvironmentObject private var uploads: UploadManager
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(uploads.status.text)
                    if case .uploading(_, let progress) = uploads.status { ProgressView(value: progress) }
                    if uploads.waitingCount > 0 || !uploads.failedJobs.isEmpty {
                        Button("Coba semua sekarang") { uploads.retryAll() }
                    }
                }
                group("Gagal", uploads.failedJobs)
                group("Menunggu", uploads.jobs.filter { $0.state == .waiting })
                Section {
                    LabeledContent("Selesai", value: "\(uploads.jobs.filter { $0.state == .done }.count) berkas")
                }
            }
            .navigationTitle("Upload Google Drive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Selesai") { dismiss() } } }
        }
    }

    @ViewBuilder private func group(_ title: String, _ jobs: [UploadJob]) -> some View {
        if !jobs.isEmpty {
            Section(title: "\(title) (\(jobs.count))") {
                ForEach(jobs) { job in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(job.remoteName)
                        Text(library.event(job.eventID)?.name ?? "").font(.footnote).foregroundStyle(Theme.note)
                        if let error = job.lastError {
                            Text(error).font(.footnote).foregroundStyle(job.state == .failed ? Theme.alert : Theme.note)
                        }
                    }
                }
            }
        }
    }
}
