import SwiftUI

struct AppList: View {
    let model: ProcessModel
    let parent: ProcessID?
    @State private var options: TableOptions
    @State private var selected: Set<ProcessID> = []
    @State private var query = ""
    @FocusState private var searching: Bool

    init(model: ProcessModel, mode: TableMode, parent: ProcessID? = nil) {
        self.model = model
        self.parent = parent
        _options = State(initialValue: TableOptions(mode))
    }

    private var mode: TableMode { options.mode }
    private var showSearch: Bool { options.scope != .top && parent == nil }
    private var scopes: [Scope] { mode.detailed ? [.all, .mine, .apps] : [.top, .apps, .all] }

    var body: some View {
        let rows = options.rows(model.snapshot, query: query, parent: parent, keeping: selected)
        let selection = rows.filter { selected.contains($0.id) }
        VStack(spacing: 0) {
            if showSearch {
                HStack(spacing: 10) {
                    filter
                    Spacer()
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search", text: $query).textFieldStyle(.plain).focused($searching)
                            .onExitCommand { selected.removeAll(); searching = false }
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 7).frame(width: 180, height: 25)
                    .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
                    if mode.detailed { columnsMenu }
                }.padding(.bottom, 9)
            }
            HStack(spacing: 0) {
                if parent != nil {
                    Text("Related processes").fontWeight(.semibold)
                } else if !showSearch { filter }
                else { header(.name) }
                Spacer(minLength: 0)
                ForEach(options.fields, id: \.self) { field in
                    header(field).frame(width: field.width, alignment: .trailing)
                }
            }
            .padding(.trailing, NSScroller.preferredScrollerStyle == .legacy ? 4 + NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 4)
            .padding(.bottom, showSearch ? 7 : 12)
            Divider()
            ProcessTable(rows: rows, fields: options.fields, model: model, compact: mode != .overview, selected: $selected)
                .overlay {
                    if model.failed { Text("Process list unavailable").foregroundStyle(.secondary) }
                    else if rows.isEmpty { Text("No matching processes").foregroundStyle(.secondary) }
                }
            if !selection.isEmpty { toolbar(selection) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pulseFind)) { _ in
            guard parent == nil, model.inspectors.isEmpty else { return }
            if options.scope == .top { setScope(.apps) }
            Task { @MainActor in searching = true }
        }
        .onChange(of: model.snapshot.date) {
            if !selected.isEmpty { selected.formIntersection(rows.map(\.id)) }
        }
        .onChange(of: query) { selected.formIntersection(rows.map(\.id)) }
    }

    private func setScope(_ scope: Scope) {
        options.scope = scope
        options.save()
        selected.removeAll()
        query = ""
    }

    private var filter: some View {
        Menu {
            ForEach(scopes, id: \.self) { scope in
                Button { setScope(scope) } label: {
                    if options.scope == scope { Label(scope.rawValue, systemImage: "checkmark") }
                    else { Text(scope.rawValue) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(options.scope.rawValue).font(.system(size: 15, weight: .semibold))
                Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(.secondary)
            }
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }

    private var columnsMenu: some View {
        Menu {
            ForEach(mode.columns, id: \.self) { field in
                Toggle(field.rawValue, isOn: Binding(get: { !options.hidden.contains(field) }, set: { on in
                    if on { options.hidden.remove(field) }
                    else { options.hidden.insert(field) }
                    if options.hidden.contains(options.sort) { options.order(by: options.fields.first ?? .name) }
                    options.save()
                }))
            }
        } label: { Image(systemName: "slider.horizontal.3") }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Choose columns")
    }

    private func header(_ field: Column) -> some View {
        let active = options.sort == field
        return Button {
            options.order(by: field)
            options.save()
        } label: {
            HStack(spacing: 3) {
                if active {
                    Image(systemName: options.descending ? "chevron.down" : "chevron.up").font(.system(size: 10, weight: .bold))
                }
                Text(field.rawValue).lineLimit(1)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(active ? field.tint : .secondary)
        }.buttonStyle(.plain)
        .help(field == .power ? "Average CPU power from macOS energy counters. Apple Energy Impact is unavailable." :
              field == .cpu ? "100% corresponds to one CPU core" : "Sort by " + field.rawValue)
    }

    private func toolbar(_ selection: [ProcessRow]) -> some View {
        let eligible = selection.filter(\.canQuit).count
        return VStack(spacing: 6) {
            Divider()
            HStack {
                Text("\(selection.count) selected").foregroundStyle(.secondary)
                Spacer()
                Button(eligible == 0 || eligible == selection.count ? "Quit" : "Quit \(eligible) apps") {
                    ProcessActions.perform(.quit, rows: selection, model: model)
                }.disabled(eligible == 0)
                Menu {
                    ForEach(RowAction.available(selection), id: \.self) { action in
                        Button(action.title(action == .copy ? selection.count : eligible)) {
                            ProcessActions.perform(action, rows: selection, model: model)
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize().help("More actions")
            }.controlSize(.small)
        }
    }
}
