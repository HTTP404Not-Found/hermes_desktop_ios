import SwiftUI

/// A thing the agent produced that the desktop would show in the side-by-side
/// preview pane.
struct PreviewArtifact: Identifiable, Hashable {
    enum Kind: String, Hashable {
        case web, code, diff, markdown, image
    }

    var id: String
    var kind: Kind
    var title: String
    var url: URL?
    var code: String?
    var language: String?
    var oldText: String?
    var newText: String?
}

/// The preview pane. On the desktop it sits beside the conversation; on a
/// phone it is a sheet with the same three modes — web, source, diff.
struct PreviewPane: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(HermesStore.self) private var store

    @State private var mode: Mode = .web
    @State private var selectedID: String?
    @State private var loadError: String?

    enum Mode: String, CaseIterable, Identifiable {
        case web = "預覽"
        case code = "原始碼"
        case diff = "差異"

        var id: String { rawValue }
    }

    private var artifacts: [PreviewArtifact] { store.previewArtifacts }

    private var selected: PreviewArtifact? {
        if let selectedID, let match = artifacts.first(where: { $0.id == selectedID }) {
            return match
        }
        return artifacts.first
    }

    var body: some View {
        NavigationStack {
            Group {
                if let artifact = selected {
                    content(for: artifact)
                } else {
                    EmptyStateView(
                        systemImage: "rectangle.split.2x1",
                        title: "沒有可預覽的內容",
                        message: "當代理產生網頁、程式碼或差異時，會在這裡顯示。"
                    )
                }
            }
            .navigationTitle(selected?.title ?? "預覽")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if artifacts.count > 1 {
                        Menu {
                            ForEach(artifacts) { artifact in
                                Button {
                                    selectedID = artifact.id
                                } label: {
                                    Label(artifact.title, systemImage: artifact.id == selected?.id ? "checkmark" : "doc")
                                }
                            }
                        } label: {
                            Image(systemName: "square.stack.3d.up")
                        }
                    }
                }
                ToolbarItem(placement: .principal) {
                    Picker("模式", selection: $mode) {
                        ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 280)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    @ViewBuilder
    private func content(for artifact: PreviewArtifact) -> some View {
        switch mode {
        case .web:
            if let url = artifact.url {
                VStack(spacing: 0) {
                    if let loadError {
                        InlineBanner(kind: .error, title: "預覽載入失敗", message: loadError)
                            .padding(.horizontal, Metrics.gutter)
                            .padding(.top, 8)
                    }
                    WebPreviewView(url: url) { message in
                        loadError = message
                    }
                }
                .ignoresSafeArea(edges: .bottom)
            } else {
                missing("這個預覽沒有可開啟的網址。")
            }
        case .code:
            if let code = artifact.code {
                ScrollView {
                    CodeBlock(code: code, language: artifact.language)
                        .padding(.horizontal, Metrics.gutter)
                        .padding(.vertical, 12)
                }
            } else {
                missing("這個預覽沒有原始碼。")
            }
        case .diff:
            if let oldText = artifact.oldText, let newText = artifact.newText {
                ScrollView {
                    DiffView(oldText: oldText, newText: newText)
                        .padding(.horizontal, Metrics.gutter)
                        .padding(.vertical, 12)
                }
            } else {
                missing("這個預覽沒有差異可以比較。")
            }
        }
    }

    private func missing(_ message: String) -> some View {
        EmptyStateView(
            systemImage: "doc.questionmark",
            title: "無法顯示",
            message: message
        )
    }
}
