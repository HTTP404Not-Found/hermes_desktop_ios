import SwiftUI

// MARK: - Schedule pick

/// When a routine runs.
///
/// The desktop composes the schedule strings the scheduler already accepts: a
/// five-field cron expression for the recurring presets, a local time for a
/// one-off, and the user's own words for anything else. The picker reads an
/// existing routine back into the same shape, so editing one never re-parses
/// a phrase it did not write.
enum AutoScheduleFrequency: String, CaseIterable, Identifiable {
    case daily
    case hourly
    case weekdays
    case weekly
    case monthly
    case once
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .daily: return "每天"
        case .hourly: return "每小時"
        case .weekdays: return "平日"
        case .weekly: return "每週"
        case .monthly: return "每月"
        case .once: return "單次"
        case .custom: return "自訂"
        }
    }
}

struct AutoSchedulePick: Hashable {
    var frequency: AutoScheduleFrequency = .daily
    /// Only the clock of this date is read.
    var timeDate: Date = Date()
    var weekday: String = "1"
    var monthday: String = "1"
    var onceDate: Date = Date()
    var custom: String = ""

    static let weekdayNames = ["週日", "週一", "週二", "週三", "週四", "週五", "週六"]

    var time: String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: timeDate)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    var date: String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: onceDate)
        return String(
            format: "%04d-%02d-%02d",
            parts.year ?? 2026,
            parts.month ?? 1,
            parts.day ?? 1
        )
    }

    /// The schedule string the backend stores for this pick.
    var expression: String {
        switch frequency {
        case .custom:
            return custom.trimmingCharacters(in: .whitespacesAndNewlines)
        case .hourly:
            return "0 * * * *"
        case .daily:
            return cron(monthDay: "*", dayOfWeek: "*")
        case .weekdays:
            return cron(monthDay: "*", dayOfWeek: "1-5")
        case .weekly:
            return cron(monthDay: "*", dayOfWeek: weekday)
        case .monthly:
            return cron(monthDay: monthday.isEmpty ? "1" : monthday, dayOfWeek: "*")
        case .once:
            return "\(date)T\(time)"
        }
    }

    private func cron(monthDay: String, dayOfWeek: String) -> String {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: timeDate)
        return "\(parts.minute ?? 0) \(parts.hour ?? 0) \(monthDay) * \(dayOfWeek)"
    }

    /// The pick in plain words; nil when it would not save.
    var readBack: String? {
        switch frequency {
        case .custom:
            return nil
        case .hourly:
            return "每小時"
        case .daily:
            return "每天 \(time)"
        case .weekdays:
            return "平日 \(time)"
        case .weekly:
            let index = Int(weekday) ?? 1
            return "每\(Self.weekdayNames[((index % 7) + 7) % 7]) \(time)"
        case .monthly:
            return "每月 \(monthday) 號 \(time)"
        case .once:
            return "\(date) \(time)"
        }
    }

    /// The picker for a routine that already exists.
    init(expression: String, kind: String?) {
        let trimmed = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        if kind == "interval" {
            frequency = .custom
            custom = trimmed
            return
        }

        let parts = trimmed
            .split(whereSeparator: { $0 == " " || $0 == "\t" })
            .map(String.init)
        guard parts.count == 5, trimmed != "0 * * * *" else {
            frequency = .custom
            custom = trimmed
            return
        }

        let minute = parts[0]
        let hour = parts[1]
        let monthDay = parts[2]
        let month = parts[3]
        let weekDay = parts[4]
        guard month == "*", let parsedMinute = Int(minute), let parsedHour = Int(hour) else {
            frequency = .custom
            custom = trimmed
            return
        }

        timeDate = Self.date(hour: parsedHour, minute: parsedMinute)

        if monthDay == "*" {
            if weekDay == "*" {
                frequency = .daily
                return
            }
            if weekDay == "1-5" {
                frequency = .weekdays
                return
            }
            if let day = Int(weekDay), day <= 7 {
                frequency = .weekly
                weekday = String(day % 7)
                return
            }
        } else if Int(monthDay) != nil, weekDay == "*" {
            frequency = .monthly
            monthday = monthDay
            return
        }

        frequency = .custom
        custom = trimmed
    }

    init() {
        onceDate = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
    }

    private static func date(hour: Int, minute: Int) -> Date {
        Calendar.current.date(
            bySettingHour: hour,
            minute: minute,
            second: 0,
            of: Date()
        ) ?? Date()
    }
}

