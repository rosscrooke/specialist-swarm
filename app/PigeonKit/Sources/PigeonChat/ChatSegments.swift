import Foundation
import PigeonCore

/// A piece of an agent message: Markdown prose or a parsed ```pigeon-triage block.
public enum ChatSegment: Hashable, Sendable {
    case markdown(String)
    case triage([MailItem])
    /// Opening fence seen but not closed yet (message still streaming).
    case triagePending
}

public enum ChatSegmenter {
    static let fence = "```pigeon-triage"

    /// Splits `text` into Markdown and triage segments. Pure; empty Markdown runs are dropped.
    public static func segments(of text: String) -> [ChatSegment] {
        var result: [ChatSegment] = []
        var rest = Substring(text)
        func appendMarkdown(_ s: Substring) {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { result.append(.markdown(trimmed)) }
        }
        while let start = rest.range(of: fence) {
            appendMarkdown(rest[..<start.lowerBound])
            let after = rest[start.upperBound...]
            guard let end = after.range(of: "```") else {
                result.append(.triagePending)
                return result
            }
            let block = String(rest[start.lowerBound..<end.upperBound])
            let items = TriageParser.mailItems(in: block)
            if !items.isEmpty { result.append(.triage(items)) }
            rest = after[end.upperBound...]
        }
        appendMarkdown(rest)
        return result
    }

    /// "4 mails triés · 1 à répondre · 1 à relire…"
    public static func summary(of items: [MailItem]) -> String {
        var parts = ["\(items.count) mail\(items.count > 1 ? "s" : "") trié\(items.count > 1 ? "s" : "")"]
        for action in TriageAction.allCases {
            let n = items.filter { $0.action == action }.count
            guard n > 0 else { continue }
            parts.append("\(n) \(label(action))")
        }
        return parts.joined(separator: " · ")
    }

    static func label(_ action: TriageAction) -> String {
        switch action {
        case .reply: "à répondre"
        case .review: "à relire"
        case .archive: "à archiver"
        case .delete: "à supprimer"
        case .other: "autre"
        }
    }
}

/// Minimal block-level Markdown: headers, bullet/ordered lists, fenced code, paragraphs.
public enum MarkdownBlock: Hashable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullet(String)
    case ordered(number: String, text: String)
    case code(String)
}

public enum MarkdownBlockParser {
    public static func blocks(of text: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var code: [String]?
        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }
        for raw in text.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let c = code { blocks.append(.code(c.joined(separator: "\n"))); code = nil }
                else { flush(); code = [] }
                continue
            }
            if code != nil { code!.append(raw); continue }
            if line.isEmpty { flush(); continue }
            if let h = heading(line) { flush(); blocks.append(h); continue }
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                flush(); blocks.append(.bullet(String(line.dropFirst(2)))); continue
            }
            if let dot = line.firstIndex(where: { $0 == "." || $0 == ")" }),
               !line[..<dot].isEmpty, line[..<dot].allSatisfy(\.isNumber),
               line[line.index(after: dot)...].hasPrefix(" ") {
                flush()
                blocks.append(.ordered(number: String(line[..<dot]),
                                       text: String(line[line.index(dot, offsetBy: 2)...])))
                continue
            }
            paragraph.append(line)
        }
        if let c = code { blocks.append(.code(c.joined(separator: "\n"))) }
        flush()
        return blocks
    }

    private static func heading(_ line: String) -> MarkdownBlock? {
        let hashes = line.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes), line.dropFirst(hashes).hasPrefix(" ") else { return nil }
        return .heading(level: hashes, text: String(line.dropFirst(hashes + 1)))
    }
}
