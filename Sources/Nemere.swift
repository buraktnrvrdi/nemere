import AppKit
import SwiftUI

enum Palette {
    static let background = Color(red: 0.024, green: 0.041, blue: 0.061)
    static let panel = Color(red: 0.043, green: 0.075, blue: 0.103)
    static let space = Color(red: 0.016, green: 0.036, blue: 0.059)
    static let outline = Color(red: 0.13, green: 0.25, blue: 0.32)
    static let text = Color(red: 0.89, green: 0.93, blue: 0.98)
    static let muted = Color(red: 0.57, green: 0.70, blue: 0.77)
    static let ice = Color(red: 0.37, green: 0.88, blue: 0.98)
    static let bronze = Color(red: 0.83, green: 0.64, blue: 0.46)
    static let sky = Color(red: 0.54, green: 0.74, blue: 0.96)
    static let amber = Color(red: 0.99, green: 0.76, blue: 0.53)
    static let rose = Color(red: 1, green: 0.49, blue: 0.62)

    static func state(_ state: SessionState) -> Color {
        switch state {
        case .done: sky
        case .running: ice
        case .failed: rose
        case .stopped: amber
        case .queued: muted
        }
    }
}

@main
struct NemereApp: App {
    var body: some Scene {
        WindowGroup("Nemere") { Workspace() }
            .defaultSize(width: 1310, height: 820)
    }
}

private final class WorkspaceSettings: ObservableObject {
    @Published var mode: RunMode = .demo
    @Published var folder: URL?
    @Published var demoFailure = false
    @Published var selected: Agent = .coordinator
    @Published var message: String?
    @Published var filter = StreamFilter.all
    @Published var sheet: WorkspacePanel?

    init(demoFailure: Bool = false) { self.demoFailure = demoFailure }
}

private enum StreamFilter: String, CaseIterable, Identifiable {
    case all = "Tümü", tools = "Araçlar", handoffs = "Devirler", errors = "Hatalar"
    var id: Self { self }

    func includes(_ event: Activity) -> Bool {
        switch self {
        case .all: true
        case .tools: event.kind == .tool || event.kind == .toolResult
        case .handoffs: event.kind == .handoff
        case .errors: event.kind == .failure || (event.kind == .toolResult && event.title == "Araç hatası")
        }
    }
}

@MainActor
struct Workspace: View {
    @StateObject private var workflow: Workflow
    @StateObject private var settings: WorkspaceSettings
    @StateObject private var team = TeamPreferences()
    private let visualClock: Date?

    init(workflow: Workflow? = nil, visualClock: Date? = nil) {
        _workflow = StateObject(wrappedValue: workflow ?? Workflow())
        self.visualClock = visualClock
        _settings = StateObject(wrappedValue: WorkspaceSettings(demoFailure: visualClock != nil))
    }

    private var selected: Session? { workflow.sessions.first { $0.agent == settings.selected } }
    private var cliAvailable: Bool {
        switch settings.mode {
        case .demo: true
        case .live: ClaudeRunner.binary() != nil
        case .codex: CodexRunner.binary() != nil
        }
    }

    private var runBlocker: String? {
        guard !team.specialists.isEmpty else { return "Ajan ekibinden en az bir uzman seç." }
        guard settings.mode != .demo else { return nil }
        if !cliAvailable {
            return settings.mode == .codex
                ? "Codex CLI bulunamadı. Codex CLI’ı kur veya NEMERE_CODEX_PATH ile konumunu belirt."
                : "Claude Code CLI bulunamadı. Claude Code’u kur veya NEMERE_CLAUDE_PATH ile konumunu belirt."
        }
        return settings.folder == nil ? "Ajanları başlatmak için bir proje klasörü seç." : nil
    }

