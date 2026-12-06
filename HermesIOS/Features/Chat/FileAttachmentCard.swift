import SwiftUI
import UIKit

/// Fetches a file the agent delivered from the gateway's workspace.
enum ArtifactDownload {
    /// The file's bytes.
    ///
    /// The download route has no size cap; the data-URL route does. The desktop
    /// falls back to the second only when the first does not have the file, so
    /// a refusal for any other reason is reported as it is.
    static func data(
        path: String,
        settings: AppSettings,
        sessionID: String?,
        client: HermesClient
    ) async throws -> Data {
        guard let baseURL = settings.normalizedServerURL else { throw HermesError.notConfigured }
        do {
            return try await client.fsDownload(
                baseURL: baseURL, apiKey: settings.apiKey, path: path, sessionID: sessionID
            )
        } catch let error as HermesError {
            guard case .server(let status, _) = error, status == 404 else { throw error }
            return try await client.fsReadDataURL(path: path, sessionID: sessionID)
        }
    }

    /// The file written to a temporary file the share sheet can hand on.
    static func fetch(path: String, settings: AppSettings, sessionID: String?) async throws -> URL {
        let client = HermesClient()
        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
        let data = try await data(path: path, settings: settings, sessionID: sessionID, client: client)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(MediaTags.name(of: path))
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Why the gateway refused a file, in the reader's words.
    static func describe(_ error: Error) -> String {
        guard let hermesError = error as? HermesError else { return error.localizedDescription }
        if case .server(let status, _) = hermesError {
            switch status {
            case 403: return "閘道器不允許讀取這個檔案。"
            case 404: return "閘道器上找不到這個檔案。"
            case 413: return "這個檔案太大，無法在這裡顯示；請改用下載。"
            default: break
            }
        }
        return hermesError.errorDescription ?? "未知錯誤"
    }
}

/// The card the desktop shows under an answer that delivered a file: its name,
/// a download and a preview.
struct FileAttachmentCard: View {
    let path: String

    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @State private var isDownloading = false
    @State private var errorMessage: String?
    @State private var shareURL: URL?
    @State private var isPreviewing = false

    private var accent: Color { settings.accent.fill }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 34, height: 34)
                    .background {
                        RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                            .fill(Palette.fill8)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(MediaTags.name(of: path))
                        .font(Typo.body.weight(.semibold))
                        .foregroundStyle(Palette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(path)
                        .font(Typo.micro)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 8) {
                Button(action: download) {
                    HStack(spacing: 5) {
                        if isDownloading {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.down.to.line")
                        }
                        Text("下載")
                    }
                    .font(Typo.meta.weight(.semibold))
                    .foregroundStyle(Palette.textPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background {
                        RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                            .fill(Palette.fill8)
                    }
                }
                .buttonStyle(.plain)
                .disabled(isDownloading)

                Button {
                    isPreviewing = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "eye")
                        Text("開啟預覽")
                    }
                    .font(Typo.meta.weight(.semibold))
                    .foregroundStyle(Palette.textPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background {
                        RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                            .fill(Palette.fill8)
                    }
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(Typo.micro)
                    .foregroundStyle(Palette.badgeRed)
            }
        }
        .padding(11)
        .background {
            RoundedRectangle(cornerRadius: Metrics.radiusControl, style: .continuous)
                .fill(Palette.sunken)
        }
        .sheet(isPresented: $isPreviewing) {
            FileArtifactPreviewScreen(path: path)
        }
        .sheet(
            isPresented: Binding(
                get: { shareURL != nil },
                set: { if !$0 { shareURL = nil } }
            )
        ) {
            if let shareURL {
                SessionShareSheet(items: [shareURL])
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private var symbol: String {
        switch MediaTags.name(of: path).lowercased().split(separator: ".").last.map(String.init) {
        case "pdf": return "doc.richtext"
        case "png", "jpg", "jpeg", "gif", "webp", "bmp", "tiff", "svg": return "photo"
        case "mp4", "mov", "avi", "mkv", "webm", "3gp": return "film"
        case "mp3", "m2a", "wav", "ogg", "opus", "m4a", "flac": return "waveform"
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar": return "archivebox"
        case "xlsx", "xls", "ods", "csv", "tsv": return "tablecells"
        case "pptx", "ppt", "odp", "key": return "rectangle.on.rectangle"
        case "docx", "doc", "odt", "rtf", "txt", "md", "epub": return "doc.text"
        case "html", "htm": return "globe"
        default: return "doc"
        }
    }

    private func download() {
        isDownloading = true
        errorMessage = nil
        Task {
            do {
                shareURL = try await ArtifactDownload.fetch(
                    path: path, settings: settings, sessionID: store.currentSessionID
                )
            } catch {
                errorMessage = ArtifactDownload.describe(error)
            }
            isDownloading = false
        }
    }
}
