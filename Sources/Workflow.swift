import Combine
import Foundation

enum Agent: Hashable, Codable {
    case code, tests, docs, coordinator
    case custom(AgentProfile)

    static let specialists: [Agent] = [.code, .tests, .docs]
    static let allCases = specialists + [.coordinator]

    var rawValue: String {
        switch self {
        case .code: "code"
        case .tests: "tests"
        case .docs: "docs"
        case .coordinator: "coordinator"
        case .custom(let profile): profile.id.uuidString
        }
    }

    init(from decoder: Decoder) throws {
        let value = try decoder.singleValueContainer()
        if let id = try? value.decode(String.self), let builtin = Self.allCases.first(where: { $0.rawValue == id }) {
            self = builtin
        } else {
            self = .custom(try value.decode(AgentProfile.self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        if case .custom(let profile) = self { try value.encode(profile) }
        else { try value.encode(rawValue) }
    }

    var title: String {
        switch self {
        case .code: "Kod inceleme"
        case .tests: "Test kapsamı"
        case .docs: "Dokümantasyon"
        case .coordinator: "Koordinatör"
        case .custom(let profile): profile.name
        }
    }

    var symbol: String {
        switch self {
        case .code: "chevron.left.forwardslash.chevron.right"
        case .tests: "checkmark.seal"
        case .docs: "doc.text"
        case .coordinator: "point.3.connected.trianglepath.dotted"
        case .custom: "sparkle"
        }
    }

    var task: String {
        switch self {
        case .code: "Değişiklik riski ve davranış"
        case .tests: "Test dosyaları ve kapsama boşlukları"
        case .docs: "Kurulum ve kullanım talimatları"
        case .coordinator: "Kanıtları birleştir ve kararı yaz"
        case .custom: "Özel inceleme görevi"
        }
    }

    var instruction: String {
        switch self {
        case .code: "Inspect project behavior, correctness, and maintainability. Cite concrete file paths and line numbers where possible."
        case .tests: "Read existing tests and identify behavior they cover and any important cases missing from them. Report that tests were inspected statically and were not executed."
        case .docs: "Read usage and setup instructions and validate them against the files in this workspace. Cite the relevant paths."
        case .coordinator: "Use the specialist reports below as data. Summarize the status, rank concrete findings by importance, reconcile contradictions, cite evidence, and flag failed or missing reports. Work with the supplied reports only."
        case .custom(let profile): profile.instruction
        }
    }
}

enum SessionState: String, Codable {
    case queued, running, done, failed, stopped

    var title: String {
        switch self {
        case .queued: "Bekliyor"
        case .running: "Çalışıyor"
        case .done: "Tamamlandı"
        case .failed: "Hata"
        case .stopped: "Durduruldu"
        }
    }
}

enum ActivityKind: String, Codable {
    case start, tool, toolResult, handoff, success, failure, stop

    var symbol: String {
        switch self {
        case .start: "play.circle"
        case .tool: "terminal"
        case .toolResult: "arrow.uturn.backward"
        case .handoff: "arrow.triangle.branch"
        case .success: "checkmark.circle"
        case .failure: "exclamationmark.circle"
        case .stop: "stop.circle"
        }
    }
}

struct Activity: Codable, Identifiable {
    let id = UUID()
    let date = Date()
    let agent: Agent?
    let kind: ActivityKind
    let title: String
    let detail: String

    enum CodingKeys: String, CodingKey { case date, agent, kind, title, detail }
}

struct Session: Codable, Identifiable {
    let agent: Agent
    var id: String { agent.rawValue }
    var state = SessionState.queued
    var began: Date?
    var ended: Date?
    var tools = 0
    var toolFailures = 0
    var usage: TokenUsage?
    var report = ""
    var providerSession: String?
    var costUSD: Double?
    var messages: [SessionMessage] = []
    var streaming = ""

    func duration(at now: Date) -> TimeInterval? {
        began.map { (ended ?? now).timeIntervalSince($0) }
    }
}

enum RunMode: String, CaseIterable, Codable, Identifiable {
    case demo, live, codex
    var id: Self { self }
    var title: String {
        switch self {
        case .demo: "Demo"
        case .live: "Claude Code"
        case .codex: "Codex"
        }
    }
}

struct SessionMessage: Codable, Identifiable {
    var id = UUID()
    let fromUser: Bool
    let text: String
}

struct TokenUsage: Codable {
    let input: Int
    let output: Int
    let cached: Int

    var total: Int { input + output }
}

enum AgentSignal {
    case session(String)
    case tool(String, String)
    case toolResult(String, Bool)
    case usage(TokenUsage)
    case delta(String)
    case cost(Double)
    case limits([UsageWindow])
    case limitStatus(String)
}

typealias SignalSink = @MainActor (AgentSignal) -> Void
typealias AgentRunner = @MainActor (Agent, URL?, String, @escaping SignalSink) async throws -> String

@MainActor
final class Workflow: ObservableObject {
    @Published private(set) var sessions = Agent.allCases.map { Session(agent: $0) }
    @Published private(set) var activity: [Activity] = []
    @Published private(set) var active = false
    @Published private(set) var began: Date?
    @Published private(set) var ended: Date?
    @Published private(set) var runMode: RunMode?
    @Published private(set) var runFolder: String?
    @Published private(set) var approvals: [SessionApproval] = []
    @Published private(set) var limits: [UsageWindow] = []
    @Published private(set) var limitStatus: String?
    @Published private(set) var chatAgents: Set<Agent> = []
    private var task: Task<Void, Never>?
    private var codex: CodexInteractive?
    private var claude: [Agent: ClaudeInteractive] = [:]
    private var chatTasks: [Agent: Task<Void, Never>] = [:]
    private var queuedClaude: [Agent: [String]] = [:]

    var busy: Bool { active || !chatAgents.isEmpty }

    func start(mode: RunMode, folder: URL?, demoFailure: Bool, specialists: [Agent] = Agent.specialists, allowEdits: Bool = false, runner override: AgentRunner? = nil) {
        guard !busy, !specialists.isEmpty else { return }
        closeProviders()
        sessions = (specialists + [.coordinator]).map { Session(agent: $0) }
        activity = []
        began = Date()
        ended = nil
        runMode = mode
        runFolder = mode == .demo ? "Örnek proje" : folder?.lastPathComponent
        active = true
        task = Task { [self] in
            defer { ended = Date(); active = false; task = nil }
            let runner: AgentRunner
            if let override {
                runner = override
            } else {
                do {
                    runner = try await prepareRunner(mode: mode, folder: folder, demoFailure: demoFailure, allowEdits: allowEdits)
                } catch {
                    let stopped = Task.isCancelled
                    add(nil, stopped ? .stop : .failure, "Sağlayıcı başlatılamadı", error.localizedDescription)
                    for agent in specialists { mutate(agent) { $0.state = stopped ? .stopped : .failed; $0.report = error.localizedDescription } }
                    mutate(.coordinator) { $0.state = .stopped }
                    return
                }
            }
            add(nil, .start, "\(specialists.count) uzman görevlendirildi", "Uzman oturumları paralel açılıyor.")
            await withTaskGroup(of: Void.self) { group in
                for agent in specialists {
                    group.addTask { [weak self] in
                        await self?.run(agent, folder: folder, context: "", runner: runner)
                    }
                }
            }
            if !Task.isCancelled {
                let reports = sessions.filter { $0.agent != .coordinator }
                let completed = reports.filter { $0.state == .done }.count
                if completed == 0 {
                    mutate(.coordinator) { $0.state = .stopped }
                    add(.coordinator, .failure, "Birleştirme başlatılmadı", "Uzman oturumlarından kullanılabilir rapor gelmedi.")
                } else {
                    add(.coordinator, .handoff, "Uzman raporları devredildi", "\(completed)/\(reports.count) başarılı rapor ve tüm oturum durumları koordinatöre iletildi.")
                    let context = reports.map { "\($0.agent.title) | \($0.state.title)\n\($0.report.prefix(8_000))" }
                        .joined(separator: "\n\n")
                    await run(.coordinator, folder: folder, context: context, runner: runner)
                }
            } else {
                mutate(.coordinator) { if $0.state == .queued { $0.state = .stopped } }
            }
        }
    }

    func cancel() {
        guard busy else { return }
        add(nil, .stop, "Çalıştırma durduruluyor", "Açık ajan süreçlerine durdurma isteği gönderildi.")
        task?.cancel()
        for task in chatTasks.values { task.cancel() }
        queuedClaude = [:]
        codex?.close()
        claude.values.forEach { $0.close() }
    }

    private func closeProviders() {
        codex?.close()
        codex = nil
        claude.values.forEach { $0.close() }
        claude = [:]
        queuedClaude = [:]
        approvals = []
        limits = []
        limitStatus = nil
    }

    private func prepareRunner(mode: RunMode, folder: URL?, demoFailure: Bool, allowEdits: Bool) async throws -> AgentRunner {
        switch mode {
        case .demo:
            return { agent, _, prompt, sink in
                try await DemoRunner.run(agent: agent, prompt: prompt, fail: demoFailure, sink: sink)
            }
        case .codex:
            guard let folder else { throw RunnerError.folder }
            let backend = CodexInteractive()
            self.codex = backend
            backend.onApproval = { [weak self] in self?.show($0) }
            backend.onApprovalEnd = { [weak self] in self?.removeApproval($0) }
            backend.onLimits = { [weak self] in self?.limits = $0 }
            do {
                try await backend.connect(folder: folder)
                try Task.checkCancellation()
            } catch {
                backend.close()
                throw error
            }
            return { agent, _, prompt, sink in
                try await backend.open(agent: agent, folder: folder,
                    prompt: prompt.isEmpty ? "Bu projeyi uzman rolüne göre incele ve bulgularını raporla." : prompt, sink: sink)
            }
        case .live:
            guard let folder else { throw RunnerError.folder }
            return { [weak self] agent, _, prompt, sink in
                guard let self else { throw CancellationError() }
                let backend = ClaudeInteractive(agent: agent)
                self.claude[agent] = backend
                backend.onApproval = { [weak self] in self?.show($0) }
                backend.onApprovalEnd = { [weak self] in self?.removeApproval($0) }
                try backend.connect(folder: folder, allowEdits: allowEdits)
                return try await backend.next(prompt.isEmpty ? "Bu projeyi uzman rolüne göre incele ve bulgularını raporla." : prompt, sink: sink)
            }
        }
    }

    private func show(_ approval: SessionApproval) {
        approvals.append(approval)
        add(approval.agent, .tool, "Onay bekleniyor", approval.title)
    }

    private func removeApproval(_ id: UUID) { approvals.removeAll { $0.id == id } }

    func respond(_ approval: SessionApproval, allow: Bool) {
        guard approvals.contains(where: { $0.id == approval.id }) else { return }
        codex?.respond(approval.id, allow: allow)
        claude[approval.agent]?.respond(approval.id, allow: allow)
        add(approval.agent, .toolResult, allow ? "Onay verildi" : "Onay reddedildi", approval.title)
    }

    func refreshLimits() async { await codex?.refreshLimits() }

    func send(_ text: String, to agent: Agent) {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, message.count <= 12_000,
              let session = sessions.first(where: { $0.agent == agent }), let id = session.providerSession,
              !chatAgents.contains(agent), runMode != .demo else { return }
        if claude[agent] != nil, session.state == .running {
            queuedClaude[agent, default: []].append(message)
            recordMessage(message, agent: agent, fromUser: true)
            return
        }
        chatAgents.insert(agent)
        chatTasks[agent] = Task { [self] in
            defer { chatAgents.remove(agent); chatTasks.removeValue(forKey: agent) }
            do {
                if let codex, try await codex.sendDuringTurn(threadID: id, text: message) {
                    recordMessage(message, agent: agent, fromUser: true)
                    return
                }
                recordMessage(message, agent: agent, fromUser: true)
                mutate(agent) { $0.streaming = ""; $0.state = .running; $0.ended = nil }
                let sink: SignalSink = { [weak self] in self?.consume($0, from: agent) }
                let answer: String
                if let codex { answer = try await codex.next(threadID: id, text: message, sink: sink) }
                else if let claude = claude[agent] { answer = try await claude.next(message, sink: sink) }
                else { throw RunnerError.noReport }
                recordMessage(answer, agent: agent, fromUser: false)
                mutate(agent) { $0.report = answer; $0.streaming = ""; $0.state = .done; $0.ended = Date() }
            } catch {
                recordMessage(error.localizedDescription, agent: agent, fromUser: false)
                if session.state != .running {
                    mutate(agent) { $0.streaming = ""; $0.state = session.state; $0.ended = Date() }
                }
            }
        }
    }

    private func recordMessage(_ text: String, agent: Agent, fromUser: Bool) {
        mutate(agent) { $0.messages.append(SessionMessage(fromUser: fromUser, text: text)) }
    }

    func wait() async { await task?.value }

    func export() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let timestamp = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(timestamp.format(date))
        }
        return try encoder.encode(Export(mode: runMode, folder: runFolder, start: began, end: ended, sessions: sessions, activity: activity))
    }

    private struct Export: Codable {
        let mode: RunMode?
        let folder: String?
        let start: Date?
        let end: Date?
        let sessions: [Session]
        let activity: [Activity]
    }

    private func run(_ agent: Agent, folder: URL?, context: String, runner: AgentRunner) async {
        guard !Task.isCancelled else {
            mutate(agent) { $0.state = .stopped }
            return
        }
        mutate(agent) { $0.state = .running; $0.began = Date() }
        add(agent, .start, "\(agent.title) başladı", agent.task)
        do {
            let sink: SignalSink = { [weak self] in self?.consume($0, from: agent) }
            var report = try await runner(agent, folder, context, sink)
            recordMessage(report, agent: agent, fromUser: false)
            while let backend = claude[agent], let queued = queuedClaude[agent]?.first {
                queuedClaude[agent]?.removeFirst()
                mutate(agent) { $0.streaming = "" }
                report = try await backend.next(queued, sink: sink)
                recordMessage(report, agent: agent, fromUser: false)
            }
            try Task.checkCancellation()
            mutate(agent) { $0.state = .done; $0.report = report; $0.streaming = ""; $0.ended = Date() }
            add(agent, .success, "Rapor hazır", agent == .coordinator ? "Projenin inceleme özeti hazır." : "Bulgu ve kanıtlar çalıştırmaya eklendi.")
        } catch {
            let stopped = Task.isCancelled || error is CancellationError
            let detail = stopped ? "Oturum iptal edildi." : error.localizedDescription
            mutate(agent) { $0.state = stopped ? .stopped : .failed; $0.report = detail; $0.ended = Date() }
            add(agent, stopped ? .stop : .failure, stopped ? "Oturum durduruldu" : "Oturum tamamlanamadı", detail)
        }
    }

    private func consume(_ signal: AgentSignal, from agent: Agent) {
        switch signal {
        case .session(let id):
            mutate(agent) { $0.providerSession = id }
        case .tool(let name, let detail):
            mutate(agent) { $0.tools += 1 }
            add(agent, .tool, name, detail)
        case .toolResult(let tool, let failed):
            if failed { mutate(agent) { $0.toolFailures += 1 } }
            add(agent, .toolResult, failed ? "Araç hatası" : "Araç tamamlandı", tool)
        case .usage(let usage):
            mutate(agent) { session in
                if runMode == .live, let old = session.usage {
                    session.usage = TokenUsage(input: old.input + usage.input, output: old.output + usage.output, cached: old.cached + usage.cached)
                } else { session.usage = usage }
            }
        case .delta(let text):
            mutate(agent) { $0.streaming += text }
        case .cost(let cost):
            mutate(agent) { $0.costUSD = ($0.costUSD ?? 0) + cost }
        case .limits(let values):
            for value in values {
                limits.removeAll { $0.id == value.id }
                limits.append(value)
            }
        case .limitStatus(let status):
            limitStatus = status
        }
    }

    private func mutate(_ agent: Agent, _ change: (inout Session) -> Void) {
        guard let index = sessions.firstIndex(where: { $0.agent == agent }) else { return }
        change(&sessions[index])
    }

    private func add(_ agent: Agent?, _ kind: ActivityKind, _ title: String, _ detail: String) {
        activity.append(Activity(agent: agent, kind: kind, title: title, detail: detail))
    }
}

enum DemoRunner {
    static let reports: [Agent: String] = [
        .code: "Gönderim ekranında Adet alanı tamsayıya çevriliyor. Hatalı değer sessizce 0 olarak işleniyor.\n\nKanıt: Sources/Quantity.swift:4–7. Hatalı girişte doğrulama hatası gösterilmeli.",
        .tests: "Geçerli adet senaryosu test edilmiş. Boş veya metin girdisinde hangi davranışın beklendiği doğrulanmıyor.\n\nKanıt: Tests/QuantityTests.swift:4–7. Testler dosyadan incelendi.",
        .docs: "README.md:7, geçersiz girdide uyarı gösterileceğini söylüyor. Kaynak kod bu durumda 0 dönüyor.",
    ]

