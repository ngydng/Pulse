import SwiftUI

extension View {
    func panel() -> some View {
        padding(18)
            .background(.background, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.075), lineWidth: 1))
            .shadow(color: .black.opacity(0.025), radius: 4, y: 2)
    }
}

struct Dashboard: View {
    let monitor: Monitor
    @State var processes = ProcessModel()
    let showSettings: () -> Void
    @Environment(\.colorScheme) private var scheme
    @AppStorage("minutes") private var minutes = 1

    var body: some View {
        let reading = monitor.current
        let samples = monitor.history.recent(minutes: minutes)
        let span = monitor.history.duration(minutes: minutes)
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                if let resource = processes.resource {
                    Button { navigate(nil) } label: { Label("Back", systemImage: "chevron.left") }
                        .buttonStyle(.plain).help("Back to overview")
                    Divider().frame(height: 17).padding(.horizontal, 3)
                    Image(systemName: resource.symbol).font(.title2).foregroundStyle(resource.color)
                    Text(resource.rawValue).font(.system(size: 19, weight: .bold))
                } else {
                    Image(systemName: "waveform.path.ecg").font(.system(size: 23, weight: .semibold)).foregroundStyle(.blue)
                    Text("Pulse").font(.system(size: 21, weight: .bold))
                }
                Divider().frame(height: 17).padding(.horizontal, 3)
                Text(SystemReader.chip).foregroundStyle(.secondary)
                Spacer()
                Picker("History", selection: $minutes) {
                    ForEach([1, 5, 15, 60], id: \.self) { Text("\($0)m").tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 212)
                .help("Show up to \(minutes) min of history from this session")
                Button(action: showSettings) { Image(systemName: "gearshape").font(.system(size: 16, weight: .medium)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("Pulse settings")
            }
            .padding(.leading, 66).frame(height: 50)

            if let resource = processes.resource {
                ResourceDetails(resource: resource, reading: reading, samples: samples, span: span, model: processes)
                    .transition(.opacity)
            } else {
                HStack(spacing: 14) {
                    ForEach(Resource.allCases) { resource in
                        Button { navigate(resource) } label: {
                            Trend(resource: resource, samples: samples, reading: reading, duration: span)
                        }
                        .buttonStyle(CardButton(tint: resource.color))
                        .help("View \(resource.rawValue) details")
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 232)
                GeometryReader { proxy in
                    HStack(spacing: 14) {
                        AppList(model: processes, mode: .overview).panel()
                        Hardware(reading: reading).frame(width: (proxy.size.width - 28) / 3)
                    }
                }
            }
        }
        .task(id: processes.revision) { await processes.sample() }
        .sheet(isPresented: Binding(get: { !processes.inspectors.isEmpty }, set: { if !$0 { processes.inspectors.removeAll() } })) {
            if let row = processes.inspectors.last {
                Inspector(model: processes, target: row).id(row.id)
            }
        }
        .onDisappear { monitor.detail = nil }
        .padding(.horizontal, 20).padding(.bottom, 20)
        .frame(minWidth: 878, minHeight: 654)
        .background(scheme == .dark ? Color(white: 0.105) : Color(red: 0.957, green: 0.963, blue: 0.974))
        .ignoresSafeArea(.container, edges: .top)
    }

    private func navigate(_ resource: Resource?) {
        monitor.detail = resource
        withAnimation(.easeOut(duration: 0.16)) {
            processes.resource = resource
            processes.refresh()
        }
    }
}

private struct CardButton: ButtonStyle {
    let tint: Color
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(tint.opacity(hovered ? 0.42 : 0)))
            .scaleEffect(configuration.isPressed ? 0.992 : 1)
            .onHover { hovered = $0 }
            .animation(.easeOut(duration: 0.13), value: hovered)
    }
}
