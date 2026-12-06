import PDFKit
import SwiftUI
import UIKit

/// What a delivered file is, by its extension — the desktop's preview
/// classification (`apps/desktop/src/lib/local-preview.ts`).
enum ArtifactPreviewKind {
    case pdf, image, html, text, unsupported

    static func of(_ path: String) -> ArtifactPreviewKind {
        switch MediaTags.name(of: path).lowercased().split(separator: ".").last.map(String.init) {
        case "pdf":
            return .pdf
        case "bmp", "gif", "jpeg", "jpg", "png", "svg", "webp":
            return .image
        case "htm", "html":
            return .html
        case "3gp", "7z", "apk", "avi", "bz2", "doc", "docx", "epub", "flac", "gz", "ipa", "key",
             "m2a", "m4a", "mkv", "mov", "mp3", "mp4", "odp", "ods", "odt", "ogg", "opus", "ppt",
             "pptx", "rar", "rtf", "tar", "tgz", "tiff", "wav", "webm", "xls", "xlsx", "xz", "zip":
            return .unsupported
        default:
            return .text
        }
    }
}

/// Loads a delivered file for the preview screen.
@MainActor
@Observable
final class ArtifactPreviewModel {
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var pdfData: Data?
    private(set) var image: UIImage?
    private(set) var html: String?
    private(set) var text = ""
    private(set) var language: String?
    private(set) var isBinary = false
    private(set) var isTruncated = false

    @ObservationIgnored private let client = HermesClient()

    func load(path: String, kind: ArtifactPreviewKind, settings: AppSettings, sessionID: String?) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        await client.configure(baseURL: settings.normalizedServerURL, apiKey: settings.apiKey)
        do {
            switch kind {
            case .pdf:
                pdfData = try await ArtifactDownload.data(
                    path: path, settings: settings, sessionID: sessionID, client: client
                )
            case .image:
                let data = try await client.fsReadDataURL(path: path, sessionID: sessionID)
                if let decoded = UIImage(data: data) {
                    image = decoded
                } else {
                    // An SVG the image decoder cannot open, shown by the web view.
                    html = "<html><body style=\"margin:0;background:transparent\">"
                        + "<img src=\"data:image/svg+xml;base64,\(data.base64EncodedString())\" "
                        + "style=\"max-width:100%;height:auto\"></body></html>"
                }
            case .html:
                let data = try await client.fsReadDataURL(path: path, sessionID: sessionID)
                guard let string = String(data: data, encoding: .utf8) else {
                    throw HermesError.decoding("這個檔案不是 UTF-8 文字")
                }
                html = string
            case .text:
                let response = try await client.fsReadText(path: path, sessionID: sessionID)
                text = response.text ?? ""
                language = response.language
                isBinary = response.binary ?? false
                isTruncated = response.truncated ?? false
            case .unsupported:
                break
            }
        } catch {
            errorMessage = ArtifactDownload.describe(error)
        }
    }
}

/// The screen behind a delivered file's 開啟預覽: a PDF, an image, a page of
/// HTML or a text file, each shown the way the desktop's preview rail shows it.
struct FileArtifactPreviewScreen: View {
    let path: String

    @Environment(\.dismiss) private var dismiss
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @State private var model = ArtifactPreviewModel()
    @State private var isDownloading = false
    @State private var shareURL: URL?

    private var kind: ArtifactPreviewKind { .of(path) }

    var body: some View {
        NavigationStack {
            Group {
                if model.isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let error = model.errorMessage {
                    EmptyStateView(systemImage: "doc.questionmark", title: "無法預覽", message: error)
                } else {
                    content
                }
            }
            .navigationTitle(MediaTags.name(of: path))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: download) {
                        if isDownloading {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.down.to.line")
                        }
                    }
                    .disabled(isDownloading)
                    .accessibilityLabel("下載")
                }
            }
        }
        .task {
            await model.load(path: path, kind: kind, settings: settings, sessionID: store.currentSessionID)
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

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .pdf:
            if let data = model.pdfData {
                PDFDocumentView(data: data)
                    .ignoresSafeArea(edges: .bottom)
            } else {
                unavailable
            }
        case .image:
            if let image = model.image {
                ScrollView {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .padding(Metrics.gutter)
                }
            } else if let html = model.html {
                WebPreviewView(html: html) { _ in }
                    .ignoresSafeArea(edges: .bottom)
            } else {
                unavailable
            }
        case .html:
            if let html = model.html {
                WebPreviewView(html: html) { _ in }
                    .ignoresSafeArea(edges: .bottom)
            } else {
                unavailable
            }
        case .text:
            if model.isBinary {
                unavailable
            } else {
                ScrollView {
                    if isMarkdown {
                        MarkdownText(source: model.text)
                            .padding(Metrics.gutter)
                    } else {
                        CodeBlock(code: model.text, language: model.language)
                            .padding(Metrics.gutter)
                    }
                    if model.isTruncated {
                        Text("檔案較長，只顯示前面一段")
                            .font(Typo.meta)
                            .foregroundStyle(Palette.textTertiary)
                            .padding(.top, Metrics.space2)
                    }
                }
            }
        case .unsupported:
            unavailable
        }
    }

    private var unavailable: some View {
        EmptyStateView(
            systemImage: "doc.questionmark",
            title: "無法預覽",
            message: "這個格式不能在 App 裡顯示；下載後可以用其他 App 開啟。"
        )
    }

    private var isMarkdown: Bool {
        ["md", "markdown", "mdown", "mkd"].contains(
            MediaTags.name(of: path).lowercased().split(separator: ".").last.map(String.init) ?? ""
        )
    }

    private func download() {
        isDownloading = true
        Task {
            shareURL = try? await ArtifactDownload.fetch(
                path: path, settings: settings, sessionID: store.currentSessionID
            )
            isDownloading = false
        }
    }
}

/// A PDF, scaled to fit.
private struct PDFDocumentView: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(data: data)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document == nil {
            view.document = PDFDocument(data: data)
        }
    }
}
