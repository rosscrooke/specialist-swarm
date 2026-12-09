import Foundation
import PigeonCore

/// Pure helpers behind MessageView and ReplyPanel.
public enum MessageFormatting {
    /// Up to two uppercase initials from a display name, else the first letter of the address.
    public static func initials(name: String, address: String) -> String {
        let words = name.split(whereSeparator: { $0.isWhitespace || $0 == "-" || $0 == "." })
            .filter { $0.first?.isLetter == true }
        let letters = words.prefix(2).compactMap(\.first)
        if !letters.isEmpty { return String(letters).uppercased() }
        if let first = address.first(where: \.isLetter) { return String(first).uppercased() }
        return "?"
    }

    /// Priority as a 0–1 fraction, clamped.
    public static func priorityFraction(_ priority: Int) -> Double {
        min(max(Double(priority) / 100, 0), 1)
    }

    /// French flag labels shown in the "Analyse Pigeon" block, in display order.
    public static func flagLabels(for decision: Decision) -> [String] {
        var out: [String] = []
        if decision.flagToday { out.append("Important aujourd'hui") }
        if decision.needsReply { out.append("Réponse attendue") }
        if decision.deleteCandidate { out.append("Suppression proposée") }
        return out
    }

    /// "À : a, b" recipients line; nil when there is nobody.
    public static func recipientsLine(_ to: [String]) -> String? {
        to.isEmpty ? nil : "À : " + to.joined(separator: ", ")
    }

    /// Mail-like header date: time today, weekday this week, else a medium date with time.
    public static func headerDate(_ date: Date, now: Date = .now, calendar: Calendar = .current,
                                  locale: Locale = Locale(identifier: "fr_FR")) -> String {
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))
        if calendar.isDate(date, inSameDayAs: now) { return "Aujourd'hui à \(time)" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: y) {
            return "Hier à \(time)"
        }
        return date.formatted(Date.FormatStyle(date: .long, time: .shortened).locale(locale))
    }

    /// Trimmed composer text, or nil when there is nothing to send.
    public static func sendableText(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    public static let suggestions = [
        "Propose une réponse",
        "Réponds poliment que je décline",
        "Demande plus de détails",
        "Plus court",
    ]
}
