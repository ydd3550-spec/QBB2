import Foundation

/// QBB2-18 (TryBox hero): the short awards line shown with a laurel above the title logo ("4 جوائز",
/// "15 جائزة و 12 ترشيحاً", "فاز بـ 3 أوسكار"), built from Cinemeta's English awards sentence
/// ("Won 4 Oscars. 152 wins & 345 nominations total"). Nil when there is nothing to say.
public enum AwardsLine {
    public struct Parsed: Equatable, Sendable {
        public var oscars = 0
        public var emmys = 0
        public var wins = 0
        public var nominations = 0
        public var oscarNominated = 0
    }

    public static func parse(_ text: String?) -> Parsed? {
        guard let text, !text.isEmpty, text != "N/A" else { return nil }
        var p = Parsed()
        let lower = text.lowercased()
        func number(before word: String) -> Int {
            guard let r = lower.range(of: word) else { return 0 }
            let head = lower[..<r.lowerBound].trimmingCharacters(in: .whitespaces)
            let digits = head.reversed().prefix { $0.isNumber }
            return Int(String(digits.reversed())) ?? 0
        }
        if lower.contains("won") {
            p.oscars = number(before: " oscar")
            p.emmys = number(before: " primetime emmy")
        } else if lower.contains("nominated for") {
            p.oscarNominated = number(before: " oscar")
        }
        p.wins = number(before: " win")
        p.nominations = number(before: " nomination")
        if p.wins == 0, p.nominations == 0, p.oscars == 0, p.emmys == 0, p.oscarNominated == 0 { return nil }
        return p
    }

    /// The line in Arabic (arabic == true) or English.
    public static func line(_ text: String?, arabic: Bool) -> String? {
        guard let p = parse(text) else { return nil }
        if arabic {
            if p.oscars > 0 { return "فاز بـ \(p.oscars) أوسكار" }
            if p.emmys > 0 { return "فاز بـ \(p.emmys) إيمي" }
            var parts: [String] = []
            if p.wins > 0 { parts.append(count(p.wins, one: "جائزة واحدة", two: "جائزتان", few: "جوائز", many: "جائزة")) }
            if p.nominations > 0 { parts.append(count(p.nominations, one: "ترشيح واحد", two: "ترشيحان", few: "ترشيحات", many: "ترشيحاً")) }
            if parts.isEmpty, p.oscarNominated > 0 { return "مرشح لـ \(p.oscarNominated) أوسكار" }
            return parts.isEmpty ? nil : parts.joined(separator: " و ")
        }
        if p.oscars > 0 { return "Won \(p.oscars) Oscar\(p.oscars == 1 ? "" : "s")" }
        if p.emmys > 0 { return "Won \(p.emmys) Emmy\(p.emmys == 1 ? "" : "s")" }
        var parts: [String] = []
        if p.wins > 0 { parts.append("\(p.wins) win\(p.wins == 1 ? "" : "s")") }
        if p.nominations > 0 { parts.append("\(p.nominations) nomination\(p.nominations == 1 ? "" : "s")") }
        if parts.isEmpty, p.oscarNominated > 0 { return "Nominated for \(p.oscarNominated) Oscar\(p.oscarNominated == 1 ? "" : "s")" }
        return parts.isEmpty ? nil : parts.joined(separator: " & ")
    }

    /// Arabic counted noun: 1 and 2 have their own words, 3-10 the plural, 11+ the singular accusative.
    static func count(_ n: Int, one: String, two: String, few: String, many: String) -> String {
        switch n {
        case 1: return one
        case 2: return two
        case 3...10: return "\(n) \(few)"
        default: return "\(n) \(many)"
        }
    }
}
