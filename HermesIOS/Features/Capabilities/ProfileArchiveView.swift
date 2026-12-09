import SwiftUI
import UIKit

/// The profile archive sheet: export a profile to a shareable file, or
/// import one back.
///
/// The desktop puts both in the sidebar's profile menu
/// (apps/desktop/src/app/chat/sidebar/profile-switcher.tsx:1731), where the
/// export produces a bundle and the import unpacks one. A phone does the same
/// thing with the share sheet in place of the browser's download.
struct ProfileArchiveView: View {
    /// The profile being exported, or nil when importing.
    var profile: ProfileInfo?

    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss

    @State private var store = ProfileArchiveStore()
    @State private var showsImporter = false
    /// The exported file, handed to the share sheet once it is written.
    @State private var shareItem: ShareItem?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Metrics.space4) {
                if let profile {
                    exportSection(profile)
                }

                importSection

                if let errorMessage = store.errorMessage {
                    InlineBanner(kind: .error, title: errorMessage)
                }
                if let notice = store.notice {
                    InlineBanner(kind: .success, title: notice)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.vertical, Metrics.space4)
            .navigationTitle(profile == nil ? "匯入設定檔" : "設定檔封存")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("關閉") { dismiss() }
                }
            }
            .task {
                await store.configure(with: settings)
            }
            .fileImporter(
                isPresented: $showsImporter,
                allowedContentTypes: [.data],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    Task { await store.importArchive(from: url) }
                }
            }
            .sheet(item: $shareItem) { item in
                ShareSheet(items: [item.url])
            }
            .onChange(of: store.exportedFile) { _, file in
                // The export is only useful once the reader can send it
                // somewhere, so the share sheet opens as soon as the archive
                // is written.
                if let file {
                    shareItem = ShareItem(url: file)
                }
            }
        }
    }

    // MARK: - Sections

    @ViewBuilder
    private func exportSection(_ profile: ProfileInfo) -> some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            Text("匯出這個設定檔")
                .font(Typo.section)
                .foregroundStyle(Palette.textPrimary)
            Text("閘道器會把設定檔封成一個壓縮檔，再交給你存到別的機器上。憑證不會被包含在裡面。")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)

            PrimaryButton(
                title: store.isBusy ? "處理中" : "匯出設定檔",
                systemImage: "square.and.arrow.up",
                isLoading: store.isBusy
            ) {
                Task { await store.exportArchive(profile) }
            }

            if let command = store.setupCommand {
                VStack(alignment: .leading, spacing: 4) {
                    Text("在另一台機器上安裝")
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textSecondary)
                    Text(command)
                        .font(Typo.monoSmall)
                        .foregroundStyle(Palette.textPrimary)
                        .textSelection(.enabled)
                }
                .padding(Metrics.space3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                        .fill(Palette.fill8)
                }
            }
        }
    }

    private var importSection: some View {
        VStack(alignment: .leading, spacing: Metrics.space3) {
            Text("匯入設定檔")
                .font(Typo.section)
                .foregroundStyle(Palette.textPrimary)
            Text("選一個先前匯出的壓縮檔，會在這台機器上展開成新的設定檔。")
                .font(Typo.callout)
                .foregroundStyle(Palette.textSecondary)

            SecondaryButton(title: "選擇壓縮檔", systemImage: "doc") {
                showsImporter = true
            }
        }
    }
}

/// The state behind the archive sheet.
@MainActor
@Observable
final class ProfileArchiveStore {
    private(set) var isBusy = false
    private(set) var setupCommand: String?
    private(set) var notice: String?
    private(set) var errorMessage: String?
    /// The exported file, offered to the share sheet.
    private(set) var exportedFile: URL?

