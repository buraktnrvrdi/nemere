import SwiftUI

enum Station: String, CaseIterable {
    case files = "Dosyalar"
    case search = "Arama"
    case terminal = "Terminal"
    case network = "Bağlantılar"

    static func classify(_ tool: String) -> Self {
        switch tool.lowercased() {
        case "read", "write", "edit": .files
        case "glob", "grep", "search": .search
        case "terminal", "bash", "shell": .terminal
        default: .network
        }
    }

    var icon: String {
        switch self {
        case .files: "doc.on.doc"
        case .search: "magnifyingglass"
        case .terminal: "terminal"
        case .network: "point.3.connected.trianglepath.dotted"
        }
    }

    var color: Color {
        switch self {
        case .files: Palette.ice
        case .search: Palette.bronze
        case .terminal: Palette.amber
        case .network: Palette.sky
        }
    }
}

private struct OrbitGeometry {
    let size: CGSize
    let rotation: Double
    let zoom: Double

    var center: CGPoint { CGPoint(x: size.width / 2, y: size.height * 0.52) }

    func point(radius: Double, phase: Double, altitude: Double = 0) -> CGPoint {
        let t = phase + rotation
        let baseline = min(size.width * 0.42, size.height * 0.88) * zoom
        let depth = sin(t) * radius
        let perspective = 1 + depth * 0.17
        return CGPoint(
            x: center.x + cos(t) * radius * baseline * perspective,
            y: center.y + (depth * 0.53 - altitude) * baseline * perspective
        )
    }

    func orbit(_ radius: Double) -> Path {
        Path { path in
            for sample in 0...100 {
                let point = point(radius: radius, phase: Double(sample) * .pi / 50)
                if sample == 0 { path.move(to: point) }
                else { path.addLine(to: point) }
            }
            path.closeSubpath()
        }
    }
}

