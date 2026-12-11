// Decode the gateway's project tree with the app's own models.
//
// The phone reads the tree from GET /api/profiles/projects/tree
// (hermes_cli/web_routers/profiles.py::get_profiles_projects_tree). The wire
// keys are the gateway's camelCase ones, and the app's decoder leaves a
// camelCase key alone — so "totalCostUsd" has to be spelled exactly that way
// for the model's "totalCostUSD" to fill, and "active_id" has to reach the
// model's "activeID" through the snake-case conversion.
//
//     swiftc -o probe scripts/probe-project-tree-decode.swift \
//         HermesIOS/Core/Models/HermesModels.swift \
//         HermesIOS/Features/Sessions/ProjectTreeModels.swift
//     ./probe build/project-tree.json
//
// The probe takes the captured payload as its argument and checks that the
// real models read it: the counts, the spend, the lanes and the ownership.

import Foundation

/// The chat models' role (HermesChat.swift). The models file names it in one
/// computed property; this probe never reads it.
enum HermesRole: String, Codable, Sendable {
    case user, assistant, system, tool
}

/// The worktree model (GitWorktrees.swift). The tree's builder names it in one
/// parameter; this probe never reads it.
struct GitWorktree: Codable, Hashable, Identifiable {
    var path: String
    var branch: String?
    var isMain: Bool?
    var detached: Bool?
    var locked: Bool?

    var id: String { path }
}

extension SessionInfo {
    /// The project a conversation belongs to (HermesProjects.swift). The
    /// tree's grouping reads it; this probe never reads it.
    var projectKey: String? {
        guard let projectID, !projectID.isEmpty else { return nil }
        return projectID
    }
}

@main
struct ProjectTreeDecodeProbe {
    static func main() {
        var failures = 0
        let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ""
        guard !path.isEmpty, let data = FileManager.default.contents(atPath: path) else {
            print("FAIL: no payload to read")
            print("failures: 1")
            exit(1)
        }

        let payload: HermesProjectTreePayload
        do {
            payload = try HermesCoding.decoder.decode(HermesProjectTreePayload.self, from: data)
        } catch {
            print("FAIL: the tree did not decode:", error)
            print("failures: 1")
            exit(1)
        }

        let projects = payload.projects ?? []
        print("projects ->", projects.map { $0.label })
        if projects.isEmpty {
            print("FAIL: the tree carried no project")
            failures += 1
        }

        // 1. The stored project, with the conversation that sits in its folder.
        guard let project = projects.first(where: { $0.id == "proj-hermes-ios" }) else {
            print("FAIL: the stored project did not come back")
            print("failures: (failures + 1)")
            exit(1)
        }
        print("project ->", project.label, project.sessionCount ?? -1,
              project.sessionIds ?? [], project.previewSessions?.map { $0.id } ?? [])
        if project.label != "Hermes iOS" {
            print("FAIL: the project label did not decode")
            failures += 1
        }
        if project.sessionIds != ["sess-ios-port"] {
            print("FAIL: the owner set did not decode:", project.sessionIds ?? [])
            failures += 1
        }
        if project.sessionCount != 1 {
            print("FAIL: the conversation count did not decode:", project.sessionCount ?? -1)
            failures += 1
        }
        guard let preview = project.previewSessions?.first else {
            print("FAIL: the preview conversation did not decode")
            print("failures: \(failures + 1)")
            exit(1)
        }
        if preview.id != "sess-ios-port" {
            print("FAIL: the preview conversation is another one:", preview.id)
            failures += 1
        }
        if preview.cwd != "/Users/you/Documents/hermes_ios" {
            print("FAIL: the conversation's folder did not decode:", preview.cwd ?? "")
            failures += 1
        }

        // 2. The spend: the project's "totalCostUsd" has to reach the model's
        //    "totalCostUSD", and it has to be the conversation's own spend.
        if project.totalCostUSD != preview.actualCostUSD {
            print("FAIL: the spend did not decode:",
                  project.totalCostUSD ?? -1, preview.actualCostUSD ?? -1)
            failures += 1
        }
        if project.totalTokens != preview.totalTokens {
            print("FAIL: the token total did not decode:",
                  project.totalTokens ?? -1, preview.totalTokens)
            failures += 1
        }

        // 3. The newest activity: a number of seconds, the conversation's own
        //    stamp.
        if let lastActive = project.lastActive, let stamp = preview.lastActive {
            if abs(lastActive - stamp.timeIntervalSince1970) > 1 {
                print("FAIL: the activity stamp did not decode:", lastActive, stamp)
                failures += 1
            }
        } else {
            print("FAIL: the activity stamp did not decode")
            failures += 1
        }

        // 4. The folder and its lane: a branch checkout is "<root>::branch::<branch>".
        guard let repo = project.repos?.first(where: { $0.path == "/Users/you/Documents/hermes_ios" }),
              let lane = repo.groups?.first else {
            print("FAIL: the folder or its lane did not decode")
            print("failures: \(failures + 1)")
            exit(1)
        }
        print("folder ->", repo.label, repo.sessionCount ?? -1, lane.id, lane.isMain ?? false)
        if lane.id != "/Users/you/Documents/hermes_ios::branch::main" {
            print("FAIL: the lane id did not decode:", lane.id)
            failures += 1
        }
        if lane.isMain != true {
            print("FAIL: the lane did not decode as the repository's own checkout")
            failures += 1
        }
        if repo.sessionCount != 1 {
            print("FAIL: the folder's count did not decode:", repo.sessionCount ?? -1)
            failures += 1
        }

        // 5. A folder with no conversation still shows up (the gateway seeds it).
        guard let empty = projects.first(where: { $0.id == "proj-docs" }) else {
            print("FAIL: the second stored project did not come back")
            print("failures: \(failures + 1)")
            exit(1)
        }
        if empty.repos?.first(where: { $0.path == "/Users/you/Documents/notes" }) == nil {
            print("FAIL: the empty folder did not come back")
            failures += 1
        }

        // 6. The leftovers get a project of their own.
        if !projects.contains(where: { $0.isAuto == true }) {
            print("FAIL: the automatic project did not come back")
            failures += 1
        }

        // 7. The payload's own fields: ownership is per profile, so there is no
        //    active project here (profiles.py::get_profiles_projects_tree).
        if payload.activeID != nil {
            print("FAIL: an active project came back:", payload.activeID ?? "")
            failures += 1
        }
        if !(payload.scopedSessionIds ?? []).contains("sess-ios-port") {
            print("FAIL: the scoped conversations did not decode:", payload.scopedSessionIds ?? [])
            failures += 1
        }

        print("failures:", failures)
        exit(failures == 0 ? 0 : 1)
    }
}
