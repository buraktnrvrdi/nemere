import Foundation

struct AgentProfile: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var instruction: String
    var source: String = "Nemere"
    var enabled = true

    static func importing(_ url: URL) throws -> Self {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard info.isRegularFile == true, let count = info.fileSize, count < 262_144 else { throw ImportError.invalid }
        let text = try String(contentsOf: url, encoding: .utf8)
        let name: String
        let instruction: String
        let source: String
        switch url.pathExtension.lowercased() {
        case "md":
            let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
            let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
            if lines.first?.trimmingCharacters(in: .whitespaces) == "---",
               let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) {
                let header = lines[1..<end].joined(separator: "\n")
                name = field("name", delimiter: ":", in: header) ?? url.deletingPathExtension().lastPathComponent
                instruction = lines.dropFirst(end + 1).joined(separator: "\n")
            } else {
                name = url.deletingPathExtension().lastPathComponent
                instruction = text
            }
            source = "Claude Code"
        case "toml":
            name = field("name", delimiter: "=", in: text) ?? url.deletingPathExtension().lastPathComponent
            guard let prompt = field("developer_instructions", delimiter: "=", in: text) else { throw ImportError.invalid }
            instruction = prompt
            source = "Codex"
        default: throw ImportError.invalid
        }
        let clean = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !clean.isEmpty else { throw ImportError.invalid }
        return AgentProfile(name: String(name.prefix(80)), instruction: String(clean.prefix(24_000)), source: source)
    }

    private static func field(_ key: String, delimiter: String, in content: String) -> String? {
        let prefix = #"(?m)^\s*"# + key + #"\s*"# + delimiter + #"[ \t]*"#
        guard let range = content.range(of: prefix, options: .regularExpression) else { return nil }
        let value = content[range.upperBound...]
        for marker in [String(repeating: Character("\""), count: 3), "'''"] where value.hasPrefix(marker) {
            let tail = value.dropFirst(3)
            guard let end = tail.range(of: marker) else { return nil }
            return String(tail[..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let line = value.prefix(while: { !$0.isNewline }).trimmingCharacters(in: .whitespaces)
        if let first = line.first, first == "\"" || first == "'" {
            var escaped = false
            for index in line.indices.dropFirst() {
                let char = line[index]
                if first == "\"" && char == "\\" { escaped.toggle(); continue }
                if char == first && !escaped {
                    let literal = String(line[...index])
                    if first == "\"", let decoded = try? JSONDecoder().decode(String.self, from: Data(literal.utf8)) {
                        return decoded
                    }
                    return String(literal.dropFirst().dropLast())
                }
                escaped = false
            }
            return nil
        }
        return line.isEmpty ? nil : line
    }

    enum ImportError: LocalizedError {
        case invalid
        var errorDescription: String? { "Dosyada desteklenen bir ajan talimatı bulunamadı." }
    }
}

struct TokenRates: Codable {
    var input = 0.0
    var cached = 0.0
    var output = 0.0

    func estimate(_ usage: TokenUsage) -> Double? {
        guard input > 0, output > 0 else { return nil }
        let cache = min(usage.cached, usage.input)
        return (Double(usage.input - cache) * input + Double(cache) * cached + Double(usage.output) * output) / 1_000_000
    }
}
