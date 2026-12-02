import AppKit
import SwiftUI

enum WorkspacePanel: String, Identifiable {
    case team = "Ajan ekibi", chat = "Oturum sohbeti", usage = "Kullanım", approvals = "Onaylar"
    var id: Self { self }
}

@MainActor
final class TeamPreferences: ObservableObject {
    @Published var profiles: [AgentProfile] {
        didSet { save(profiles, key: "nemere.profiles") }
    }
    @Published var disabledBuiltins: Set<String> {
        didSet { save(disabledBuiltins, key: "nemere.disabledBuiltins") }
    }
    @Published var rates: TokenRates {
        didSet { save(rates, key: "nemere.tokenRates") }
    }
    @Published var allowEdits = false
    @Published var newName = ""
    @Published var newPrompt = ""
    @Published var editing: UUID?
    @Published var draft = ""
    @Published var notice = ""

    init() {
        profiles = Self.load([AgentProfile].self, key: "nemere.profiles") ?? []
        disabledBuiltins = Self.load(Set<String>.self, key: "nemere.disabledBuiltins") ?? []
        rates = Self.load(TokenRates.self, key: "nemere.tokenRates") ?? TokenRates()
    }

    var specialists: [Agent] {
        Agent.specialists.filter { !disabledBuiltins.contains($0.rawValue) }
            + profiles.filter(\.enabled).map(Agent.custom)
    }

    func saveAgent() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = newPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !prompt.isEmpty else { return }
        if let editing, let index = profiles.firstIndex(where: { $0.id == editing }) {
            profiles[index].name = String(name.prefix(80))
            profiles[index].instruction = String(prompt.prefix(24_000))
        } else {
            profiles.append(AgentProfile(name: String(name.prefix(80)), instruction: String(prompt.prefix(24_000))))
        }
        clearEditor()
    }

    func edit(_ profile: AgentProfile) {
        editing = profile.id
        newName = profile.name
        newPrompt = profile.instruction
    }

    func clearEditor() { editing = nil; newName = ""; newPrompt = "" }

    func importFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.message = "Codex .toml veya Claude Code .md ajan dosyalarını seç."
        guard panel.runModal() == .OK else { return }
        ingest(panel.urls)
    }

    func discover(_ mode: RunMode, project: URL?) {
        let base = mode == .codex ? ".codex/agents" : ".claude/agents"
        let suffix = mode == .codex ? "toml" : "md"
        let roots = [project, FileManager.default.homeDirectoryForCurrentUser].compactMap { $0 }
        let candidates = roots.flatMap { root in
            let file = root.appendingPathComponent(base)
            return (try? FileManager.default.contentsOfDirectory(at: file, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])) ?? []
        }.filter { $0.pathExtension.lowercased() == suffix }
        if candidates.isEmpty { notice = "\(mode.title) için proje veya kullanıcı dizininde ajan bulunamadı." }
        else { ingest(candidates, enable: false) }
    }

    private func ingest(_ urls: [URL], enable: Bool = true) {
        var added = 0
        var skipped = 0
        for url in urls {
            do {
                var profile = try AgentProfile.importing(url)
                guard !profiles.contains(where: { $0.name == profile.name && $0.instruction == profile.instruction && $0.source == profile.source }) else { continue }
                profile.enabled = enable
                profiles.append(profile)
                added += 1
            } catch { skipped += 1 }
        }
        notice = "\(added) ajan eklendi." + (skipped > 0 ? " \(skipped) dosya okunamadı veya desteklenmiyor." : "")
    }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    private func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) { UserDefaults.standard.set(data, forKey: key) }
    }
}

struct WorkspacePanels: View {
    let panel: WorkspacePanel
    let agent: Agent
    let project: URL?
    @ObservedObject var workflow: Workflow
    @ObservedObject var team: TeamPreferences
    @Environment(\.dismiss) private var dismiss

