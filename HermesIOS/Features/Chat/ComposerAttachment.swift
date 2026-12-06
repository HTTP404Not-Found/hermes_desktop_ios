import PhotosUI
import SwiftUI
import UIKit

enum ImageDownscale {
    /// A phone photo as the gateway can read it: JPEG, at most 2048 px on its
    /// long edge and under 20 MB. The photo library hands back HEIC, whose
    /// bytes the gateway cannot recognise and would save under a `.png` name
    /// the model cannot open.
    static func prepare(
        _ image: UIImage,
        maxEdge: CGFloat = 2048,
        maxBytes: Int = 20 * 1024 * 1024
    ) -> PendingImage? {
        let scale = min(1, maxEdge / max(image.size.width, image.size.height))
        let target = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let resized = UIGraphicsImageRenderer(size: target).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }

        var quality: CGFloat = 0.85
        while true {
            guard let data = resized.jpegData(compressionQuality: quality) else { return nil }
            if data.count <= maxBytes {
                let thumbnail = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { _ in
                    image.draw(in: CGRect(origin: .zero, size: CGSize(width: 256, height: 256)))
                }
                return PendingImage(
                    jpegData: data,
                    thumbnail: thumbnail.jpegData(compressionQuality: 0.7) ?? data,
                    filename: "photo-\(UUID().uuidString).jpg"
                )
            }
            guard quality > 0.3 else { return nil }
            quality -= 0.15
        }
    }

    /// The image a picked photo item carries.
    static func prepare(_ item: PhotosPickerItem) async -> PendingImage? {
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data)
        else { return nil }
        return prepare(image)
    }
}

/// The camera, for the 拍照 row.
struct CameraPicker: UIViewControllerRepresentable {
    var onCapture: (UIImage) -> Void

    @Environment(\.dismiss) private var dismiss

    static var isAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator(onCapture: onCapture, dismiss: dismiss)
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onCapture: (UIImage) -> Void
        private let dismiss: DismissAction

        init(onCapture: @escaping (UIImage) -> Void, dismiss: DismissAction) {
            self.onCapture = onCapture
            self.dismiss = dismiss
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                onCapture(image)
            }
            dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            dismiss()
        }
    }
}

/// The workspace tree as a picker: tap a file to attach it to the next message.
struct WorkspaceFilePicker: View {
    var onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(HermesStore.self) private var store
    @Environment(AppSettings.self) private var settings
    @State private var tree = ProjectTreeStore()

    /// The working directory of the session that is open, or of the most
    /// recent one that has a workspace — the same root the Files tab browses.
    private var rootPath: String? {
        if let currentID = store.currentSessionID,
           let session = store.sessions.first(where: { $0.id == currentID }),
           let cwd = session.cwd?.trimmingCharacters(in: .whitespacesAndNewlines),
           !cwd.isEmpty
        {
            return cwd
        }
        return store.sessions
            .compactMap { $0.cwd?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }

    var body: some View {
        NavigationStack {
            Group {
                if tree.isLoading && tree.rows.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if tree.rows.isEmpty {
                    EmptyStateView(
                        systemImage: "folder",
                        title: "沒有可附加的檔案",
                        message: tree.errorMessage ?? "這個工作區是空的，或還沒有選擇工作目錄。"
                    )
                } else {
                    List(tree.rows) { row in
                        Button {
                            if row.node.isDirectory {
                                Task { await tree.toggle(row.node, settings: settings) }
                            } else {
                                onPick(row.node.path)
                                dismiss()
                            }
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: row.node.isDirectory
                                    ? (row.isExpanded ? "folder.fill" : "folder")
                                    : ProjectFileIcon.symbol(for: row.node))
                                    .font(.system(size: 14))
                                    .foregroundStyle(row.node.isDirectory ? settings.accent.fill : Palette.textSecondary)
                                    .frame(width: 20)
                                Text(row.node.name)
                                    .font(Typo.body)
                                    .foregroundStyle(Palette.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer(minLength: 0)
                                if row.isLoading {
                                    ProgressView().controlSize(.mini)
                                } else if row.node.isDirectory {
                                    Image(systemName: row.isExpanded ? "chevron.down" : "chevron.right")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(Palette.textTertiary)
                                }
                            }
                            .padding(.leading, CGFloat(row.depth) * 16)
                            .padding(.vertical, 3)
                            // The empty stretch beside the name is a spacer,
                            // which takes no taps: without this only the name
                            // and the icon are the button.
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("挑選檔案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .task { await tree.load(root: rootPath, settings: settings) }
    }
}

/// A place to paste what a terminal printed; it joins the prompt as a code block.
struct TerminalPasteSheet: View {
    var onPaste: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(Typo.monoSmall)
                .foregroundStyle(Palette.textPrimary)
                .scrollContentBackground(.hidden)
                .background(Palette.canvas)
                .padding(Metrics.gutter)
                .navigationTitle("終端機輸出")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("取消") { dismiss() }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("加入") {
                            onPaste(text)
                            dismiss()
                        }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
        }
    }
}