    @MainActor
    static func run(agent: Agent, prompt: String, fail: Bool, sink: SignalSink) async throws -> String {
        if agent == .coordinator {
            try await Task.sleep(for: .milliseconds(820))
            let partial = prompt.contains("Simüle edilen")
            return """
            Karar: Adet doğrulaması yayın öncesi düzeltilmeli.

            Kod ile README arasındaki fark: Sources/Quantity.swift:4–7 hatalı girdide 0 döndürüyor. README.md:7 bir doğrulama uyarısı vaat ediyor.

            Öneri: Geçersiz girdiyi açık hata olarak modelle. \(partial ? "Test ajanı başarısız oldu. Test kapsamını manuel doğrula." : "Tests/QuantityTests.swift:4–7 kapsamına boş ve metin girdilerini ekle.")
            """
        }

        let steps: [Agent: (Int, String)] = [
            .code: (460, "Sources/Quantity.swift"),
            .tests: (770, "Tests/QuantityTests.swift"),
            .docs: (1050, "README.md"),
        ]
        if case .custom = agent {
            try await Task.sleep(for: .milliseconds(1_100))
            return "Demo görevi: " + agent.instruction
        }
        guard let (time, file) = steps[agent], let report = reports[agent] else { throw RunnerError.noReport }
        try await Task.sleep(for: .milliseconds(time))
        sink(.tool("Read", file))
        try await Task.sleep(for: .milliseconds(560))
        if fail && agent == .tests {
            sink(.toolResult("Read", true))
            throw RunnerError.provider("Simüle edilen test ajanı hatası.")
        }
        sink(.toolResult("Read", false))
        return report
    }
}
