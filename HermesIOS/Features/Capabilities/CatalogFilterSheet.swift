import SwiftUI

/// The catalogue filters, in a sheet.
///
/// The desktop keeps them in a sidebar next to the shelves; a phone has no
/// room for that, so the same groups become one sheet with a count of what
/// the current choice would show.
struct CatalogFilterSheet: View {

    @Bindable var store: CatalogStore
    var resultCount: Int

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("只顯示已安裝", isOn: $store.facets.installedOnly)
                    Toggle("只顯示可更新", isOn: $store.facets.updatesOnly)
                } header: {
                    Text("狀態")
                }

                Section {
                    ForEach(store.sourceFacets, id: \.value) { facet in
                        Button {
                            toggle(set: &store.facets.sources, value: facet.value)
                        } label: {
                            FacetRow(
                                title: store.kind == .plugins ? tierLabel(facet.value) : MarketplaceNaming.catalogLabel(facet.value),
                                count: facet.count,
                                isOn: store.facets.sources.contains(facet.value)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text(store.kind == .plugins ? "來源" : "來源")
                }

                Section {
                    ForEach(store.categoryFacets, id: \.value) { facet in
                        Button {
                            toggle(set: &store.facets.categories, value: facet.value)
                        } label: {
                            FacetRow(
                                title: MarketplaceNaming.catalogLabel(facet.label),
                                count: facet.count,
                                isOn: store.facets.categories.contains(facet.value)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("分類")
                }

                Section {
                    ForEach(store.tagFacets, id: \.value) { facet in
                        Button {
                            toggle(set: &store.facets.tags, value: facet.value)
                        } label: {
                            FacetRow(
                                title: facet.value,
                                count: facet.count,
                                isOn: store.facets.tags.contains(facet.value)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("標籤")
                }
            }
            .navigationTitle("篩選")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("清除") { store.facets = CatalogFacets() }
                        .disabled(store.facets.isEmpty)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                PrimaryButton(title: "顯示 \(resultCount) 個結果", systemImage: "line.3.horizontal.decrease") {
                    dismiss()
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.vertical, Metrics.space3)
                .background {
                    Rectangle()
                        .fill(Palette.stage)
                        .ignoresSafeArea(edges: .bottom)
                        .overlay(alignment: .top) {
                            Rectangle()
                                .fill(Palette.separator)
                                .frame(height: Metrics.hairline)
                        }
                }
            }
        }
    }

    private func toggle(set: inout Set<String>, value: String) {
        if set.contains(value) {
            set.remove(value)
        } else {
            set.insert(value)
        }
    }

    private func tierLabel(_ source: String) -> String {
        switch source {
        case "official": return "官方"
        case "verified": return "已驗證"
        case "community": return "社群"
        default: return MarketplaceNaming.catalogLabel(source)
        }
    }
}

// MARK: - Facet row

/// One filter choice: the label, how many rows it holds and whether it is on.
struct FacetRow: View {
    var title: String
    var count: Int
    var isOn: Bool

    var body: some View {
        HStack(spacing: Metrics.space2) {
            Image(systemName: isOn ? "checkmark.square.fill" : "square")
                .font(.system(size: 15))
                .foregroundStyle(isOn ? Primitive.blue : Palette.textTertiary)
            Text(title)
                .font(Typo.body)
                .foregroundStyle(Palette.textPrimary)
            Spacer(minLength: 8)
            Text("\(count)")
                .font(Typo.meta)
                .monospacedDigit()
                .foregroundStyle(Palette.textTertiary)
        }
        .contentShape(Rectangle())
    }
}