    private var session: Session? { workflow.sessions.first { $0.agent == agent } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(panel.rawValue).font(.title2.weight(.semibold))
                Spacer()
                Button("Kapat") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Divider()
            switch panel {
            case .team: teamPanel
            case .chat: chatPanel
            case .usage: usagePanel
            case .approvals: approvalsPanel
            }
        }
        .padding(20)
        .frame(width: 660, height: 540)
        .foregroundStyle(Palette.text)
        .background(Palette.background)
        .preferredColorScheme(.dark)
    }

    private var teamPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                HStack {
                    Button("Dosyadan içe aktar") { team.importFiles() }
                    Button("Codex ajanlarını bul") { team.discover(.codex, project: project) }
                    Button("Claude ajanlarını bul") { team.discover(.live, project: project) }
                }
                if !team.notice.isEmpty { Text(team.notice).font(.caption).foregroundStyle(Palette.ice) }
                Text("İçe aktarma ajan adını ve görev talimatını alır. Bulunan ajanları ekip listesinde etkinleştirebilirsin.")
                    .font(.caption).foregroundStyle(Palette.muted)
                ForEach(Agent.specialists, id: \.rawValue) { agent in
                    Toggle(agent.title, isOn: Binding(get: { !team.disabledBuiltins.contains(agent.rawValue) }, set: {
                        if $0 { team.disabledBuiltins.remove(agent.rawValue) }
                        else { team.disabledBuiltins.insert(agent.rawValue) }
                    }))
                }
                ForEach($team.profiles) { $profile in
                    HStack {
                        Toggle(profile.name, isOn: $profile.enabled)
                        Text(profile.source).foregroundStyle(Palette.muted).font(.caption)
                        Spacer()
                        Button("Düzenle") { team.edit(profile) }
                    }
                }
                Divider()
                Text(team.editing == nil ? "Yeni ajan" : "Ajanı düzenle").font(.headline)
                TextField("Ajan adı", text: $team.newName)
                Text("Görev talimatı").font(.caption)
                TextEditor(text: $team.newPrompt).font(.body).frame(minHeight: 78)
                    .overlay { RoundedRectangle(cornerRadius: 5).stroke(Palette.outline) }
                    .accessibilityLabel("Görev talimatı")
                HStack {
                    Button(team.editing == nil ? "Ekibe ekle" : "Kaydet") { team.saveAgent() }
                        .buttonStyle(.borderedProminent)
                        .disabled(team.newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                  || team.newPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if team.editing != nil { Button("Vazgeç") { team.clearEditor() } }
                }
                Toggle("Claude Code için dosya düzenleme onaylarını aç", isOn: $team.allowEdits)
                    .help("Etkinse Claude uzmanı dosya değişikliği önerebilir. Değişiklik için onay gerekir.")
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var chatPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(agent.title).font(.headline)
            if workflow.runMode == .demo || session?.providerSession == nil {
                Text("Sohbet, sağlayıcı oturumu hazır olduğunda kullanılabilir.").foregroundStyle(Palette.muted)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(session?.messages ?? []) { message in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(message.fromUser ? "Sen" : agent.title).font(.caption.weight(.semibold))
                                    .foregroundStyle(message.fromUser ? Palette.ice : Palette.bronze)
                                Text(message.text).textSelection(.enabled)
                            }.id(message.id)
                        }
                        if let streaming = session?.streaming, !streaming.isEmpty {
                            Text(streaming).foregroundStyle(Palette.muted).textSelection(.enabled)
                        }
                        Color.clear.frame(height: 1).id("chat-end")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: session?.messages.count) { _, _ in proxy.scrollTo("chat-end", anchor: .bottom) }
                .onChange(of: session?.streaming.count) { _, _ in proxy.scrollTo("chat-end", anchor: .bottom) }
            }
            if workflow.runMode == .live && session?.state == .running {
                Text("Claude Code mesajı mevcut turdan sonra aynı oturumda işler.").font(.caption).foregroundStyle(Palette.muted)
            }
            HStack {
                TextField("Oturuma mesaj gönder", text: $team.draft).onSubmit(send)
                Button("Gönder", action: send)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSend)
            }
        }
    }

    private var canSend: Bool {
        workflow.runMode != .demo && session?.providerSession != nil && !workflow.chatAgents.contains(agent)
            && !team.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && team.draft.count <= 12_000
    }

    private func send() {
        guard canSend else { return }
        workflow.send(team.draft, to: agent)
        team.draft = ""
    }

    private var usagePanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Kullanım hakkı").font(.headline)
                    Spacer()
                    if workflow.runMode == .codex {
                        Button("Yenile") { Task { await workflow.refreshLimits() } }
                    }
                }
                if workflow.limits.isEmpty {
                    Text(workflow.limitStatus.map { "Sağlayıcının bildirdiği durum · " + $0 }
                         ?? "Sağlayıcı henüz kullanım hakkı verisi göndermedi.").foregroundStyle(Palette.muted)
                }
                ForEach(workflow.limits) { limit in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(limit.id) · kalan %\(limit.remaining.formatted(.number.precision(.fractionLength(0...1))))")
                        ProgressView(value: limit.remaining, total: 100).tint(Palette.ice)
                        if let reset = limit.reset { Text("Yenilenme · " + reset.formatted()).font(.caption).foregroundStyle(Palette.muted) }
                    }
                }
                Divider()
                Text("Oturum maliyeti").font(.headline)
                Text("USD / 1 milyon token. Codex tutarı girdiğin tarifeye göre API tahminidir. Claude Code tutarı sağlayıcıdan gelir.")
                    .font(.caption).foregroundStyle(Palette.muted)
                HStack {
                    rate("Girdi", value: $team.rates.input)
                    rate("Önbellek", value: $team.rates.cached)
                    rate("Çıktı", value: $team.rates.output)
                }
                ForEach(workflow.sessions) { session in
                    HStack {
                        Text(session.agent.title)
                        Spacer()
                        Text(session.usage.map { $0.total.formatted() + " token" } ?? "—")
                        let cost = session.costUSD ?? session.usage.flatMap(team.rates.estimate)
                        Text(cost.map { $0.formatted(.currency(code: "USD").precision(.fractionLength(4))) } ?? "—")
                            .frame(minWidth: 86, alignment: .trailing)
                    }.foregroundStyle(session.usage == nil ? Palette.muted : Palette.text)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func rate(_ label: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading) {
            Text(label).font(.caption)
            TextField(label, value: value, format: .number)
        }
    }

    private var approvalsPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if workflow.approvals.isEmpty {
                    Text("Bekleyen sağlayıcı onayı yok.").foregroundStyle(Palette.muted)
                }
                ForEach(workflow.approvals) { approval in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(approval.title).font(.headline)
                        Text(approval.agent.title).foregroundStyle(Palette.muted)
                        Text(approval.detail).font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                        HStack {
                            Button("Reddet") { workflow.respond(approval, allow: false) }
                            Button("Bir kez onayla") { workflow.respond(approval, allow: true) }
                                .buttonStyle(.borderedProminent)
                        }
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading).panel()
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
