import Foundation

private func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw Failure.assertion(message) }
}

private enum Failure: LocalizedError {
    case assertion(String)
    var errorDescription: String? {
        if case .assertion(let message) = self { return message }
        return nil
    }
}

@main
struct SmokeTests {
    @MainActor
    static func main() async throws {
        let workflow = Workflow()
        workflow.start(mode: .demo, folder: nil, demoFailure: false)
        await workflow.wait()

        let events = workflow.activity
        let specialists = workflow.sessions.filter { $0.agent != .coordinator }
        let coordinator = workflow.sessions.first { $0.agent == .coordinator }!
        let beginnings = specialists.compactMap(\.began)
        let endings = specialists.compactMap(\.ended)

        try require(workflow.sessions.allSatisfy { $0.state == .done }, "Tüm demo ajanları tamamlanmalı.")
        try require(beginnings.max()! < endings.min()!, "Tüm uzmanlar en erken tamamlanmadan önce başlatılmalı.")
        try require(coordinator.began! >= endings.max()!, "Koordinatör tamamlanan uzmanları beklemeli.")
        try require(events.contains { $0.kind == .handoff && $0.detail.contains("3/3") }, "Rapor devri kaydedilmeli.")
        try require(specialists.reduce(0) { $0 + $1.tools } == 3, "Araç çağrıları sayılmalı.")
        print("Geçti · paralel uzmanlar, sıralı koordinatör ve araç kaydı")

        workflow.start(mode: .demo, folder: nil, demoFailure: true)
        await workflow.wait()
        try require(workflow.sessions.first { $0.agent == .tests }?.state == .failed, "Test ajanı hatası görünmeli.")
        try require(workflow.sessions.first { $0.agent == .coordinator }?.report.contains("manuel doğrula") == true,
                    "Koordinatör eksik raporu belirtmeli.")
        let export = try workflow.export()
        let payload = try JSONSerialization.jsonObject(with: export) as? [String: Any]
        try require((payload?["activity"] as? [Any])?.count == workflow.activity.count, "Dışa aktarma olayları içermeli.")
        if let trace = CommandLine.arguments.dropFirst().first {
            try export.write(to: URL(fileURLWithPath: trace), options: .atomic)
        }
        print("Geçti · kısmi hata, 2/3 raporla görev devri ve JSON dışa aktarma")

        workflow.start(mode: .demo, folder: nil, demoFailure: false)
        try await Task.sleep(for: .milliseconds(100))
        workflow.cancel()
        await workflow.wait()
        try require(workflow.sessions.allSatisfy { $0.state == .stopped }, "İptal tüm ajanlara yayılmalı.")
        print("Geçti · dört oturuma iptal yayılımı")

        let workspace = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let stub = workspace.appendingPathComponent("claude-fixture")
        let script = """
        #!/bin/sh
        /bin/cat > /dev/null
        printf '%s\n' '{"type":"system","subtype":"init","session_id":"fixture-session"}'
        printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"README.md"}}]}}'
        printf '%s' '{"type":"result","subtype":"success","is_error":false,"result":"Fixture report"}'
        """
        try script.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stub.path)
        setenv("NEMERE_CLAUDE_PATH", stub.path, 1)
        defer { unsetenv("NEMERE_CLAUDE_PATH") }
        var signals: [AgentSignal] = []
        let report = try await ClaudeRunner.run(agent: .code, folder: workspace, prompt: "fixture") { signals.append($0) }
        try require(report == "Fixture report", "Son JSONL satırı satır sonu olmadan da okunmalı.")
        try require(signals.count == 2, "CLI oturum kimliği ve Read olayı okunmalı.")
        let command = ClaudeRunner.arguments(agent: .coordinator)
        let tools = command.firstIndex(of: "--tools")!
        try require(command[tools + 1] == "", "Koordinatöre araç verilmemeli.")
        print("Geçti · gerçek alt süreç ve temsili CLI JSONL, araç yetkileri")