// MARK: - Editor

/// The create / edit sheet for a routine.
///
/// The desktop's editor is a wide dialog with the same fields; a phone gets
/// the same fields in a scrolling form with the save button pinned to the
/// bottom, and the schedule read back in plain words so a cron expression is
/// never the only thing on screen.
struct RoutineEditorView: View {

    let target: RoutineEditorTarget
    let store: RoutinesStore

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var prompt = ""
    @State private var pick = AutoSchedulePick()
    @State private var deliver = "local"
    @State private var modelChoiceID = ""
    @State private var selectedSkills: Set<String> = []
    @State private var script = ""
    @State private var noAgent = false
    @State private var profile = ""
    @State private var runLimit = ""
    @State private var catchUp = false
    @State private var rememberLastRun = false
    @State private var enabled = true
    @State private var scheduleError = false
    @State private var promptError = false
    @State private var isSaving = false
    @State private var didLoad = false

    private var editing: AutoRoutine? {
        if case .edit(let routine) = target { return routine }
        return nil
    }

    private var blueprint: AutoBlueprint? {
        if case .blueprint(let blueprint) = target { return blueprint }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                basics
                schedule
                content
                delivery
                advanced
            }
            .scrollContentBackground(.hidden)
            .background { Palette.canvas.ignoresSafeArea() }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("儲存") { save() }
                        .fontWeight(.semibold)
                        .disabled(isSaving)
                }
            }
            .safeAreaInset(edge: .bottom) { saveBar }
            .task {
                await store.loadEditorData()
                load()
            }
        }
    }

    private var title: String {
        switch target {
        case .new: return "新增例程"
        case .edit: return "編輯例程"
        case .blueprint(let blueprint): return blueprint.title
        }
    }

    // MARK: Sections

    private var basics: some View {
        Section {
            TextField("名稱", text: $name)

            if !store.profiles.isEmpty {
                Picker("代理", selection: $profile) {
                    Text("目前代理").tag("")
                    ForEach(store.profiles) { profile in
                        Text(profile.title).tag(profile.name)
                    }
                }
            }

            Toggle("啟用", isOn: $enabled)
        } header: {
            Text("基本")
        }
    }

    private var schedule: some View {
        Section {
            Picker("頻率", selection: $pick.frequency) {
                ForEach(AutoScheduleFrequency.allCases) { frequency in
                    Text(frequency.title).tag(frequency)
                }
            }

            switch pick.frequency {
            case .daily, .weekdays:
                DatePicker("時間", selection: $pick.timeDate, displayedComponents: .hourAndMinute)
            case .weekly:
                DatePicker("時間", selection: $pick.timeDate, displayedComponents: .hourAndMinute)
                Picker("星期", selection: $pick.weekday) {
                    ForEach(0..<7, id: \.self) { day in
                        Text(AutoSchedulePick.weekdayNames[day]).tag(String(day))
                    }
                }
            case .monthly:
                DatePicker("時間", selection: $pick.timeDate, displayedComponents: .hourAndMinute)
                Stepper("每月的 \(pick.monthday) 號", value: monthdayValue, in: 1...31)
            case .once:
                DatePicker("日期", selection: $pick.onceDate, displayedComponents: .date)
                DatePicker("時間", selection: $pick.timeDate, displayedComponents: .hourAndMinute)
            case .hourly, .custom:
                EmptyView()
            }

            if pick.frequency == .custom {
                TextField("每 2 小時 / 0 9 * * *", text: $pick.custom)
                    .font(Typo.mono)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            if scheduleError {
                Label("請選擇排程方式", systemImage: "exclamationmark.triangle.fill")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.danger)
            } else if let readBack = pick.readBack {
                Text(readBack)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textSecondary)
            }
        } header: {
            Text("排程")
        }
    }

    private var content: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                TextField("要代理做什麼", text: $prompt, axis: .vertical)
                    .lineLimit(3...8)
                    .font(Typo.field)
                if promptError {
                    Label("請填寫指令，或改用只跑腳本", systemImage: "exclamationmark.triangle.fill")
                        .font(Typo.meta)
                        .foregroundStyle(Palette.danger)
                }
            }

            if !store.skills.isEmpty {
                NavigationLink {
                    SkillPickerView(skills: store.skills, selection: $selectedSkills)
                } label: {
                    HStack {
                        Text("技能")
                        Spacer()
                        Text(selectedSkills.isEmpty ? "無" : "\(selectedSkills.count) 個")
                            .foregroundStyle(Palette.textTertiary)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                TextField("腳本（選填）", text: $script, axis: .vertical)
                    .lineLimit(3...8)
                    .font(Typo.mono)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }

            Toggle("只跑腳本，不呼叫代理", isOn: $noAgent)
        } header: {
            Text("內容")
        }
    }

    private var delivery: some View {
        Section {
            if store.deliveryTargets.isEmpty {
                Text("這個閘道沒有回報可用的結果去向，結果只會保留在執行紀錄裡。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(store.deliveryTargets) { target in
                    Button {
                        toggleDeliver(target.id)
                    } label: {
                        HStack {
                            Image(systemName: isSelected(target.id) ? "checkmark.square.fill" : "square")
                                .foregroundStyle(isSelected(target.id) ? Primitive.blue : Palette.textTertiary)
                            Text(target.name)
                                .foregroundStyle(Palette.textPrimary)
                            Spacer()
                            if !target.homeTargetSet && target.homeEnvVar != nil {
                                Text("需要設定頻道")
                                    .font(Typo.micro)
                                    .foregroundStyle(Palette.textTertiary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("沒有勾選任何一項時，結果只會保留在執行紀錄裡。")
                .font(Typo.micro)
                .foregroundStyle(Palette.textTertiary)
        } header: {
            Text("結果去向")
        }
    }

    private var advanced: some View {
        Section {
            if !store.modelChoices.isEmpty {
                Picker("模型", selection: $modelChoiceID) {
                    Text("跟隨預設").tag("")
                    ForEach(store.modelChoices) { choice in
                        Text(choice.label).tag(choice.id)
                    }
                }
            }

            TextField("執行次數上限（留空為不限）", text: $runLimit)
                .keyboardType(.numberPad)

            Toggle("錯過時補跑一次", isOn: $catchUp)

            Toggle("沿用上一次的結果", isOn: $rememberLastRun)
        } header: {
            Text("進階")
        }
    }

    // MARK: - Save

    private var saveBar: some View {
        PrimaryButton(
            title: isSaving ? "儲存中" : "儲存",
            systemImage: "checkmark",
            isLoading: isSaving,
            action: { save() }
        )
        .padding(.horizontal, Metrics.gutter)
        .padding(.vertical, Metrics.space2)
        .background {
            Rectangle()
                .fill(Palette.stage)
                .ignoresSafeArea(edges: .bottom)
                .shadow(color: .black.opacity(0.08), radius: 8, y: -2)
        }
    }

    private var monthdayValue: Binding<Int> {
        Binding(
            get: { Int(pick.monthday) ?? 1 },
            set: { pick.monthday = String($0) }
        )
    }

    private func load() {
        guard !didLoad else { return }
        didLoad = true

        if let routine = editing {
            name = routine.name
            prompt = routine.prompt
            pick = AutoSchedulePick(
                expression: routine.scheduleExpression,
                kind: routine.scheduleKind
            )
            deliver = routine.deliver ?? "local"
            selectedSkills = Set(routine.skills)
            script = routine.script ?? ""
            noAgent = routine.noAgent
            profile = routine.profile ?? ""
            runLimit = (routine.repeatTimes ?? 0) > 0 ? String(routine.repeatTimes ?? 0) : ""
            catchUp = routine.catchUp ?? false
            rememberLastRun = routine.contextFrom.contains { $0.lowercased() == "self" }
            enabled = routine.enabled
            if let model = routine.model, !model.isEmpty {
                let provider = routine.provider ?? ""
                modelChoiceID = AutoModelChoice(provider: provider, model: model).id
            }
            return
        }

        if let blueprint {
            let prefill = blueprint.prefill
            name = prefill?.name.isEmpty == false ? (prefill?.name ?? blueprint.title) : blueprint.title
            prompt = prefill?.prompt.isEmpty == false ? (prefill?.prompt ?? "") : blueprint.details
            if let schedule = prefill?.schedule, !schedule.isEmpty {
                pick = AutoSchedulePick(expression: schedule, kind: "cron")
            }
            if let deliverValue = prefill?.deliver, !deliverValue.isEmpty, deliverValue != "origin" {
                deliver = deliverValue
            }
            selectedSkills = Set(prefill?.skills ?? [])
            return
        }

        name = ""
        prompt = ""
        pick = AutoSchedulePick()
    }

    private func isSelected(_ targetID: String) -> Bool {
        deliverTargets.contains(targetID)
    }

    private var deliverTargets: [String] {
        deliver
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != "local" }
    }

    private func toggleDeliver(_ targetID: String) {
        var current = deliverTargets
        if let index = current.firstIndex(of: targetID) {
            current.remove(at: index)
        } else {
            current.append(targetID)
        }
        deliver = current.isEmpty ? "local" : current.joined(separator: ",")
    }

    private func save() {
        scheduleError = pick.expression.isEmpty
        promptError = prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !noAgent
        guard !scheduleError, !promptError else { return }

        isSaving = true
        Task {
            let saved: Bool
            if let routine = editing {
                saved = await store.update(
                    id: routine.id,
                    updates: updates(),
                    profile: profile.isEmpty ? nil : profile
                ) != nil
            } else {
                saved = await store.create(
                    createBody(),
                    profile: profile.isEmpty ? nil : profile
                ) != nil
            }
            isSaving = false
            if saved { dismiss() }
        }
    }

    private func createBody() -> [String: HermesValue] {
        var body: [String: HermesValue] = [
            "prompt": .string(prompt.trimmingCharacters(in: .whitespacesAndNewlines)),
            "schedule": .string(pick.expression),
            "deliver": .string(deliver.isEmpty ? "local" : deliver),
            "paused": .bool(!enabled),
        ]
        if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["name"] = .string(name.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if !selectedSkills.isEmpty {
            body["skills"] = .array(selectedSkills.sorted().map { .string($0) })
        }
        if !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            body["script"] = .string(script.trimmingCharacters(in: .whitespacesAndNewlines))
            body["no_agent"] = .bool(noAgent)
        }
        if !modelChoiceID.isEmpty,
           let choice = store.modelChoices.first(where: { $0.id == modelChoiceID }) {
            body["model"] = .string(choice.model)
            if !choice.provider.isEmpty {
                body["provider"] = .string(choice.provider)
            }
        }
        if let limit = Int(runLimit), limit > 0 {
            body["repeat"] = .number(Double(limit))
        }
        body["catch_up"] = .bool(catchUp)
        if rememberLastRun {
            body["context_from"] = .array([.string("self")])
        }
        return body
    }

    private func updates() -> [String: HermesValue] {
        var updates: [String: HermesValue] = [
            "prompt": .string(prompt.trimmingCharacters(in: .whitespacesAndNewlines)),
            "schedule": .string(pick.expression),
            "name": .string(name.trimmingCharacters(in: .whitespacesAndNewlines)),
            "deliver": .string(deliver.isEmpty ? "local" : deliver),
            "enabled": .bool(enabled),
            "catch_up": .bool(catchUp),
        ]
        if let limit = Int(runLimit), limit > 0 {
            updates["repeat"] = .number(Double(limit))
        } else {
            updates["repeat"] = .null
        }
        updates["context_from"] = rememberLastRun
            ? .array([.string("self")])
            : .array([])
        if !selectedSkills.isEmpty {
            updates["skills"] = .array(selectedSkills.sorted().map { .string($0) })
        }
        if !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updates["script"] = .string(script.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if !modelChoiceID.isEmpty,
           let choice = store.modelChoices.first(where: { $0.id == modelChoiceID }) {
            updates["model"] = .string(choice.model)
            if !choice.provider.isEmpty {
                updates["provider"] = .string(choice.provider)
            }
        }
        return updates
    }
}

// MARK: - Skill picker

/// The skills a routine may use.
struct SkillPickerView: View {
    var skills: [SkillInfo]
    @Binding var selection: Set<String>

    var body: some View {
        List {
            ForEach(skills) { skill in
                Button {
                    if selection.contains(skill.name) {
                        selection.remove(skill.name)
                    } else {
                        selection.insert(skill.name)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(
                            systemName: selection.contains(skill.name)
                                ? "checkmark.square.fill"
                                : "square"
                        )
                        .foregroundStyle(
                            selection.contains(skill.name) ? Primitive.blue : Palette.textTertiary
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(skill.name)
                                .font(Typo.body)
                                .foregroundStyle(Palette.textPrimary)
                            if let description = skill.description, !description.isEmpty {
                                Text(description)
                                    .font(Typo.meta)
                                    .foregroundStyle(Palette.textTertiary)
                                    .lineLimit(2)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .navigationTitle("技能")
        .navigationBarTitleDisplayMode(.inline)
    }
}