    /// Export a profile and write the archive where the share sheet can take it.
    func exportArchive(_ profile: ProfileInfo) async {
        isBusy = true
        errorMessage = nil
        notice = nil
        defer { isBusy = false }
        do {
            // The desktop asks the gateway for the archive and then downloads
            // it (apps/desktop/src/lib/browser-profile.ts). A phone does the
            // same two steps, but keeps the bytes so the share sheet can hand
            // them to another app.
            _ = try await ProfileArchiveREST.shared.exportArchive(name: profile.name)
            let data = try await ProfileArchiveREST.shared.downloadArchive(name: profile.name)
            let url = Self.writeArchive(data, named: profile.name)
            exportedFile = url
            notice = "已匯出 \(profile.name)。"
            if let command = try? await ProfileArchiveREST.shared.setupCommand(name: profile.name),
               !command.isEmpty {
                setupCommand = command
            }
        } catch ProfileArchiveError.unsupportedRoute {
            // The gateway does not have the archive routes at all. The
            // desktop answers the same situation with the command to run on
            // the host, because the archive is packed on the gateway's own
            // filesystem and a phone cannot make it.
            errorMessage = Self.unsupportedExportMessage(profile: profile.name)
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    /// Import an archive the reader picked on this phone.
    func importArchive(from url: URL) async {
        isBusy = true
        errorMessage = nil
        notice = nil
        defer { isBusy = false }
        do {
            // The gateway reads a path on its own filesystem, so the file has
            // to reach it first: `POST /api/chat/file-upload` stages it and
            // answers with the path it wrote to.
            // A file the reader picked arrives as a security-scoped URL: it
            // has to be opened for access first, or the read fails with
            // "no permission" and the reader only sees an error.
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let data = try await Data(contentsOf: url)

            // The gateway caps an upload at 16 MiB (WEBAPP_ATTACHMENT_MAX_BYTES),
            // and the desktop never hits that cap because it reads the
            // archive off the backend filesystem. A phone has to send the
            // file, so the cap is checked before the round trip.
            guard data.count <= Self.maxUploadBytes else {
                errorMessage = Self.tooLargeMessage
                return
            }
            let staged = try await ProfileArchiveREST.shared.uploadArchive(
                data: data,
                filename: url.lastPathComponent
            )
            let name = try await ProfileArchiveREST.shared.importArchive(archive: staged)
            notice = "已匯入設定檔 \(name)。"
        } catch HermesError.server(let status, _) where status == 413 {
            // The gateway refused the file for being too large.
            errorMessage = Self.tooLargeMessage
        } catch ProfileArchiveError.unsupportedRoute {
            // The desktop's import flow reports the failure as it is and
            // never offers a host command for it (`store/profile-share.ts`),
            // so neither does the phone.
            errorMessage = Self.unsupportedImportMessage
        } catch {
            errorMessage = HermesStore.describe(error)
        }
    }

    func configure(with settings: AppSettings) async {
        await ProfileArchiveREST.shared.configure(
            baseURL: settings.normalizedServerURL,
            apiKey: settings.apiKey
        )
    }

    /// The upload ceiling the gateway enforces.
    ///
    /// The gateway stages an uploaded file under the active profile and
    /// refuses anything over 16 MiB (WEBAPP_ATTACHMENT_MAX_BYTES,
    /// hermes_constants.py).
    static let maxUploadBytes = 16 * 1024 * 1024

    /// What the reader sees when the archive is too big to send.
    static let tooLargeMessage = "這個封存超過閘道器上傳的上限（16 MiB）。請改用閘道器上已有的封存匯入，或挑一個較小的封存。"

    /// What the reader sees when the gateway cannot serve the export.
    ///
    /// The desktop's answer is the command to run on the host
    /// (`profiles.exportNeedsHost`), and it fits here too: the archive is
    /// packed on the gateway's own filesystem.
    static func unsupportedExportMessage(profile: String) -> String {
        let name = profile.isEmpty ? "default" : profile
        return "這個閘道器沒有提供設定檔封存的端點。請在 Hermes 主機上執行：hermes profile export \(name)"
    }

    /// What the reader sees when the gateway cannot serve the import.
    ///
    /// The import has no host command to offer — the desktop reports the
    /// failure as it is there (`store/profile-share.ts`) — so the phone
    /// only says that the route is missing.
    static let unsupportedImportMessage = "這個閘道器沒有提供匯入設定檔的端點。"

    /// Write the archive where the share sheet can pick it up.
    private static func writeArchive(_ data: Data, named profile: String) -> URL {
        let name = profile.isEmpty ? "hermes-profile" : profile
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-archive.tar.gz")
        try? data.write(to: url, options: .atomic)
        return url
    }
}

/// A file URL the share sheet can be handed.
private struct ShareItem: Identifiable {
    let id = UUID()
    let url: URL
}

/// The system share sheet.
private struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

extension ShareSheet {
    init(item: URL) {
        self.init(items: [item])
    }
}
