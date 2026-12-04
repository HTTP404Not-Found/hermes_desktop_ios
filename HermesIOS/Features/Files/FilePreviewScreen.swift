import Foundation
import Observation
import SwiftUI
import UIKit

/// What a preview screen knows about the file it shows.
@MainActor
@Observable
final class FilePreviewModel {
    private(set) var text = ""
    private(set) var byteSize: Int?
    private(set) var modifiedAt: Date?
    private(set) var language: String?
    private(set) var mimeType: String?
    private(set) var resolvedPath: String?
    private(set) var isLoading = false
    private(set) var isBinary = false
    private(set) var isTruncated = false
    private(set) var errorMessage: String?

    @ObservationIgnored private let client = HermesClient()
    @ObservationIgnored private var configuredBaseURL: URL?
    @ObservationIgnored private var configuredAPIKey: String?

    func load(node: ProjectFileNode, settings: AppSettings) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        await configure(settings)

        do {
            let response = try await client.fsReadText(path: node.path)
            text = response.text ?? ""
            byteSize = response.byteSize
            language = response.language
            mimeType = response.mimeType
            resolvedPath = response.path
            isBinary = response.binary ?? false
            isTruncated = response.truncated ?? false
        } catch {
            errorMessage = Self.describe(error)
            return
        }

        // The timestamp lives on the download route, so it is a second call:
        // a gateway that refuses it must not hide the file itself.
        guard let baseURL = settings.normalizedServerURL else { return }
        guard let metadata = try? await client.fsFileMetadata(
            baseURL: baseURL,
            apiKey: settings.apiKey,
            path: node.path
        ) else { return }
        if byteSize == nil { byteSize = metadata.byteSize }
        modifiedAt = metadata.modifiedAt
    }

    private func configure(_ settings: AppSettings) async {
        let baseURL = settings.normalizedServerURL
        let apiKey = settings.apiKey
        guard configuredBaseURL != baseURL || configuredAPIKey != apiKey else { return }
        configuredBaseURL = baseURL
        configuredAPIKey = apiKey
        await client.configure(baseURL: baseURL, apiKey: apiKey)
    }

    private static func describe(_ error: Error) -> String {
        if let hermesError = error as? HermesError {
            if case .server(let status, _) = hermesError, status == 403 {
                return "gateway 不允許讀取這個檔案。"
            }
            if case .server(let status, _) = hermesError, status == 413 {
                return "這個檔案太大，gateway 拒絕傳送它的內容。"
            }
            return hermesError.errorDescription ?? "未知錯誤"
        }
        return error.localizedDescription
    }
}

/// One file, read.
///
/// The desktop's preview pane offers Rendered / Source / Edit; the phone keeps
/// the first two — a phone is not the place to edit a file, and the gateway
/// has no write call for it either.
struct FilePreviewScreen: View {
    var node: ProjectFileNode

    @Environment(AppSettings.self) private var settings
    @Environment(HermesStore.self) private var store
    @Environment(AppRouter.self) private var router

    @State private var model = FilePreviewModel()
    @State private var mode: Mode = .preview

    enum Mode: String, CaseIterable, Identifiable {
        case preview = "預覽"
        case source = "原始碼"

        var id: String { rawValue }
    }

    private var accent: Color { settings.accent.fill }

    private var isMarkdown: Bool {
        let ext = node.name.lowercased()
        return ext.hasSuffix(".md") || ext.hasSuffix(".markdown") || ext.hasSuffix(".mdx")
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Palette.separator)
            modeSwitch
            Divider().overlay(Palette.separator)
            content
        }
        .background(Palette.canvas)
        .navigationTitle(node.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        UIPasteboard.general.string = model.resolvedPath ?? node.path
                    } label: {
                        Label("複製路徑", systemImage: "doc.on.doc")
                    }
                    Button {
                        attachToChat()
                    } label: {
                        Label("附加到對話", systemImage: "paperclip")
                    }
                    Button {
                        Task { await model.load(node: node, settings: settings) }
                    } label: {
                        Label("重新載入", systemImage: "arrow.clockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task {
            await model.load(node: node, settings: settings)
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(model.resolvedPath ?? node.path)
                .font(Typo.monoSmall)
                .foregroundStyle(Palette.textSecondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)

            HStack(spacing: 8) {
                if let byteSize = model.byteSize {
                    metaItem(systemImage: "doc", text: FileFormatting.byteCount(byteSize))
                }
                if let modifiedAt = model.modifiedAt {
                    metaItem(systemImage: "clock", text: FileFormatting.timestamp(modifiedAt))
                } else {
                    metaItem(systemImage: "clock", text: "修改時間未提供")
                }
                if let language = model.language, language != "text" {
                    metaItem(systemImage: "chevron.left.forwardslash.chevron.right", text: language)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Metrics.space4)
        .padding(.vertical, Metrics.space3)
        .background(Palette.stage)
    }

    private func metaItem(systemImage: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
                .font(.system(size: 10))
            Text(text)
                .font(Typo.micro)
        }
        .foregroundStyle(Palette.textTertiary)
    }

    private var modeSwitch: some View {
        Picker("模式", selection: $mode) {
            ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, Metrics.space4)
        .padding(.vertical, Metrics.space2)
        .background(Palette.stage)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if model.isLoading && model.text.isEmpty {
            loadingState
        } else if let errorMessage = model.errorMessage {
            errorState(errorMessage)
        } else if model.isBinary {
            EmptyStateView(
                systemImage: "doc.questionmark",
                title: "無法預覽",
                message: "這是二進位檔案，gateway 只回傳它的內容類型，沒有可讀的文字。"
            )
        } else if mode == .preview {
            previewBody
        } else {
            sourceBody
        }
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("正在讀取檔案…")
                .font(Typo.meta)
                .foregroundStyle(Palette.textTertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 14) {
            InlineBanner(kind: .error, title: "無法讀取", message: message)
            SecondaryButton(title: "重新載入", systemImage: "arrow.clockwise") {
                Task { await model.load(node: node, settings: settings) }
            }
            Spacer(minLength: 0)
        }
        .padding(Metrics.space4)
    }

    private var previewBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.space3) {
                if model.isTruncated {
                    InlineBanner(
                        kind: .warning,
                        title: "內容被截斷",
                        message: "gateway 只傳送了這個檔案的前一段，切到「原始碼」也會看到同樣的內容。"
                    )
                }
                if isMarkdown {
                    MarkdownText(source: model.text)
                } else {
                    Text(model.text.isEmpty ? "這個檔案是空的。" : model.text)
                        .font(Typo.body)
                        .foregroundStyle(Palette.textPrimary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(Metrics.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var sourceBody: some View {
        ScrollView {
            CodeBlock(code: model.text, language: model.language)
                .padding(.horizontal, Metrics.space4)
                .padding(.vertical, Metrics.space3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Actions

    private func attachToChat() {
        let reference = "@\(node.path) "
        store.draft = store.draft.isEmpty ? reference : store.draft + " " + reference
        router.selectedTab = .chat
    }
}
