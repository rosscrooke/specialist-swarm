import Foundation
import PigeonCore

/// Pure helpers used by the mailbox views (kept free of SwiftUI for testing).
public enum MailboxFormatting {
    static let locale = Locale(identifier: "fr_FR")

    /// Mail-style list date: today → "14:53", yesterday → "hier", else "05/12/2026".
    public static func listDate(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return time(date, calendar: calendar) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "hier"
        }
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "dd/MM/yyyy"
        return f.string(from: date)
    }

    /// "14:53"
    public static func time(_ date: Date, calendar: Calendar = .current) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    /// "1 message" / "12 messages"
    public static func messageCount(_ n: Int) -> String { n == 1 ? "1 message" : "\(n) messages" }

    /// action_log name → French label.
    public static func humanize(action: String) -> String {
        switch action {
        case "flag_important": "Marqué important"
        case "label_category": "Catégorisé"
        case "unsubscribe": "Désinscription"
        case "trash": "Mis à la corbeille"
        case "reject": "Refusé"
        default: action
        }
    }

    public static func title(of box: Mailbox) -> String {
        switch box {
        case .digest: "Résumé du jour"
        case .flagged: "Importants"
        case .needsReply: "À répondre"
        case .approvals: "À approuver"
        case .category(let c): c.label
        case .actions: "Journal"
        }
    }

    public static func symbol(of box: Mailbox) -> String {
        switch box {
        case .digest: "sun.horizon"
        case .flagged: "flag"
        case .needsReply: "arrowshape.turn.up.left"
        case .approvals: "checkmark.seal"
        case .category(let c): c.symbol
        case .actions: "list.bullet.rectangle"
        }
    }

    /// Row preview: decision summary if present, else the snippet.
    public static func preview(of mail: Mail) -> String {
        if let s = mail.decision?.summary, !s.isEmpty { return s }
        return mail.snippet
    }

    /// Markdown digest split into renderable blocks (paragraphs and bullets).
    public enum Block: Hashable, Sendable {
        case paragraph(String)
        case bullet(String)
        case heading(String)
    }

    public static func blocks(fromMarkdown text: String) -> [Block] {
        var out: [Block] = []
        var paragraph: [String] = []
        func flush() {
            if !paragraph.isEmpty { out.append(.paragraph(paragraph.joined(separator: " "))); paragraph = [] }
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                flush(); out.append(.bullet(String(line.dropFirst(2))))
            } else if line.hasPrefix("#") {
                flush(); out.append(.heading(line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)))
            } else {
                paragraph.append(line)
            }
        }
        flush()
        return out
    }

    public static func attributed(_ markdown: String) -> AttributedString {
        (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(markdown)
    }
}
