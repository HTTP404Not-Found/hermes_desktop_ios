import SwiftUI

// MARK: - Models

/// One stored project, as the gateway reports it in `projects.list`
/// (`hermes_cli/projects_db.py::Project.to_dict`).
struct HermesProject: Codable, Hashable, Identifiable {
    var id: String
    var slug: String?
    var name: String
    var description: String?
    var icon: String?
    var color: String?
    var boardSlug: String?
    var primaryPath: String?
    var archived: Bool?
    var createdAt: Double?
    var folders: [HermesProjectFolder]?

    /// The folder a move targets.
    ///
    /// The desktop moves a conversation into the project root folder
    /// (`projectRootCwd`); a project without a folder has nowhere to move to
    /// and stays out of the menu.
    var rootPath: String? {
        if let primaryPath, !primaryPath.isEmpty { return primaryPath }
        if let folder = folders?.first(where: { $0.isPrimary == true }), !folder.path.isEmpty {
            return folder.path
        }
        return folders?.first?.path
    }
}

/// One folder of a project (`ProjectFolder.to_dict`).
struct HermesProjectFolder: Codable, Hashable {
    var path: String
    var label: String?
    var isPrimary: Bool?
    var addedAt: Double?
}

/// `projects.list`: every project (archived included) and the active one.
struct HermesProjectsPayload: Codable {
    var projects: [HermesProject]?
    var activeID: String?
}

extension SessionInfo {
    /// The project this conversation belongs to.
    ///
    /// A conversation that left its project carries an empty project id (the
    /// gateway stores `""` for the `detached` membership), so the empty
    /// string means "no project" everywhere the phone groups or offers one.
    var projectKey: String? {
        guard let projectID, !projectID.isEmpty else { return nil }
        return projectID
    }
}

// MARK: - Picker

/// The desktop move-to-project submenu, as a sheet.
///
/// The desktop leaves out the conversation own project and the folderless
/// projects (there is nowhere to move to), and moves the conversation into
/// the target root folder.
struct ProjectPickerSheet: View {
    let projects: [HermesProject]
    let currentProjectID: String?
    let onPick: (HermesProject) -> Void
    let onDetach: () -> Void

    @Environment(\.dismiss) private var dismiss

    private var targets: [HermesProject] {
        projects.filter { $0.id != currentProjectID && !($0.rootPath ?? "").isEmpty }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(targets) { project in
                        Button {
                            onPick(project)
                            dismiss()
                        } label: {
                            ProjectPickerRow(project: project)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("移到專案")
                } footer: {
                    Text("移動會把這場對話的工作目錄換成專案的資料夾，並把它記在該專案下。")
                }

                if currentProjectID != nil {
                    Section {
                        Button(role: .destructive) {
                            onDetach()
                            dismiss()
                        } label: {
                            Label("移出專案", systemImage: "folder.badge.minus")
                        }
                    }
                }
            }
            .navigationTitle("專案")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

/// One project row: its name and the folder a move would use.
private struct ProjectPickerRow: View {
    let project: HermesProject

    var body: some View {
        HStack(spacing: Metrics.space3) {
            Image(systemName: "folder.fill")
                .foregroundStyle(Palette.textSecondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(project.name)
                    .font(Typo.callout)
                    .foregroundStyle(Palette.textPrimary)
                if let path = project.rootPath {
                    Text(path)
                        .font(.footnote)
                        .foregroundStyle(Palette.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }
}
