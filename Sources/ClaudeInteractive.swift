import Foundation

@MainActor
final class ClaudeInteractive {
    private let process = JSONLineProcess()
    private let agent: Agent
    private var sink: SignalSink?
    private var result: AsyncThrowingStream<String, Error>.Continuation?
    private var approvals: [UUID: (String, JSONObject)] = [:]
    private var closed = false
    var onApproval: ((SessionApproval) -> Void)?
    var onApprovalEnd: ((UUID) -> Void)?

    init(agent: Agent) { self.agent = agent }

    func connect(folder: URL, allowEdits: Bool) throws {
        guard let executable = ClaudeRunner.binary() else { throw RunnerError.executable }
        let reads = "Read,Glob,Grep"
        let tools = agent == .coordinator ? "" : (allowEdits ? reads + ",Edit,Write" : reads)
        try process.start(executable: executable, arguments: [
            "--print", "--verbose", "--input-format", "stream-json", "--output-format", "stream-json",
            "--include-partial-messages", "--permission-prompt-tool", "stdio", "--permission-mode", "default",
            "--tools", tools, "--allowedTools", agent == .coordinator ? "" : reads,
            "--strict-mcp-config", "--mcp-config", "{\"mcpServers\":{}}",
            "--setting-sources", "", "--disable-slash-commands", "--no-chrome", "--no-session-persistence",
            "--append-system-prompt", agent.instruction + "\nYanıtını Türkçe yaz ve kanıtları belirt.",
        ], folder: folder) { [weak self] frame in
            self?.receive(frame)
        } onExit: { [weak self] message in
            self?.closed = true
            self?.finish(error: RunnerError.provider(message))
        }
        try process.write(["type": "control_request", "request_id": "nemere-init", "request": ["subtype": "initialize"]])
    }

    func next(_ prompt: String, sink: @escaping SignalSink) async throws -> String {
        try Task.checkCancellation()
        guard !closed, result == nil else { throw RunnerError.provider("Claude Code oturumu şu anda mesaj alamıyor.") }
        let (stream, continuation) = AsyncThrowingStream<String, Error>.makeStream()
        result = continuation
        self.sink = sink
        do {
            try process.write(["type": "user", "message": ["role": "user", "content": prompt]])
        } catch {
            finish(error: error)
            throw error
        }
        return try await withTaskCancellationHandler {
            for try await answer in stream { return answer }
            throw RunnerError.noReport
        } onCancel: { [weak self] in Task { @MainActor in self?.close() } }
    }

    func respond(_ id: UUID, allow: Bool) {
        guard let (requestID, input) = approvals.removeValue(forKey: id) else { return }
        let reply: JSONObject = allow ? ["behavior": "allow", "updatedInput": input]
            : ["behavior": "deny", "message": "Kullanıcı bu çağrıyı reddetti."]
        try? process.write([
            "type": "control_response",
            "response": ["subtype": "success", "request_id": requestID, "response": reply],
        ])
        onApprovalEnd?(id)
    }

    func close() {
        guard !closed else { return }
        closed = true
        finish(error: CancellationError())
        process.stop()
    }

    private func receive(_ frame: JSONObject) {
        switch frame["type"] as? String {
        case "stream_event":
            if let event = frame["event"] as? JSONObject, let delta = event["delta"] as? JSONObject,
               let text = delta["text"] as? String { sink?(.delta(text)) }
        case "rate_limit_event":
            if let info = frame["rate_limit_info"] as? JSONObject {
                let label = info["rateLimitType"] as? String ?? "Claude Code"
                if let utilization = info["utilization"] as? Double {
                    let reset = (info["resetsAt"] as? Double).map(Date.init(timeIntervalSince1970:))
                    sink?(.limits([UsageWindow(id: label, remaining: max(0, min(100, (1 - utilization) * 100)), reset: reset)]))
                } else if let status = info["status"] as? String {
                    sink?(.limitStatus(status))
                }
            }
        case "control_request":
            guard let id = frame["request_id"] as? String, let request = frame["request"] as? JSONObject,
                  request["subtype"] as? String == "can_use_tool" else { return }
            let name = request["tool_name"] as? String ?? "Araç"
            let input = request["input"] as? JSONObject ?? [:]
            let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys, .prettyPrinted])
            let detail = data.map { String(decoding: $0, as: UTF8.self) } ?? name
            let approval = SessionApproval(agent: agent, title: name + " onayı", detail: detail)
            approvals[approval.id] = (id, input)
            onApproval?(approval)
        case "control_response":
            if let response = frame["response"] as? JSONObject, response["subtype"] as? String == "error" {
                finish(error: RunnerError.provider(response["error"] as? String ?? "Claude Code kontrol isteği başarısız."))
            }
        default:
            guard let data = try? JSONSerialization.data(withJSONObject: frame),
                  let event = ClaudeEvent(line: String(decoding: data, as: UTF8.self)) else { return }
            for signal in event.signals { sink?(signal) }
            if let cost = frame["total_cost_usd"] as? Double { sink?(.cost(cost)) }
            if let error = event.error { finish(error: RunnerError.provider(error)) }
            else if frame["type"] as? String == "result" {
                if let report = event.report, !report.isEmpty {
                    result?.yield(report)
                    finish()
                } else { finish(error: RunnerError.noReport) }
            }
        }
    }

    private func finish(error: Error? = nil) {
        let keys = Array(approvals.keys)
        approvals.removeAll()
        for key in keys { onApprovalEnd?(key) }
        if let error { result?.finish(throwing: error) }
        else { result?.finish() }
        result = nil
    }
}
