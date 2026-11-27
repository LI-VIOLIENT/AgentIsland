import Foundation

public enum TextSanitizer {
    public static func stripMarkdown(_ raw: String) -> String {
        var text = raw

        // Convert markdown links [label](url) -> label
        if let linkRegex = try? NSRegularExpression(pattern: #"\[([^\]]+)\]\([^\)]+\)"#) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = linkRegex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "$1")
        }

        // Remove common inline markdown tokens
        text = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "|", with: " ")

        // Strip leading markdown heading markers / list bullets per line
        let lines = text.components(separatedBy: .newlines).map { line -> String in
            var trimmed = line.trimmingCharacters(in: .whitespaces)
            while trimmed.hasPrefix("#") {
                trimmed.removeFirst()
                trimmed = trimmed.trimmingCharacters(in: .whitespaces)
            }
            if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                trimmed = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            }
            return trimmed
        }

        return collapseWhitespace(lines.filter { !$0.isEmpty }.joined(separator: " "))
    }

    public static func collapseWhitespace(_ raw: String) -> String {
        raw
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    public static func truncate(_ raw: String, maxLength: Int) -> String {
        let collapsed = collapseWhitespace(raw)
        if collapsed.count <= maxLength {
            return collapsed
        }
        return String(collapsed.prefix(maxLength - 1)) + "…"
    }

    public static func isNoiseTitle(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return true }
        let lower = trimmed.lowercased()

        let noisePrefixes = [
            "<environment_context>",
            "<app-context>",
            "<local-command",
            "<command-name>",
            "<system_message>",
            "current time when this message",
            "[消息来源]",
            "[request interrupted",
        ]
        if noisePrefixes.contains(where: { lower.hasPrefix($0) }) {
            return true
        }
        if lower == "new maker" || lower == "untitled" || lower == "codex" || lower == "claude" || lower == "claude code" {
            return true
        }
        if isRawUUIDOrRandomFolder(trimmed) {
            return true
        }
        if lower.hasPrefix("new-chat-") {
            return true
        }
        return false
    }

    public static func isRawUUIDOrRandomFolder(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.range(of: #"^[0-9a-fA-F]{8}-[0-9a-fA-F-]{8,}$"#, options: .regularExpression) != nil {
            return true
        }
        if trimmed.range(of: #"^[0-9a-fA-F]{24,}$"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    public static func cleanAgyToolOutput(_ raw: String) -> String {
        let lines = raw
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in
                if line.isEmpty { return false }
                if line.hasPrefix("Created At:") || line.hasPrefix("Completed At:") { return false }
                return true
            }

        guard let first = lines.first else {
            return "工具执行完成"
        }

        if first.hasPrefix("Tool is running as a background task") {
            return "后台命令运行中"
        }
        if first == "Command exited with code 0" {
            if let outIdx = lines.firstIndex(of: "Command output:"), outIdx + 1 < lines.count {
                let preview = lines[(outIdx + 1)...].prefix(2).joined(separator: " ")
                if !preview.isEmpty {
                    return truncate("命令成功: \(preview)", maxLength: 96)
                }
            }
            return "命令执行成功"
        }
        if first.hasPrefix("Command exited with code ") {
            return truncate(first.replacingOccurrences(of: "Command exited with code ", with: "命令退出码 "), maxLength: 96)
        }
        if first.hasPrefix("Made ") && first.contains(" replacement") {
            let fileName = extractBasename(from: first)
            return fileName.map { "已修改 \($0)" } ?? truncate(first, maxLength: 96)
        }
        if first == "Created file." || first.hasPrefix("Created file") {
            return "已创建文件"
        }
        if first.hasPrefix("Showing lines ") {
            return "已读取文件内容"
        }
        if first.hasPrefix("Task:") || first.hasPrefix("Status:") {
            return "后台任务状态更新"
        }
        return truncate(stripMarkdown(lines.prefix(2).joined(separator: " ")), maxLength: 96)
    }

    public static func friendlyToolName(_ rawName: String) -> String {
        switch rawName {
        case "run_command", "Bash": return "执行命令"
        case "read_file", "Read", "view_file": return "读取文件"
        case "edit_file", "Edit", "replace_file_content", "multi_replace_file_content": return "编辑文件"
        case "write_file", "Write", "write_to_file": return "写入文件"
        case "Grep", "grep_search": return "代码搜索"
        case "Glob", "find_by_name": return "查找文件"
        case "search_web": return "联网搜索"
        case "invoke_subagent", "Agent": return "调用子代理"
        case "command_status": return "检查命令状态"
        default: return rawName
        }
    }

    private static func extractBasename(from line: String) -> String? {
        guard let range = line.range(of: #"/[^\s:]+"#, options: .regularExpression) else {
            return nil
        }
        let path = String(line[range])
        let base = URL(fileURLWithPath: path).lastPathComponent
        return base.isEmpty ? nil : base
    }
}
