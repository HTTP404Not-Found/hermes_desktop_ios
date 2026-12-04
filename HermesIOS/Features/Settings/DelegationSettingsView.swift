import SwiftUI

/// The delegation screen — the desktop's "Delegation" page.
///
/// Which backend runs subagents, the model routes that backend may choose
/// from, and the profiles a subagent may run as. The routing block is written
/// wholesale by the gateway, so every save sends the whole block.
struct DelegationSettingsView: View {
    @Environment(AppSettings.self) private var settings

    @State private var delegation = DelegationSettingsStore()
    @State private var config = SettingsStore()
    @State private var editingRoute: RouteEditorTarget?
    @State private var pendingDelete: DelegationRouting.ModelRoute?

    private struct RouteEditorTarget: Identifiable {
        let id = UUID()
        let route: DelegationRouting.ModelRoute?
    }

    var body: some View {
        List {
            backendSection
            modelMapSection
            profileRoutesSection
            limitsSection
            if let errorMessage = delegation.errorMessage {
                Section {
                    InlineBanner(kind: .error, title: "發生錯誤", message: errorMessage)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            if let notice = delegation.notice {
                Section {
                    InlineBanner(kind: .success, title: notice, message: nil)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if delegation.routing == nil && !delegation.isLoading {
                EmptyStateView(
                    systemImage: "person.2.badge.gearshape.fill",
                    title: "沒有委派路由",
                    message: "這個後端沒有回報委派後端，或這個後端版本不支援委派路由。"
                )
            }
        }
        .navigationTitle("委派")
        .task {
            await delegation.configure(with: settings)
            await config.configure(with: settings)
            await load()
        }
        .refreshable { await load() }
        .sheet(item: $editingRoute) { target in
            DelegationRouteSheet(route: target.route) { route in
                await saveRoutes(with: route)
            }
        }
        .confirmationDialog(
            "確定要刪除這條路由？",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let route = pendingDelete {
                Button("刪除", role: .destructive) {
                    Task { await deleteRoute(route) }
                }
                Button("取消", role: .cancel) { pendingDelete = nil }
            }
        }
    }

    private func load() async {
        await delegation.load()
        await config.load()
    }

    // MARK: - Backend

    private var backendSection: some View {
        Section {
            if let routing = delegation.routing {
                SettingsDetailRow(
                    key: "目前後端",
                    value: routing.configured ?? "default"
                )
                if let reason = routing.blockedReason, !reason.isEmpty {
                    InlineBanner(kind: .warning, title: "這個後端無法使用", message: reason)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
                ForEach(routing.backends ?? []) { backend in
                    Button {
                        Task { await delegation.selectBackend(backend.name) }
                    } label: {
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(backend.displayLabel)
                                    .font(Typo.body)
                                    .foregroundStyle(Palette.textPrimary)
                                if let description = backend.description, !description.isEmpty {
                                    Text(description)
                                        .font(Typo.meta)
                                        .foregroundStyle(Palette.textTertiary)
                                        .lineLimit(2)
                                }
                            }
                            Spacer(minLength: 8)
                            if routing.configured == backend.name {
                                StatusChip(text: "使用中", kind: .running)
                            } else if backend.available == false {
                                StatusChip(text: "不可用", kind: .empty)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            } else if delegation.isLoading {
                ProgressView().controlSize(.small)
            } else {
                Text("這個後端沒有回報委派路由。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            }
        } header: {
            SettingsSectionLabel(title: "委派後端")
        } footer: {
            Text("後端決定子代理在哪裡執行；核心後端無法使用時，代理會拒絕啟動子代理。")
        }
    }

    // MARK: - Model map

    private var modelMapSection: some View {
        Section {
            let routes = delegation.routing?.modelMap?.options ?? []
            if routes.isEmpty {
                Text("尚未設定模型路由。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(routes) { route in
                    routeRow(route)
                }
            }

            if let defaultRoute = delegation.routing?.modelMap?.defaultRoute {
                SettingsDetailRow(key: "預設路由", value: defaultRoute)
            }

            Button {
                editingRoute = RouteEditorTarget(route: nil)
            } label: {
                Label("新增模型路由", systemImage: "plus.circle.fill")
                    .font(Typo.body)
            }
        } header: {
            SettingsSectionLabel(title: "模型路由")
        } footer: {
            Text("每條路由告訴代理什麼時候該用哪個模型；描述是代理選擇時讀到的那一行。")
        }
    }

    private func routeRow(_ route: DelegationRouting.ModelRoute) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(route.name)
                    .font(Typo.body)
                    .foregroundStyle(Palette.textPrimary)
                if delegation.routing?.modelMap?.defaultRoute == route.name {
                    StatusChip(text: "預設", kind: .defaultChip)
                }
                Spacer(minLength: 0)
            }
            Text([route.provider, route.model].compactMap { $0 }.joined(separator: " · "))
                .font(Typo.meta)
                .foregroundStyle(Palette.textTertiary)
            if let description = route.description, !description.isEmpty {
                Text(description)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(2)
            }
            HStack(spacing: 14) {
                Button("編輯") {
                    editingRoute = RouteEditorTarget(route: route)
                }
                .font(Typo.caption)
                .buttonStyle(.plain)
                .foregroundStyle(Primitive.blue)
                Button("刪除", role: .destructive) {
                    pendingDelete = route
                }
                .font(Typo.caption)
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 2)
    }

    private func saveRoutes(with edited: DelegationRouting.ModelRoute?) async {
        var routes = delegation.routing?.modelMap?.options ?? []
        if let edited {
            if let index = routes.firstIndex(where: { $0.name == edited.name }) {
                routes[index] = edited
            } else {
                routes.append(edited)
            }
        }
        await delegation.saveModelMap(options: routes, defaultRoute: delegation.routing?.modelMap?.defaultRoute)
    }

    private func deleteRoute(_ route: DelegationRouting.ModelRoute) async {
        var routes = (delegation.routing?.modelMap?.options ?? []).filter { $0.name != route.name }
        let defaultRoute = delegation.routing?.modelMap?.defaultRoute == route.name ? nil : delegation.routing?.modelMap?.defaultRoute
        await delegation.saveModelMap(options: routes, defaultRoute: defaultRoute)
    }

    // MARK: - Profile routes

    private var profileRoutesSection: some View {
        Section {
            let profiles = delegation.routing?.profileRoutes?.profiles ?? []
            if profiles.isEmpty {
                Text("尚未設定設定檔路由。")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.textTertiary)
            } else {
                ForEach(profiles) { profile in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(profile.name)
                                .font(Typo.body)
                                .foregroundStyle(Palette.textPrimary)
                            if let description = profile.description, !description.isEmpty {
                                Text(description)
                                    .font(Typo.meta)
                                    .foregroundStyle(Palette.textTertiary)
                            }
                        }
                        Spacer(minLength: 8)
                        if delegation.routing?.profileRoutes?.defaultRoute == profile.name {
                            StatusChip(text: "預設", kind: .defaultChip)
                        }
                    }
                }
            }
            if let defaultRoute = delegation.routing?.profileRoutes?.defaultRoute {
                SettingsDetailRow(key: "預設設定檔", value: defaultRoute)
            }
        } header: {
            SettingsSectionLabel(title: "設定檔路由")
        } footer: {
            Text("子代理可以以哪些 Hermes 設定檔的身分執行。")
        }
    }

    // MARK: - Limits

    private var limitsSection: some View {
        Section {
            SettingsConfigField(
                store: config,
                path: "delegation.max_iterations",
                title: "最大迭代次數",
                placeholder: "0"
            )
            SettingsConfigField(
                store: config,
                path: "delegation.max_concurrent_children",
                title: "同時子代理上限",
                placeholder: "0"
            )
            SettingsConfigField(
                store: config,
                path: "delegation.child_timeout_seconds",
                title: "子代理逾時",
                subtitle: "秒",
                placeholder: "0"
            )
            SettingsConfigField(
                store: config,
                path: "delegation.reasoning_effort",
                title: "推理強度",
                emptyOption: "（沿用主要模型）"
            )
        } header: {
            SettingsSectionLabel(title: "委派限制")
        }
    }
}

// MARK: - Route editor

/// One model route: what it is called, which model it uses and what the
/// agent should read to decide it fits.
struct DelegationRouteSheet: View {
    let route: DelegationRouting.ModelRoute?
    var onSave: (DelegationRouting.ModelRoute) async -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var description = ""
    @State private var model = ""
    @State private var provider = ""
    @State private var baseUrl = ""
    @State private var reasoningEffort = ""
    @State private var didLoad = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField("名稱", text: $name)
                        .font(Typo.field)
                    TextField("說明", text: $description, axis: .vertical)
                        .font(Typo.field)
                        .lineLimit(2...4)
                } header: {
                    SettingsSectionLabel(title: "路由")
                } footer: {
                    Text("說明是代理選擇路由時讀到的那一行，請寫成一句完整的建議。")
                }

                Section {
                    TextField("供應商", text: $provider)
                        .font(Typo.field)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("模型", text: $model)
                        .font(Typo.field)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Base URL（選填）", text: $baseUrl)
                        .font(Typo.field)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    Picker("推理強度", selection: $reasoningEffort) {
                        Text("（沿用主要模型）").tag("")
                        ForEach(SettingsFieldFallback.reasoningEfforts, id: \.self) { effort in
                            Text(effort).tag(effort)
                        }
                    }
                    .pickerStyle(.menu)
                } header: {
                    SettingsSectionLabel(title: "模型")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle(route == nil ? "新增路由" : "編輯路由")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("儲存") {
                        Task { await save() }
                    }
                    .disabled(name.isEmpty || model.isEmpty || provider.isEmpty)
                }
            }
            .onAppear {
                guard !didLoad else { return }
                didLoad = true
                name = route?.name ?? ""
                description = route?.description ?? ""
                model = route?.model ?? ""
                provider = route?.provider ?? ""
                baseUrl = route?.baseUrl ?? ""
                reasoningEffort = route?.reasoningEffort ?? ""
            }
        }
    }

    private func save() async {
        var edited = route ?? DelegationRouting.ModelRoute(name: name)
        edited.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.description = description.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.provider = provider.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.baseUrl = baseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        edited.reasoningEffort = reasoningEffort.isEmpty ? nil : reasoningEffort
        await onSave(edited)
        dismiss()
    }
}