        let codexFixture = """
        #!/bin/sh
        /bin/cat > /dev/null
        printf '%s\n' '{"type":"thread.started","thread_id":"codex-fixture"}'
        printf '%s\n' '{"type":"item.started","item":{"type":"command_execution","command":"rg --files"}}'
        printf '%s\n' '{"type":"item.completed","item":{"type":"command_execution","exit_code":1}}'
        printf '%s\n' '{"type":"item.completed","item":{"type":"agent_message","text":"Codex fixture report"}}'
        printf '%s\n' '{"type":"turn.completed","usage":{"input_tokens":36,"cached_input_tokens":8,"output_tokens":11}}'
        """
        try codexFixture.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stub.path)
        setenv("NEMERE_CODEX_PATH", stub.path, 1)
        defer { unsetenv("NEMERE_CODEX_PATH") }
        var codexSignals: [AgentSignal] = []
        let codexReport = try await CodexRunner.run(agent: .code, folder: workspace, prompt: "fixture") {
            codexSignals.append($0)
        }
        try require(codexReport == "Codex fixture report", "Codex raporu ayrıştırılmalı.")
        try require(codexSignals.contains {
            if case .usage(let usage) = $0 { return usage.total == 47 && usage.cached == 8 }
            return false
        }, "Codex token sayıları ayrıştırılmalı.")
        try require(codexSignals.contains {
            if case .toolResult("Terminal", true) = $0 { return true }
            return false
        }, "Başarısız Codex araç çağrısı görünmeli.")
        try require(CodexRunner.arguments().contains("read-only"), "Codex salt okunur sandbox kullanmalı.")
        print("Geçti · Codex alt süreci, araç hatası ve token sayısı")

        let bundled = workspace.appendingPathComponent("ChatGPT.app/Contents/Resources/codex-cli/bin/codex")
        try FileManager.default.createDirectory(at: bundled.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: stub, to: bundled)
        let standalonePath = CodexRunner.binary(environment: [:], applicationDirectories: [])?.path
        try require(
            CodexRunner.binary(environment: [:], applicationDirectories: [workspace])?.path == (standalonePath ?? bundled.path),
            "Bağımsız Codex bulunmadığında masaüstü uygulamasındaki CLI kullanılmalı."
        )
        try require(
            CodexRunner.binary(environment: ["NEMERE_CODEX_PATH": stub.path], applicationDirectories: [workspace])?.path == stub.path,
            "Elle belirtilen Codex yolu paketlenmiş CLI’dan önce gelmeli."
        )
        print("Geçti · masaüstü uygulaması içindeki Codex CLI keşfi ve yol önceliği")

        let toml = workspace.appendingPathComponent("quality.toml")
        let md = workspace.appendingPathComponent("quality.md")
        let codexProfile = "name = \"quality\"\ndeveloper_instructions = \"\"\"\nİncele ve raporla.\n\"\"\""
        try codexProfile.write(to: toml, atomically: true, encoding: .utf8)
        try "---\nname: quality-claude\n---\nDosyaları oku.".write(to: md, atomically: true, encoding: .utf8)
        let imported = try AgentProfile.importing(toml)
        let importedClaude = try AgentProfile.importing(md)
        try require(imported.name == "quality" && imported.instruction == "İncele ve raporla.", "Codex TOML ayrıştırılmalı.")
        try require(importedClaude.name == "quality-claude" && importedClaude.instruction == "Dosyaları oku.", "Claude Markdown ayrıştırılmalı.")
        workflow.start(mode: .demo, folder: nil, demoFailure: false, specialists: [.custom(imported), .code])
        await workflow.wait()
        try require(workflow.sessions.count == 3 && workflow.sessions.allSatisfy { $0.state == .done }, "Özel ekip çalıştırılmalı.")
        try require(workflow.activity.contains { $0.kind == .handoff && $0.detail.contains("2/2") }, "Özel ekip rapor sayısı dinamik olmalı.")
        print("Geçti · Codex ve Claude ajan içe aktarma, özel ekip")
        let rates = TokenRates(input: 2, cached: 1, output: 4)
        let estimated = rates.estimate(TokenUsage(input: 1_000_000, output: 500_000, cached: 250_000))
        try require(estimated == 3.75, "API tahmininde önbellek girdisi iki kez sayılmamalı.")
        print("Geçti · token maliyeti hesabı")

        let rpc = #"""
        #!/bin/bash
        turn=0
        approval='{"id":"approval-1","method":"item/commandExecution/requestApproval","params":{"threadId":"fixture-thread","itemId":"item-1","command":"pwd","reason":"fixture"}}'
        snapshot='{"rateLimits":{"primary":{"usedPercent":25,"windowDurationMins":300,"resetsAt":1800000000}}}'
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | /usr/bin/sed -En 's/.*"id":([0-9]+).*/\1/p')
          case "$line" in
            *'"method":"initialize"'*) printf '{"id":%s,"result":{}}\n' "$id" ;;
            *'"method":"account/rateLimits/read"'*) printf '{"id":%s,"result":%s}\n' "$id" "$snapshot" ;;
            *'"method":"thread/start"'*) printf '{"id":%s,"result":{"thread":{"id":"fixture-thread"}}}\n' "$id" ;;
            *'"method":"turn/start"'*)
              turn=$((turn+1))
              printf '{"id":%s,"result":{"turn":{"id":"turn-%s"}}}\n' "$id" "$turn"
              if [[ $turn == 1 ]]; then printf '%s\n' "$approval"
              else
                printf '%s\n' '{"method":"item/completed","params":{"threadId":"fixture-thread","item":{"type":"agentMessage","text":"İkinci yanıt"}}}'
                printf '%s\n' '{"method":"turn/completed","params":{"threadId":"fixture-thread","turn":{"status":"completed"}}}'
              fi ;;
            *'"method":"turn/steer"'*)
              printf '{"id":%s,"result":{"turnId":"turn-1"}}\n' "$id" ;;
            *'"decision":"accept"'*'"id":"approval-1"'*|*'"id":"approval-1"'*'"decision":"accept"'*)
              printf '%s\n' '{"method":"thread/tokenUsage/updated","params":{"threadId":"fixture-thread","tokenUsage":{"total":{"inputTokens":30,"outputTokens":10,"cachedInputTokens":5}}}}'
              printf '%s\n' '{"method":"item/completed","params":{"threadId":"fixture-thread","item":{"type":"agentMessage","text":"İlk yanıt"}}}'
              printf '%s\n' '{"method":"turn/completed","params":{"threadId":"fixture-thread","turn":{"status":"completed"}}}' ;;
          esac
        done
        """#
        try rpc.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stub.path)
        let rpcClient = CodexInteractive()
        defer { rpcClient.close() }
        var approval: SessionApproval?
        var windows: [UsageWindow] = []
        var tokenTotal: Int?
        rpcClient.onApproval = { approval = $0 }
        rpcClient.onLimits = { windows = $0 }
        try await rpcClient.connect(folder: workspace)
        let firstTurn = Task {
            try await rpcClient.open(agent: .code, folder: workspace, prompt: "İncele") { signal in
                if case .usage(let usage) = signal { tokenTotal = usage.total }
            }
        }
        for _ in 0..<100 where approval == nil { try await Task.sleep(for: .milliseconds(20)) }
        guard let approval else { throw Failure.assertion("App Server onayı gösterilmeli.") }
        let steered = try await rpcClient.sendDuringTurn(threadID: "fixture-thread", text: "Testlere odaklan")
        try require(steered, "Aktif Codex turuna mesaj gönderilmeli.")
        rpcClient.respond(approval.id, allow: true)
        let firstAnswer = try await firstTurn.value
        let secondAnswer = try await rpcClient.next(threadID: "fixture-thread", text: "Özetle") { _ in }
        try require(firstAnswer == "İlk yanıt" && secondAnswer == "İkinci yanıt", "Aynı Codex oturumu devam etmeli.")
        try require(windows.first?.remaining == 75 && tokenTotal == 40, "Kota ve token olayları işlenmeli.")
        print("Geçti · Codex canlı tur, onay, kullanım ve aynı oturumda takip")

        let streamingClaude = #"""
        #!/bin/bash
        while IFS= read -r line; do
          case "$line" in
            *'"type":"control_request"'*)
              printf '%s\n' '{"type":"control_response","response":{"subtype":"success","request_id":"nemere-init","response":{}}}' ;;
            *'İlk soru'*)
              printf '%s\n' '{"type":"system","subtype":"init","session_id":"claude-live"}'
              printf '%s\n' '{"type":"rate_limit_event","rate_limit_info":{"status":"allowed","utilization":0.4,"rateLimitType":"test"}}'
              printf '%s\n' '{"type":"control_request","request_id":"claude-approve","request":{"subtype":"can_use_tool","tool_name":"Edit","input":{"file_path":"README.md"}}}' ;;
            *'"behavior":"deny"'*)
              printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"İlk yanıt","total_cost_usd":0.02,"usage":{"input_tokens":10,"output_tokens":4}}' ;;
            *'Sonraki soru'*)
              printf '%s\n' '{"type":"result","subtype":"success","is_error":false,"result":"İkinci yanıt"}' ;;
          esac
        done
        """#
        try streamingClaude.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stub.path)
        let claudeClient = ClaudeInteractive(agent: .code)
        defer { claudeClient.close() }
        var claudeApproval: SessionApproval?
        var cost: Double?
        var remaining: Double?
        claudeClient.onApproval = { claudeApproval = $0 }
        try claudeClient.connect(folder: workspace, allowEdits: true)
        let initialClaude = Task {
            try await claudeClient.next("İlk soru") { signal in
                if case .cost(let reported) = signal { cost = reported }
                if case .limits(let list) = signal { remaining = list.first?.remaining }
            }
        }
        for _ in 0..<100 where claudeApproval == nil { try await Task.sleep(for: .milliseconds(20)) }
        guard let claudeApproval else { throw Failure.assertion("Claude Code onayı panele gelmeli.") }
        claudeClient.respond(claudeApproval.id, allow: false)
        let initialClaudeAnswer = try await initialClaude.value
        let nextClaudeAnswer = try await claudeClient.next("Sonraki soru") { _ in }
        try require(initialClaudeAnswer == "İlk yanıt" && nextClaudeAnswer == "İkinci yanıt", "Claude aynı süreci kullanmalı.")
        try require(cost == 0.02 && remaining == 60, "Claude maliyet ve hak bildirimi işlenmeli.")
        print("Geçti · Claude canlı sohbet, ret, maliyet ve kullanım hakkı")

        let hanging = "#!/bin/sh\nexec /bin/sleep 30\n"
        try hanging.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stub.path)
        let run = Task {
            try await ClaudeRunner.run(agent: .code, folder: workspace, prompt: "") { _ in }
        }
        try await Task.sleep(for: .milliseconds(100))
        run.cancel()
        do {
            _ = try await run.value
            throw Failure.assertion("CLI süreci iptal edilmeli.")
        } catch is CancellationError {
            print("Geçti · CLI alt süreci iptal edildi")
        }
    }
}