    var body: some View {
        VStack(spacing: 9) {
            header
            if let blocker = runBlocker {
                Label(blocker, systemImage: "info.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
            }
            TimelineView(.periodic(from: .now, by: 0.2)) { timeline in
                counters(visualClock ?? timeline.date)
            }
            HStack(spacing: 9) {
                sessionPanel.frame(width: 206)
                OrbitMap(sessions: workflow.sessions, activity: workflow.activity, began: workflow.began,
                         nowOverride: visualClock, selected: $settings.selected)
                inspector.frame(width: 258)
            }
            .frame(minHeight: 330, maxHeight: .infinity)
            streamPanel.frame(height: 182)
        }
        .padding(14)
        .frame(minWidth: 1040, minHeight: 690)
        .background(Palette.background)
        .foregroundStyle(Palette.text)
        .preferredColorScheme(.dark)
        .sheet(item: $settings.sheet) { panel in
            WorkspacePanels(panel: panel, agent: settings.selected, project: settings.folder, workflow: workflow, team: team)
        }
        .alert("Nemere", isPresented: Binding(get: { settings.message != nil }, set: { if !$0 { settings.message = nil } })) {
            Button("Tamam", role: .cancel) { settings.message = nil }
        } message: { Text(settings.message ?? "") }
    }

    private var header: some View {
        HStack(spacing: 12) {
            NemereMark(size: 40)
            Text("NEMERE")
                .font(.system(size: 19, weight: .semibold, design: .monospaced))
                .tracking(3.2)
            Spacer()
            Button { settings.sheet = .team } label: { Label("Ajan ekibi", systemImage: "person.2") }
            Button { settings.sheet = .usage } label: { Label("Kullanım", systemImage: "chart.bar.xaxis") }
            Button { settings.sheet = .approvals } label: {
                Label(workflow.approvals.isEmpty ? "Onaylar" : "Onaylar · \(workflow.approvals.count)", systemImage: "checkmark.shield")
                    .foregroundStyle(workflow.approvals.isEmpty ? Palette.text : Palette.amber)
            }
            if settings.mode == .demo {
                Button {
                    settings.demoFailure.toggle()
                } label: {
                    Label("Test ajanı hatası", systemImage: settings.demoFailure ? "checkmark.square.fill" : "square")
                        .font(.system(size: 11))
                        .foregroundStyle(settings.demoFailure ? Palette.rose : Palette.muted)
                }
                .buttonStyle(.plain).disabled(workflow.busy)
                .accessibilityAddTraits(settings.demoFailure ? .isSelected : [])
            } else {
                Button(action: selectFolder) {
                    Label(settings.folder?.lastPathComponent ?? "Klasör seç", systemImage: "folder")
                        .lineLimit(1)
                }.buttonStyle(.bordered).disabled(workflow.busy)
            }
            Picker("Sağlayıcı", selection: $settings.mode) {
                ForEach(RunMode.allCases) { mode in Text(mode.title).tag(mode) }
            }
            .labelsHidden().frame(width: 135).disabled(workflow.busy)
            if workflow.busy {
                action("Durdur", icon: "stop.fill", tint: Palette.rose) { workflow.cancel() }
            } else {
                action("Ajanları başlat", icon: "play.fill", tint: Palette.ice) {
                    settings.selected = .coordinator
                    settings.filter = .all
                    workflow.start(mode: settings.mode, folder: settings.folder, demoFailure: settings.demoFailure,
                                   specialists: team.specialists, allowEdits: team.allowEdits)
                }
                .disabled(runBlocker != nil)
                .help(runBlocker ?? "Dört ajanlı incelemeyi başlat")
            }
            Button(action: exportRun) {
                Image(systemName: "square.and.arrow.up").frame(width: 24, height: 24)
            }
            .buttonStyle(.bordered)
            .disabled(workflow.began == nil || workflow.busy)
            .help("Çalıştırmayı JSON olarak dışa aktar")
            .accessibilityLabel("Çalıştırmayı dışa aktar")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background { FrostedHeader().allowsHitTesting(false).accessibilityHidden(true) }
        .clipShape(FacetedFrame())
        .overlay {
            FacetedFrame().stroke(Palette.outline.opacity(0.85), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private func action(_ title: String, icon: String, tint: Color, onClick: @escaping () -> Void) -> some View {
        Button(action: onClick) {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 11).padding(.vertical, 8)
        }
        .buttonStyle(CommandButton(tint: tint))
    }

    private func counters(_ date: Date) -> some View {
        let finished = workflow.sessions.filter { $0.state == .done }.count
        let active = workflow.sessions.filter { $0.state == .running }.count
        let tools = workflow.sessions.reduce(0) { $0 + $1.tools }
        let usage = workflow.sessions.compactMap(\.usage)
        let elapsed = workflow.began.map { (workflow.ended ?? date).timeIntervalSince($0) }
        return HStack(spacing: 0) {
            counter("Aktif ajan", "\(active)", Palette.ice)
            counter("Tamamlanan", "\(finished) / \(workflow.sessions.count)", Palette.sky)
            counter("Araç çağrısı", "\(tools)", Palette.bronze)
            counter("Token", usage.isEmpty ? "—" : usage.reduce(0, { $0 + $1.total }).formatted(), Palette.sky)
            counter("Süre", elapsed.map(Self.duration) ?? "—", Palette.text)
        }
        .padding(.vertical, 9)
        .panel()
    }

    private func counter(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundStyle(Palette.muted)
            Text(value).font(.system(size: 19, weight: .semibold, design: .monospaced)).foregroundStyle(color)
        }
        .padding(.horizontal, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sessionPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            PaneLabel(title: "Ajan oturumları", symbol: "square.stack", tint: Palette.sky).padding(.bottom, 5)
            if visualClock == nil {
                ScrollView { sessionList }
            } else { sessionList }
            Spacer(minLength: 0)
        }
        .padding(11)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .panel()
    }

    private var sessionList: some View {
        VStack(spacing: 8) {
            ForEach(workflow.sessions) { session in
                Button { settings.selected = session.agent } label: {
                    sessionCard(session)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(settings.selected == session.agent ? .isSelected : [])
            }
        }
    }

    private func sessionCard(_ session: Session) -> some View {
        let tint = Palette.state(session.state)
        let selected = settings.selected == session.agent
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: session.agent.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
                Text(session.agent.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Circle().fill(tint).frame(width: 6, height: 6)
            }
            HStack {
                Text(session.state.title).foregroundStyle(tint)
                Spacer(minLength: 0)
                Text("\(session.tools) araç").foregroundStyle(Palette.muted)
            }
            .font(.system(size: 10, weight: .medium, design: .monospaced))
        }
        .padding(9)
        .background(selected ? tint.opacity(0.095) : Palette.space.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? tint.opacity(0.68) : Palette.outline, lineWidth: 1) }
        .contentShape(Rectangle())
    }

    private var inspector: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                PaneLabel(title: "Oturum ayrıntısı", symbol: "rectangle.and.text.magnifyingglass", tint: Palette.bronze)
                Text(selected?.agent.title ?? "").font(.system(size: 15, weight: .semibold))
                Text(selected?.agent.task ?? "").font(.system(size: 11)).foregroundStyle(Palette.muted)
                Button {
                    team.draft = ""
                    settings.sheet = .chat
                } label: { Label("Oturum sohbeti", systemImage: "bubble.left.and.bubble.right") }
                .font(.system(size: 11))
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
            Rectangle().fill(Palette.outline).frame(height: 1)
            Group {
                if visualClock == nil { ScrollView { reportContent } }
                else { reportContent }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            Rectangle().fill(Palette.outline).frame(height: 1)
            filePanel
        }.panel()
    }

    private var reportContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            let report = selected?.report ?? ""
            Text(report.isEmpty ? "Rapor hazır olduğunda burada görünecek." : report)
                .foregroundStyle(report.isEmpty ? Palette.muted : Palette.text)
                .font(.system(size: 12)).textSelection(.enabled)
            if let id = selected?.providerSession {
                Text(id).font(.system(size: 9, design: .monospaced)).foregroundStyle(Palette.muted)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }

    private var filePanel: some View {
        let reads = workflow.activity.filter { $0.kind == .tool && !$0.detail.isEmpty && Station.classify($0.title) == .files }
        let grouped = Dictionary(grouping: reads, by: \.detail).map { (path: $0.key, count: $0.value.count) }
        let files = grouped.sorted { left, right in
            left.count == right.count ? left.path < right.path : left.count > right.count
        }
        let maxCount = files.first?.count ?? 1
        return VStack(alignment: .leading, spacing: 7) {
            PaneLabel(title: "Dosya etkinliği", symbol: "waveform.path", tint: Palette.ice)
            if files.isEmpty {
                Text("Dosya aracı çağrısı bekleniyor.").font(.system(size: 11)).foregroundStyle(Palette.muted)
            } else {
                ForEach(Array(files.prefix(3)), id: \.path) { file in
                    HStack(spacing: 6) {
                        Text((file.path as NSString).lastPathComponent)
                            .lineLimit(1).foregroundStyle(Palette.text).help(file.path)
                        Spacer(minLength: 4)
                        Capsule().fill(Palette.ice.opacity(0.75))
                            .frame(width: 45 * CGFloat(file.count) / CGFloat(maxCount), height: 3)
                        Text("\(file.count)").foregroundStyle(Palette.muted)
                    }
                    .font(.system(size: 10, design: .monospaced))
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .topLeading).padding(12)
    }

    private var streamPanel: some View {
        let events = workflow.activity.filter(settings.filter.includes)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                PaneLabel(title: "Olay akışı", symbol: "waveform", tint: Palette.bronze)
                Spacer()
                HStack(spacing: 4) {
                    ForEach(StreamFilter.allCases) { filter in
                        let chosen = settings.filter == filter
                        Button { settings.filter = filter } label: {
                            Text(filter.rawValue)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .foregroundStyle(chosen ? Palette.bronze : Palette.muted)
                                .background(chosen ? Palette.bronze.opacity(0.13) : Color.clear, in: Capsule())
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
                .accessibilityLabel("Olay filtresi")
                Text("\(events.count) olay").font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
            }
            .padding(9)
            Rectangle().fill(Palette.outline).frame(height: 1)
            if visualClock == nil {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 1) {
                            if events.isEmpty {
                                Text("Bu görünümde henüz olay yok.").font(.system(size: 11)).foregroundStyle(Palette.muted).padding(10)
                            }
                            ForEach(events) { event in
                                eventRow(event).id(event.id)
                            }
                        }
                    }
                    .onChange(of: events.last?.id) { _, id in
                        if let id { proxy.scrollTo(id, anchor: .bottom) }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(events.suffix(6))) { event in eventRow(event) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .panel()
    }

    private func eventRow(_ event: Activity) -> some View {
        let elapsed = event.date.timeIntervalSince(workflow.began ?? event.date)
        let tint: Color = event.kind == .handoff ? Palette.bronze : event.kind == .failure ? Palette.rose : Palette.ice
        return HStack(spacing: 8) {
            Text(Self.duration(elapsed)).foregroundStyle(Palette.muted).frame(width: 59, alignment: .leading)
            Image(systemName: event.kind.symbol).foregroundStyle(tint).frame(width: 16)
            Text(event.agent?.shortName ?? "SİSTEM").foregroundStyle(tint).frame(width: 62, alignment: .leading)
            Text(event.title).foregroundStyle(Palette.text).lineLimit(1).layoutPriority(1)
            Text(event.detail).foregroundStyle(Palette.muted).lineLimit(1).help(event.detail)
            Spacer(minLength: 0)
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .padding(.horizontal, 11).padding(.vertical, 5)
        .background(event.kind == .handoff ? Palette.bronze.opacity(0.09) : Color.clear)
    }

    private func selectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = settings.folder
        if panel.runModal() == .OK { settings.folder = panel.url }
    }

    private func exportRun() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "nemere-run.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try workflow.export().write(to: url, options: .atomic) }
        catch { settings.message = error.localizedDescription }
    }

    private static func duration(_ seconds: TimeInterval) -> String {
        String(format: "%.1f sn", max(seconds, 0))
    }
}

struct PaneLabel: View {
    let title: String
    let symbol: String
    let tint: Color

    var body: some View {
        Label(title, systemImage: symbol)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .tracking(0.35)
            .foregroundStyle(tint)
    }
}

private struct CommandButton: ButtonStyle {
    let tint: Color
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Palette.space.opacity(enabled ? 1 : 0.65))
            .background(tint.opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.38), in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct FrostedHeader: View {
    var body: some View {
        Canvas { context, size in
            let bounds = Path(CGRect(origin: .zero, size: size))
            let midnight = Color(red: 0.044, green: 0.071, blue: 0.119)
            let navy = Color(red: 0.073, green: 0.105, blue: 0.163)
            let frost = Color(red: 0.53, green: 0.63, blue: 0.75)
            context.fill(bounds, with: .linearGradient(
                Gradient(colors: [navy, midnight, Palette.space]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: size.width, y: size.height)
            ))

            // A fixed set of facets keeps the texture still and the controls readable.
            func point(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: size.width * x, y: size.height * y)
            }
            func facet(_ corners: [CGPoint], opacity: Double) {
                let path = Path { path in
                    path.addLines(corners)
                    path.closeSubpath()
                }
                context.fill(path, with: .color(frost.opacity(opacity)))
            }
            facet([point(0, 0), point(0.17, 0), point(0.24, 0.49), point(0.05, 0.76)], opacity: 0.11)
            facet([point(0, 0), point(0.05, 0.76), point(0.11, 1), point(0, 1)], opacity: 0.065)
            facet([point(0.17, 0), point(0.36, 0), point(0.24, 0.49)], opacity: 0.061)
            facet([point(0.05, 0.76), point(0.24, 0.49), point(0.31, 1), point(0.11, 1)], opacity: 0.046)
            facet([point(0.24, 0.49), point(0.36, 0), point(0.49, 1), point(0.31, 1)], opacity: 0.033)
            facet([point(0.36, 0), point(0.52, 0.18), point(0.49, 1)], opacity: 0.031)

            let seams = Path { path in
                path.addLines([point(0.02, 0), point(0.05, 0.76), point(0.11, 1)])
                path.move(to: point(0.05, 0.76))
                path.addLine(to: point(0.24, 0.49))
                path.addLine(to: point(0.36, 0))
                path.addLine(to: point(0.52, 0.18))
                path.move(to: point(0.17, 0))
                path.addLine(to: point(0.24, 0.49))
                path.addLine(to: point(0.31, 1))
            }
            context.stroke(seams, with: .linearGradient(
                Gradient(colors: [frost.opacity(0.27), frost.opacity(0.025)]),
                startPoint: .zero,
                endPoint: point(0.54, 0.8)
            ), lineWidth: 0.75)
        }
    }
}

struct NemereMark: View {
    let size: CGFloat

    private static let image: NSImage? = {
        guard let url = Bundle.main.url(forResource: "nemere-mark", withExtension: "png") else { return nil }
        return NSImage(contentsOf: url)
    }()

    var body: some View {
        Group {
            if let image = Self.image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
            } else {
                Text("N").font(.system(size: size * 0.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(Palette.ice)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct FacetedFrame: Shape {
    func path(in rect: CGRect) -> Path {
        let cut = min(8, min(rect.width, rect.height) / 3)
        return Path { path in
            path.move(to: CGPoint(x: rect.minX + cut, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cut))
            path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + cut))
            path.closeSubpath()
        }
    }
}

extension View {
    func panel() -> some View {
        background(Palette.panel, in: FacetedFrame())
            .clipShape(FacetedFrame())
            .overlay {
                FacetedFrame().stroke(
                    LinearGradient(colors: [Palette.outline.opacity(0.8), Palette.outline, Palette.bronze.opacity(0.32)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1
                ).allowsHitTesting(false)
            }
    }
}
