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
