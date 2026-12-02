import Foundation

typealias JSONObject = [String: Any]

struct SessionApproval: Identifiable {
    let id = UUID()
    let agent: Agent
    let title: String
    let detail: String
}

struct UsageWindow: Identifiable {
    let id: String
    let remaining: Double
    let reset: Date?
}

@MainActor
final class JSONLineProcess {
    private let child = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let diagnostics = Pipe()
    private let writer = DispatchQueue(label: "dev.nemere.provider.stdin")

    func start(executable: URL, arguments: [String], folder: URL,
               onMessage: @escaping @MainActor (JSONObject) -> Void,
               onExit: @escaping @MainActor (String) -> Void) throws {
        child.executableURL = executable
        child.arguments = arguments
        child.currentDirectoryURL = folder
        child.standardInput = input
        child.standardOutput = output
        child.standardError = diagnostics
        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "CLAUDECODE")
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        child.environment = env
        try child.run()
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let reader = output.fileHandleForReading
        let errorReader = diagnostics.fileHandleForReading
        let errorStream = DispatchQueue(label: "dev.nemere.provider.stderr")
        let lastDiagnostic = DiagnosticBuffer()
        errorStream.async {
            while true {
                let bytes = errorReader.availableData
                if bytes.isEmpty { break }
                lastDiagnostic.append(bytes)
            }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            var buffer = Data()
            while true {
                let data = reader.availableData
                if data.isEmpty { break }
                buffer.append(data)
                while let end = buffer.firstIndex(of: 10) {
                    let line = Data(buffer[..<end])
                    buffer.removeSubrange(...end)
                    guard let frame = try? JSONSerialization.jsonObject(with: line) as? JSONObject else { continue }
                    DispatchQueue.main.async { onMessage(frame) }
                }
                if buffer.count > 16_000_000 { buffer.removeAll() }
            }
            errorStream.async {
                let detail = lastDiagnostic.text()
                DispatchQueue.main.async {
                    onExit(detail.isEmpty ? "Sağlayıcının bağlantısı kapandı." : detail)
                }
            }
        }
    }

    func write(_ value: JSONObject) throws {
        var data = try JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes])
        data.append(10)
        let handle = input.fileHandleForWriting
        let packet = data
        writer.async { try? handle.write(contentsOf: packet) }
    }

    private final class DiagnosticBuffer: @unchecked Sendable {
        // Both methods run on the same serial stderr queue.
        private var tail = Data()
        func append(_ data: Data) { tail = Data((tail + data).suffix(1_400)) }
        func text() -> String { String(decoding: tail, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func stop() {
        let handle = input.fileHandleForWriting
        writer.async { try? handle.close() }
        guard child.isRunning else { return }
        child.terminate()
        Task { [child] in
            try? await Task.sleep(for: .seconds(2))
            if child.isRunning { kill(child.processIdentifier, SIGKILL) }
        }
    }
}

@MainActor
final class CodexInteractive {
    private struct Request {
        let continuation: CheckedContinuation<JSONObject, Error>
        let timeout: Task<Void, Never>
    }

    private struct Thread {
        let agent: Agent
        var turnID: String?
        var stream: AsyncThrowingStream<String, Error>.Continuation?
        var reading = false
        var answer = ""
        var commandStarts = Set<String>()
        var sink: SignalSink
    }

    private let process = JSONLineProcess()
    private var pending: [Int: Request] = [:]
    private var threads: [String: Thread] = [:]
    private var approvalReplies: [UUID: (id: Any, threadID: String, permissions: JSONObject?)] = [:]
    private var lastID = 0
    private var closed = false
    var onApproval: ((SessionApproval) -> Void)?
    var onApprovalEnd: ((UUID) -> Void)?
    var onLimits: (([UsageWindow]) -> Void)?

    func connect(folder: URL) async throws {
        guard let executable = CodexRunner.binary() else { throw RunnerError.executable }
        try process.start(executable: executable, arguments: ["app-server", "--listen", "stdio://"], folder: folder) {
            [weak self] value in self?.receive(value)
        } onExit: { [weak self] message in
            self?.disconnected(message)
        }
        _ = try await request("initialize", [
            "clientInfo": ["name": "nemere", "title": "Nemere", "version": "0.3.0"],
        ])
        try process.write(["method": "initialized"])
        Task { [weak self] in await self?.refreshLimits() }
    }

    func refreshLimits() async {
        if let response = try? await request("account/rateLimits/read", [:]) {
            updateLimits(response)
        }
    }

    func open(agent: Agent, folder: URL, prompt: String, sink: @escaping SignalSink) async throws -> String {
        let response = try await request("thread/start", [
            "cwd": folder.path, "ephemeral": true, "sandbox": "read-only",
            "approvalPolicy": "on-request",
            "developerInstructions": agent.instruction
                + "\nYanıtını Türkçe yaz ve kanıtları belirt. Seçilen projeyle sınırlı kal.",
        ])
        guard let thread = response["thread"] as? JSONObject, let id = thread["id"] as? String else {
            throw RunnerError.provider("Codex bir oturum kimliği döndürmedi.")
        }
        threads[id] = Thread(agent: agent, sink: sink)
        sink(.session(id))
        return try await next(threadID: id, text: prompt, sink: sink)
    }

    func sendDuringTurn(threadID: String, text: String) async throws -> Bool {
        guard let thread = threads[threadID] else { throw RunnerError.noReport }
        guard let turnID = thread.turnID else {
            if thread.reading { throw RunnerError.provider("Codex turu henüz başlıyor. Birkaç saniye sonra tekrar dene.") }
            return false
        }
        _ = try await request("turn/steer", [
            "threadId": threadID, "expectedTurnId": turnID, "input": input(text),
        ])
        return true
    }

    func next(threadID: String, text: String, sink: @escaping SignalSink) async throws -> String {
        try Task.checkCancellation()
        guard let existing = threads[threadID], !existing.reading else {
            throw RunnerError.provider("Bu Codex oturumunda bir tur zaten çalışıyor.")
        }
        let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        threads[threadID]?.stream = continuation
        threads[threadID]?.reading = true
        threads[threadID]?.answer = ""
        threads[threadID]?.commandStarts = []
        threads[threadID]?.sink = sink
        do {
            return try await withTaskCancellationHandler {
                let response = try await request("turn/start", ["threadId": threadID, "input": input(text)])
                if threads[threadID]?.reading == true, let turn = response["turn"] as? JSONObject {
                    threads[threadID]?.turnID = turn["id"] as? String
                }
                for try await report in stream { return report }
                throw RunnerError.noReport
            } onCancel: { [weak self] in
                Task { @MainActor in self?.stopTurn(threadID) }
            }
        } catch {
            finishTurn(threadID, error: error)
            throw error
        }
    }

    func respond(_ approval: UUID, allow: Bool) {
        guard let reply = approvalReplies.removeValue(forKey: approval) else { return }
        let result: JSONObject
        if let permissions = reply.permissions {
            result = ["permissions": allow ? permissions : [:], "scope": "turn"]
        } else {
            result = ["decision": allow ? "accept" : "decline"]
        }
        try? process.write(["id": reply.id, "result": result])
        onApprovalEnd?(approval)
    }

    func close() {
        process.stop()
        disconnected("Codex oturumu kapatıldı.")
    }

    private func input(_ text: String) -> [JSONObject] { [["type": "text", "text": text, "text_elements": []]] }

    private func request(_ method: String, _ params: JSONObject) async throws -> JSONObject {
        guard !closed else { throw RunnerError.provider("Codex bağlantısı kapalı.") }
        lastID += 1
        let id = lastID
        return try await withCheckedThrowingContinuation { continuation in
            let timeout = Task { [weak self] in
                do {
                    try await Task.sleep(for: .seconds(30))
                    self?.complete(id, error: RunnerError.provider("Codex yanıt vermedi · " + method))
                } catch {}
            }
            pending[id] = Request(continuation: continuation, timeout: timeout)
            do { try process.write(["id": id, "method": method, "params": params]) }
            catch { complete(id, error: error) }
        }
    }

    private func receive(_ message: JSONObject) {
        if let method = message["method"] as? String {
            let params = message["params"] as? JSONObject ?? [:]
            if let id = message["id"] { serverRequest(method: method, params: params, id: id) }
            else { notification(method, params) }
        } else if let id = message["id"] as? Int {
            if let err = message["error"] as? JSONObject {
                complete(id, error: RunnerError.provider(err["message"] as? String ?? "Codex isteği başarısız."))
            } else if let request = pending.removeValue(forKey: id) {
                request.timeout.cancel()
                request.continuation.resume(returning: message["result"] as? JSONObject ?? [:])
            }
        }
    }

    private func notification(_ method: String, _ params: JSONObject) {
        if method == "account/rateLimits/updated" { updateLimits(params); return }
        guard let id = params["threadId"] as? String, let thread = threads[id] else { return }
        switch method {
        case "turn/started":
            if let turn = params["turn"] as? JSONObject { threads[id]?.turnID = turn["id"] as? String }
        case "item/agentMessage/delta":
            if let delta = params["delta"] as? String { thread.sink(.delta(delta)) }
        case "item/started", "item/completed":
            guard let item = params["item"] as? JSONObject, let type = item["type"] as? String else { return }
            if type == "agentMessage", method == "item/completed" {
                if let text = item["text"] as? String { threads[id]?.answer = text }
            } else if ["commandExecution", "fileChange", "webSearch", "mcpToolCall"].contains(type) {
                let labels = ["commandExecution": "Terminal", "fileChange": "Dosya", "webSearch": "WebSearch", "mcpToolCall": "MCP"]
                let detail = item["command"] as? String ?? item["query"] as? String ?? item["tool"] as? String ?? type
                let label = labels[type] ?? type
                let itemID = item["id"] as? String ?? detail
                if threads[id]?.commandStarts.insert(itemID).inserted == true {
                    thread.sink(.tool(label, String(detail.prefix(500))))
                }
                if method == "item/completed" {
                    let failed = (item["exitCode"] as? Int ?? 0) != 0 || item["status"] as? String == "failed"
                    thread.sink(.toolResult(label, failed))
                }
            }
        case "thread/tokenUsage/updated":
            if let usage = params["tokenUsage"] as? JSONObject, let total = usage["total"] as? JSONObject {
                thread.sink(.usage(TokenUsage(input: total["inputTokens"] as? Int ?? 0,
                                              output: total["outputTokens"] as? Int ?? 0,
                                              cached: total["cachedInputTokens"] as? Int ?? 0)))
            }
        case "turn/completed":
            guard let turn = params["turn"] as? JSONObject else { return }
            switch turn["status"] as? String {
            case "completed": finishTurn(id)
            case "interrupted": finishTurn(id, error: CancellationError())
            default:
                let error = (turn["error"] as? JSONObject)?["message"] as? String
                finishTurn(id, error: RunnerError.provider(error ?? "Codex turu tamamlanamadı."))
            }
        case "serverRequest/resolved":
            if let external = params["requestId"], let match = approvalReplies.first(where: {
                String(describing: $0.value.id) == String(describing: external)
            }) {
                approvalReplies.removeValue(forKey: match.key)
                onApprovalEnd?(match.key)
            }
        default: break
        }
    }

    private func serverRequest(method: String, params: JSONObject, id: Any) {
        let titles = [
            "item/commandExecution/requestApproval": "Komut onayı",
            "item/fileChange/requestApproval": "Dosya değişikliği onayı",
            "item/permissions/requestApproval": "Ek izin onayı",
        ]
        if let title = titles[method], let threadID = params["threadId"] as? String, let thread = threads[threadID] {
            let data = try? JSONSerialization.data(withJSONObject: params, options: [.prettyPrinted, .sortedKeys])
            let detail = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let approval = SessionApproval(agent: thread.agent, title: title, detail: detail)
            let permissions = method == "item/permissions/requestApproval" ? (params["permissions"] as? JSONObject ?? [:]) : nil
            approvalReplies[approval.id] = (id, threadID, permissions)
            onApproval?(approval)
        } else {
            try? process.write(["id": id, "error": ["code": -32601, "message": "Nemere bu isteği desteklemiyor."]])
        }
    }

    private func updateLimits(_ response: JSONObject) {
        guard let snapshot = response["rateLimits"] as? JSONObject else { return }
        let windows = ["primary", "secondary"].compactMap { key -> UsageWindow? in
            guard let value = snapshot[key] as? JSONObject, let used = value["usedPercent"] as? Double else { return nil }
            let label = (value["windowDurationMins"] as? Int).map { $0 % 60 == 0 ? "\($0 / 60) sa." : "\($0) dk." } ?? key
            let reset = (value["resetsAt"] as? Double).map(Date.init(timeIntervalSince1970:))
            return UsageWindow(id: label, remaining: max(0, min(100, 100 - used)), reset: reset)
        }
        onLimits?(windows)
    }

    private func finishTurn(_ id: String, error: Error? = nil) {
        guard let thread = threads[id], thread.reading else { return }
        threads[id]?.reading = false
        threads[id]?.turnID = nil
        threads[id]?.stream = nil
        for key in approvalReplies.filter({ $0.value.threadID == id }).keys {
            approvalReplies.removeValue(forKey: key)
            onApprovalEnd?(key)
        }
        if let error { thread.stream?.finish(throwing: error) }
        else if thread.answer.isEmpty { thread.stream?.finish(throwing: RunnerError.noReport) }
        else { thread.stream?.yield(thread.answer); thread.stream?.finish() }
    }

    private func stopTurn(_ id: String) {
        let turnID = threads[id]?.turnID
        finishTurn(id, error: CancellationError())
        if let turnID { Task { _ = try? await request("turn/interrupt", ["threadId": id, "turnId": turnID]) } }
    }

    private func complete(_ id: Int, error: Error) {
        guard let request = pending.removeValue(forKey: id) else { return }
        request.timeout.cancel()
        request.continuation.resume(throwing: error)
    }

    private func disconnected(_ message: String) {
        guard !closed else { return }
        closed = true
        let error = RunnerError.provider(message)
        for id in Array(pending.keys) { complete(id, error: error) }
        for thread in Array(threads.keys) { finishTurn(thread, error: error) }
    }
}