struct OrbitMap: View {
    let sessions: [Session]
    let activity: [Activity]
    let began: Date?
    let nowOverride: Date?
    @Binding var selected: Agent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var camera = OrbitCamera()

    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion || nowOverride != nil)) { clock in
                scene(size: proxy.size, now: nowOverride ?? clock.date)
            }
        }
        .background(Palette.space)
        .overlay(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 4) {
                PaneLabel(title: "Canlı harita", symbol: "scope", tint: Palette.ice)
                Text("Sürükle · döndür  /  Düğüme tıkla · incele")
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(Palette.muted)
            }.padding(14).allowsHitTesting(false)
        }
        .overlay(alignment: .bottomTrailing) { controls.padding(12) }
        .overlay(alignment: .bottomLeading) {
            HStack(spacing: 11) {
                legend(Palette.ice, "Çalışıyor")
                legend(Palette.bronze, "Devir")
                legend(Palette.rose, "Hata")
            }.padding(13)
        }
        .panel()
    }

    private func scene(size: CGSize, now: Date) -> some View {
        let map = OrbitGeometry(size: size, rotation: camera.rotation + camera.drag, zoom: camera.zoom)
        let elapsed = max(0, now.timeIntervalSince(began ?? now))
        let positions = Dictionary(uniqueKeysWithValues: sessions.enumerated().map { index, session in
            let radius = session.agent == .coordinator ? 0.24 : 0.50 + Double(index) * 0.13
            let end = session.ended.flatMap { date in began.map { date.timeIntervalSince($0) } } ?? elapsed
            let spin = session.state == .queued || reduceMotion ? 0 : max(0, end) * (index.isMultiple(of: 2) ? 0.22 : -0.25)
            let phase = [-2.55, -0.30, 1.52, -1.43][index] + spin
            return (session.agent, map.point(radius: radius, phase: phase, altitude: index == 3 ? 0.09 : 0.05))
        })
        let stations = Dictionary(uniqueKeysWithValues: Station.allCases.enumerated().map { index, station in
            let phase = [-2.70, -0.52, 0.43, 2.55][index]
            return (station, map.point(radius: 1.02, phase: phase))
        })

        return ZStack {
            Canvas { context, extent in
                drawBackground(context, size: extent, map: map, elapsed: reduceMotion ? 0 : elapsed)
                for radius in [0.25, 0.5, 0.63, 0.76, 1.02] {
                    context.stroke(map.orbit(radius), with: .color(Palette.sky.opacity(radius == 1.02 ? 0.29 : 0.20)),
                                   style: StrokeStyle(lineWidth: 1, dash: radius == 1.02 ? [5, 6] : []))
                }
                for station in stations.values {
                    context.stroke(Path { path in path.move(to: map.center); path.addLine(to: station) },
                                   with: .color(Palette.sky.opacity(0.15)), style: StrokeStyle(lineWidth: 1, dash: [3, 7]))
                }
                drawSignals(context, now: now, positions: positions, stations: stations, center: map.center)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture().onChanged { camera.drag = $0.translation.width / 122 }
                .onEnded { _ in camera.rotation += camera.drag; camera.drag = 0 })
            .accessibilityHidden(true)

            VStack(spacing: 1) {
                NemereMark(size: 38)
                Text("NEMERE").font(.system(size: 7, weight: .semibold, design: .monospaced)).tracking(1.3)
            }
            .frame(width: 58, height: 58)
            .foregroundStyle(Palette.sky)
            .background(Palette.space, in: FacetedFrame())
            .overlay { FacetedFrame().stroke(Palette.bronze.opacity(0.65), lineWidth: 1) }
            .shadow(color: Palette.ice.opacity(0.4), radius: 20)
            .position(map.center)
            .allowsHitTesting(false)

            ForEach(Station.allCases, id: \.self) { station in
                if let location = stations[station] {
                    VStack(spacing: 3) {
                        Image(systemName: station.icon).font(.system(size: 11, weight: .semibold))
                            .frame(width: 27, height: 27)
                            .background(Palette.space, in: RoundedRectangle(cornerRadius: 7))
                            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(station.color.opacity(0.63)) }
                        Text(station.rawValue).font(.system(size: 9, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(station.color.opacity(0.85))
                    .position(location)
                    .allowsHitTesting(false)
                }
            }
            ForEach(sessions) { session in
                if let location = positions[session.agent] { node(session).position(location) }
            }
        }
        .clipped()
    }

    private func drawBackground(_ context: GraphicsContext, size: CGSize, map: OrbitGeometry, elapsed: Double) {
        let bounds = CGRect(origin: .zero, size: size)
        context.fill(Path(bounds), with: .radialGradient(
            Gradient(colors: [Color(red: 0.047, green: 0.133, blue: 0.192), Palette.space]),
            center: map.center, startRadius: 5, endRadius: size.width * 0.72
        ))
        for index in 0..<125 {
            let x = Double((index * 733 + 41) % 991) / 991 * size.width
            let y = Double((index * 467 + 11) % 977) / 977 * size.height
            let radius = index.isMultiple(of: 9) ? 1.25 : 0.55
            let opacity = index.isMultiple(of: 9) ? 0.35 + sin(elapsed + Double(index)) * 0.11 : 0.22
            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: radius * 2, height: radius * 2)),
                         with: .color(Palette.sky.opacity(opacity)))
        }
        var facets = Path()
        for offset in stride(from: -size.height, through: size.width, by: 54) {
            facets.move(to: CGPoint(x: offset, y: 0))
            facets.addLine(to: CGPoint(x: offset + size.height * 0.55, y: size.height))
        }
        context.stroke(facets, with: .color(Palette.ice.opacity(0.045)), lineWidth: 1)
        var guides = Path()
        guides.move(to: CGPoint(x: map.center.x, y: 45))
        guides.addLine(to: CGPoint(x: map.center.x, y: size.height - 42))
        guides.move(to: CGPoint(x: 22, y: map.center.y))
        guides.addLine(to: CGPoint(x: size.width - 22, y: map.center.y))
        context.stroke(guides, with: .color(Palette.sky.opacity(0.12)), style: StrokeStyle(lineWidth: 1, dash: [1, 5]))
    }

    private func drawSignals(
        _ context: GraphicsContext, now: Date, positions: [Agent: CGPoint],
        stations: [Station: CGPoint], center: CGPoint
    ) {
        for event in activity.suffix(30) {
            let age = now.timeIntervalSince(event.date)
            guard age >= 0, age < 1.55 else { continue }
            if event.kind == .tool, let actor = event.agent, let source = positions[actor] {
                let station = Station.classify(event.title)
                if let target = stations[station] {
                    drawPulse(context, source: source, target: target, color: station.color, age: age)
                }
            } else if event.kind == .handoff {
                let target = positions[.coordinator] ?? center
                for agent in Agent.specialists {
                    if let source = positions[agent], sessions.contains(where: { $0.agent == agent && $0.state == .done }) {
                        drawPulse(context, source: source, target: target, color: Palette.bronze, age: age)
                    }
                }
            }
        }
    }

    private func drawPulse(_ context: GraphicsContext, source: CGPoint, target: CGPoint, color: Color, age: Double) {
        let bend = CGPoint(x: (source.x + target.x) / 2, y: min(source.y, target.y) - 44)
        let path = Path { path in path.move(to: source); path.addQuadCurve(to: target, control: bend) }
        context.stroke(path, with: .color(color.opacity(max(0, 1 - age / 1.55) * 0.8)),
                       style: StrokeStyle(lineWidth: 1.3, dash: [5, 4]))
        guard !reduceMotion else { return }
        let t = min(1, age * 1.35)
        let inverse = 1 - t
        let x = inverse * inverse * source.x + 2 * inverse * t * bend.x + t * t * target.x
        let y = inverse * inverse * source.y + 2 * inverse * t * bend.y + t * t * target.y
        context.fill(Path(ellipseIn: CGRect(x: x - 3, y: y - 3, width: 6, height: 6)), with: .color(color))
    }

    private func node(_ session: Session) -> some View {
        let tint = Palette.state(session.state)
        let emphasized = session.agent == selected
        return Button {
            selected = session.agent
        } label: {
            HStack(spacing: 6) {
                Image(systemName: session.agent.symbol).font(.system(size: 11, weight: .semibold))
                Text(session.agent.shortName).font(.system(size: 10, weight: .semibold, design: .monospaced))
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .foregroundStyle(emphasized ? Palette.text : tint)
            .background(Palette.space.opacity(0.95), in: Capsule())
            .overlay { Capsule().strokeBorder(tint.opacity(emphasized ? 1 : 0.58), lineWidth: emphasized ? 1.5 : 1) }
            .shadow(color: tint.opacity(session.state == .running || emphasized ? 0.55 : 0), radius: 12)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(session.agent.title), \(session.state.title)")
        .accessibilityAddTraits(emphasized ? .isSelected : [])
    }

    private func legend(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(label).font(.system(size: 9, design: .monospaced)).foregroundStyle(Palette.muted)
        }
    }

    private var controls: some View {
        HStack(spacing: 5) {
            control("minus", "Uzaklaştır") { camera.zoom = max(0.7, camera.zoom - 0.12) }
            control("plus", "Yakınlaştır") { camera.zoom = min(1.6, camera.zoom + 0.12) }
            control("arrow.counterclockwise", "Haritayı sıfırla") { camera.rotation = 0; camera.zoom = 1 }
        }
    }

    private func control(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold)).frame(width: 25, height: 25)
                .foregroundStyle(Palette.text).background(Palette.panel, in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
    }
}

private final class OrbitCamera: ObservableObject {
    @Published var rotation = 0.0
    @Published var drag = 0.0
    @Published var zoom = 1.0
}

extension Agent {
    var shortName: String {
        switch self {
        case .code: "KOD"
        case .tests: "TEST"
        case .docs: "BELGE"
        case .coordinator: "KARAR"
        }
    }
}
