import Foundation
import Observation

/// A folder the user files their agents into.
///
/// The desktop calls these "roster sections" — user-made folders over the
/// roster, kept on the machine rather than on the gateway, because they are a
/// way of *looking* at the agents, not a way of changing them.
struct AgentSection: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    /// The agent names in this section. An agent is in one section or in none.
    var agents: [String]
    var collapsed: Bool

    init(id: String = UUID().uuidString, name: String, agents: [String] = [], collapsed: Bool = false) {
        self.id = id
        self.name = name
        self.agents = agents
        self.collapsed = collapsed
    }
}

/// The user's sections, kept in the defaults domain.
@MainActor
@Observable
final class AgentSectionStore {
    private static let storageKey = "hermes.agentSections"

    private(set) var sections: [AgentSection] = []

    init() {
        #if DEBUG
        // Sections live on the device, so a test that makes one says so and
        // starts from an empty store instead of inheriting the last run's.
        if UserDefaults.standard.bool(forKey: "hermes.resetAgentSections") {
            UserDefaults.standard.removeObject(forKey: Self.storageKey)
        }
        #endif
        load()
    }

    // MARK: - Reading

    /// The section an agent is filed under, if any.
    func section(containing agent: String) -> AgentSection? {
        sections.first { $0.agents.contains(agent) }
    }

    /// The agents of a section, in the order the section lists them.
    func agents(in section: AgentSection, from profiles: [ProfileInfo]) -> [ProfileInfo] {
        let byName = Dictionary(profiles.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        return section.agents.compactMap { byName[$0] }
    }

    /// The agents that are in no section.
    func unfiled(from profiles: [ProfileInfo]) -> [ProfileInfo] {
        let filed = Set(sections.flatMap(\.agents))
        return profiles.filter { !filed.contains($0.name) }
    }

    /// Drop the agents that no longer exist on the gateway.
    ///
    /// A section holds names, so an agent deleted elsewhere leaves a name
    /// behind and the section claims to have more agents than it shows.
    func prune(against profiles: [ProfileInfo]) {
        let names = Set(profiles.map(\.name))
        var changed = false
        for index in sections.indices {
            let kept = sections[index].agents.filter { names.contains($0) }
            if kept.count != sections[index].agents.count {
                sections[index].agents = kept
                changed = true
            }
        }
        if changed { save() }
    }

    // MARK: - Writing

    func addSection(named name: String) -> AgentSection {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let section = AgentSection(name: trimmed.isEmpty ? "新 Section" : trimmed)
        sections.append(section)
        save()
        return section
    }

    func removeSection(id: String) {
        sections.removeAll { $0.id == id }
        save()
    }

    func renameSection(id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = sections.firstIndex(where: { $0.id == id }) else { return }
        sections[index].name = trimmed
        save()
    }

    func toggleCollapsed(id: String) {
        guard let index = sections.firstIndex(where: { $0.id == id }) else { return }
        sections[index].collapsed.toggle()
        save()
    }

    /// File an agent under a section, taking it out of the one it was in.
    func move(agent: String, to sectionID: String?) {
        for index in sections.indices {
            sections[index].agents.removeAll { $0 == agent }
        }
        if let sectionID, let index = sections.firstIndex(where: { $0.id == sectionID }) {
            sections[index].agents.append(agent)
        }
        save()
    }

    // MARK: - Storage

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: Self.storageKey),
              let decoded = try? JSONDecoder().decode([AgentSection].self, from: data)
        else { return }
        sections = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(sections) else { return }
        UserDefaults.standard.set(data, forKey: Self.storageKey)
    }
}
