import SwiftUI
import Charts

struct Inspector: View {
    let model: ProcessModel
    let target: ProcessRow
    @State private var history: [Point] = []

    private struct Point: Identifiable {
        let id: Date
        let cpu: Double?
        let memory: Double?
    }

    var body: some View {
        let snapshot = model.snapshot
        let live = snapshot.processes[target.id]
        let row = live ?? target
        let group = snapshot.apps[row.id]
        let helpers = snapshot.helpers(of: row.id)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if model.inspectors.count > 1 {
                    Button { model.inspectors.removeLast(); model.refresh() } label: { Image(systemName: "chevron.left") }
                }
                ProcessIcon(row: row, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Text("PID \(String(row.id.pid))  ·  \(row.user ?? String(row.uid))  ·  \(row.kind ?? Display.missing)")
                        .foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                Button("Done") { model.inspectors.removeAll() }.keyboardShortcut(.cancelAction)
            }
            Text(row.path ?? Display.missing).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).help(row.path ?? "Path unavailable")
            Divider()
            if live == nil {
                Text("This process is no longer running.").foregroundStyle(.secondary)
            } else {
                if let group, group.count > 1 {
                    HStack {
                        Text("App and \(group.count - 1) helpers").fontWeight(.semibold)
                        Spacer()
                        Text("CPU \(Column.cpu.text(group))    RAM \(Column.memory.text(group))    Power \(Display.power(group.power))")
                            .monospacedDigit()
                    }
                    Text("Parent process").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                }
                HStack(spacing: 18) {
                    graph("CPU", value: Column.cpu.text(row), color: .blue, key: \.cpu)
                    graph("RAM", value: Column.memory.text(row), color: .orange, key: \.memory)
                }
                HStack {
                    Stat("CPU time", Display.duration(row.cpuTime))
                    Stat("CPU power", Display.power(row.power))
                    Stat("Threads", Column.threads.text(row))
                    Stat("Idle wake ups", Column.wakeups.text(row))
                }
                HStack {
                    Stat("Started", row.id.start > 0 ? row.id.date.formatted(date: .abbreviated, time: .standard) : Display.missing)
                    Stat("Uptime", row.id.start > 0 ? Display.duration(snapshot.date.timeIntervalSince(row.id.date)) : Display.missing)
                }
                if !helpers.isEmpty {
                    Divider()
                    AppList(model: model, mode: .helpers, parent: row.id).frame(height: 146)
                }
                Divider()
                HStack {
                    ForEach(RowAction.available([row], inspector: true), id: \.self) { action in
                        if action == .quit { Spacer(minLength: 0) }
                        Button(label(action), role: action == .force ? .destructive : nil) {
                            ProcessActions.perform(action, rows: [row], model: model)
                        }
                    }
                }.controlSize(.small)
            }
        }
        .padding(22).frame(width: 610)
        .onChange(of: snapshot.date, initial: true) {
            if let live {
                history.append(Point(id: snapshot.date, cpu: live.cpu, memory: live.memory))
                history.removeAll { snapshot.date.timeIntervalSince($0.id) > 60 }
            }
        }
    }

    private func label(_ action: RowAction) -> String {
        switch action {
        case .force: "Force Quit…"
        case .quit: "Quit"
        case .copy: "Copy PID"
        default: action.rawValue
        }
    }

    private func graph(_ name: String, value: String, color: Color, key: KeyPath<Point, Double?>) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(name).foregroundStyle(color).fontWeight(.semibold)
                Spacer()
                Text(value).monospacedDigit()
            }
            Chart(history) { point in
                if let usage = point[keyPath: key] {
                    AreaMark(x: .value("Time", point.id), y: .value(name, usage))
                        .foregroundStyle(color.gradient.opacity(0.13))
                    LineMark(x: .value("Time", point.id), y: .value(name, usage)).foregroundStyle(color)
                }
            }
            .chartXAxis(.hidden).chartYAxis(.hidden)
            .frame(height: 39)
            .overlay { if history.compactMap({ $0[keyPath: key] }).count < 2 { Divider() } }
            .help("Last minute while inspecting this process")
        }
    }
}
