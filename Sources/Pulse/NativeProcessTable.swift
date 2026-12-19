import SwiftUI

@MainActor
final class NativeProcessTable: NSTableView, NSTableViewDelegate, NSTableViewDataSource {
    var rows: [ProcessRow] = []
    private var fields: [Column] = []
    private var peaks: [Column: Double] = [:]
    private var refreshing = false
    private var timestamp: Date?
    var model: ProcessModel?
    var changed: (Set<ProcessID>) -> Void = { _ in }

    var targets: [ProcessRow] {
        selectedRowIndexes.compactMap { rows.indices.contains($0) ? rows[$0] : nil }
    }

    func configure() {
        headerView = nil
        style = .plain
        backgroundColor = .clear
        usesAlternatingRowBackgroundColors = false
        allowsMultipleSelection = true
        allowsEmptySelection = true
        intercellSpacing = .zero
        focusRingType = .none
        columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        let column = NSTableColumn(identifier: .init("pulse"))
        column.resizingMask = .autoresizingMask
        addTableColumn(column)
        delegate = self
        dataSource = self
        target = self
        doubleAction = #selector(doubleClicked)
    }

    func render(_ values: [ProcessRow], fields: [Column], date: Date, selected: Set<ProcessID>) {
        guard timestamp != date || self.fields != fields || selected != Set(targets.map(\.id)) || !rows.elementsEqual(values, by: { $0.id == $1.id }) else { return }
        refreshing = true
        defer { refreshing = false }
        self.fields = fields
        timestamp = date
        rows = values
        peaks = [.cpu: max(10, rows.compactMap(\.cpu).max() ?? 0),
                 .memory: max(1, rows.compactMap(\.memory).max() ?? 0),
                 .power: max(0.01, rows.compactMap(\.power).max() ?? 0)]
        let retained = IndexSet(rows.indices.filter { selected.contains(rows[$0].id) })
        reloadData()
        if retained != selectedRowIndexes { selectRowIndexes(retained, byExtendingSelection: false) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = rows[row]
        let content = ProcessCell(row: item, fields: fields, peaks: peaks, compact: rowHeight < 38)
        let key = NSUserInterfaceItemIdentifier("processCell")
        let view = makeView(withIdentifier: key, owner: self) as? RowHost ?? RowHost(rootView: content)
        view.identifier = key
        view.rootView = content
        view.toolTip = item.count > 1 ? "\(item.name) · \(item.count) processes" : item.name
        return view
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if !refreshing { changed(Set(targets.map(\.id))) }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { deselectAll(nil) }
        else { super.keyDown(with: event) }
    }

    @objc func doubleClicked() {
        guard rows.indices.contains(clickedRow) else { return }
        model?.inspect(rows[clickedRow])
    }

    func run(_ action: RowAction) {
        guard let model else { return }
        ProcessActions.perform(action, rows: targets, model: model, parent: window)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenu(at: row(at: convert(event.locationInWindow, from: nil)))
    }

    func contextMenu(at index: Int) -> NSMenu? {
        guard rows.indices.contains(index), let model else { return nil }
        window?.makeFirstResponder(self)
        if !selectedRowIndexes.contains(index) { selectRowIndexes([index], byExtendingSelection: false) }
        let selection = targets
        let menu = NSMenu()
        for action in RowAction.available(selection) {
            let quit = action == .quit || action == .force
            let shortcut = quit && model.inspectors.isEmpty
            if action == .quit { menu.addItem(.separator()) }
            let item = NSMenuItem(title: action.title(quit ? selection.filter(\.canQuit).count : selection.count),
                                  action: #selector(contextAction(_:)), keyEquivalent: shortcut ? "q" : "")
            item.keyEquivalentModifierMask = action == .force ? [.option, .command] : .command
            item.target = self
            // Capture identities at right-click, even if a refresh changes sort order.
            let perform: () -> Void = { ProcessActions.perform(action, rows: selection, model: model) }
            item.representedObject = perform
            menu.addItem(item)
        }
        return menu
    }

    @objc private func contextAction(_ sender: NSMenuItem) {
        (sender.representedObject as? () -> Void)?()
    }
}

// Let NSTableView own click tracking, including command- and shift-click.
private final class RowHost: NSHostingView<ProcessCell> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct ProcessIcon: View {
    let row: ProcessRow
    var size: CGFloat = 28
    private static let icons = NSCache<NSString, NSImage>()

    var body: some View {
        Group {
            if let path = row.app?.path ?? row.path {
                Image(nsImage: Self.icon(path)).resizable()
            } else {
                Image(systemName: "gearshape.2").foregroundStyle(.secondary)
            }
        }.frame(width: size, height: size)
    }

    private static func icon(_ path: String) -> NSImage {
        if let image = icons.object(forKey: path as NSString) { return image }
        let image = NSWorkspace.shared.icon(forFile: path)
        icons.countLimit = 96
        icons.setObject(image, forKey: path as NSString)
        return image
    }
}

private struct ProcessCell: View {
    let row: ProcessRow
    let fields: [Column]
    let peaks: [Column: Double]
    let compact: Bool

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                ProcessIcon(row: row, size: compact ? 22 : 28)
                Text(row.name).font(.system(size: 13, weight: .medium))
            }.frame(maxWidth: .infinity, alignment: .leading)
            ForEach(fields, id: \.self) { field in
                HStack(spacing: 3) {
                    if let peak = peaks[field] {
                        Meter(percent: field.number(row).map { $0 * 100 / peak }, tint: field.tint)
                            .frame(width: 29, height: 4)
                    }
                    Spacer(minLength: 0)
                    Text(field.text(row)).font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .minimumScaleFactor(0.82)
                }
                .padding(.leading, 10).frame(width: field.width)
            }
        }
        .lineLimit(1).padding(.horizontal, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { Divider().opacity(0.5) }
    }
}

// Let a whole number of compact rows fit at the top of each list.
private final class ProcessScrollView: NSScrollView {
    var preferredHeight: CGFloat = 40

    override func layout() {
        super.layout()
        guard let table = documentView as? NativeProcessTable, contentSize.height > preferredHeight else { return }
        let count = max(1, (contentSize.height / preferredHeight).rounded())
        let height = (contentSize.height / count).rounded(.down)
        if table.rowHeight != height { table.rowHeight = height }
    }
}

struct ProcessTable: NSViewRepresentable {
    let rows: [ProcessRow]
    let fields: [Column]
    let model: ProcessModel
    let compact: Bool
    @Binding var selected: Set<ProcessID>

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = ProcessScrollView()
        scroll.preferredHeight = compact ? 32 : 40
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = NSScroller.preferredScrollerStyle == .overlay
        scroll.drawsBackground = false
        let table = NativeProcessTable()
        table.configure()
        table.autoresizingMask = [.width]
        table.rowHeight = compact ? 32 : 40
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NativeProcessTable else { return }
        table.model = model
        table.changed = { selected = $0 }
        table.render(rows, fields: fields, date: model.snapshot.date, selected: selected)
    }
}
