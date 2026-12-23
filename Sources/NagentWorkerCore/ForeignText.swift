import Foundation

/// Text nagent did not write: a task, a caller's input, a model's reason, an
/// error. The only way to a string goes through the neutralizing below, so
/// that it cannot be drawn raw by mistake (detailed design §7.4).
public struct ForeignText: Decodable, Equatable, Hashable, Sendable {
    private let text: String
    /// Where it comes from: task, caller, evaluator, child, operator, runbook, error.
    public let from: String

    public init(untrusted text: String, from: String) {
        self.text = text
        self.from = from
    }

    /// Lines longer than this are split, so that one line does not have to be
    /// laid out as a whole.
    public static let lineLimit = 2000

    /// For a place that shows one line: line breaks and tabs become marks.
    public var oneLine: String {
        String(String.UnicodeScalarView(neutralized().flatMap { scalar -> [Unicode.Scalar] in
            switch scalar {
            case "\n": return ["⏎"]
            case "\t": return ["⇥"]
            default: return [scalar]
            }
        }))
    }

    /// The whole text, line by line. Nothing is cut.
    public var lines: [String] {
        var out: [String] = []
        for line in String(String.UnicodeScalarView(neutralized())).split(separator: "\n", omittingEmptySubsequences: false) {
            var rest = line[...]
            while rest.count > Self.lineLimit {
                let end = rest.index(rest.startIndex, offsetBy: Self.lineLimit)
                out.append(String(rest[..<end]))
                rest = rest[end...]
            }
            out.append(String(rest))
        }
        return out
    }

    /// How many characters stay although they cannot be seen, without those
    /// that emoji are ordinarily written with. Each could carry a value that
    /// a model reads and its approver does not see.
    public var invisibleCount: Int { neutralizing().invisible }

    private func neutralized() -> [Unicode.Scalar] { neutralizing().text }

    private func neutralizing() -> (text: [Unicode.Scalar], invisible: Int) {
        var invisible = 0
        let input = Array(text.unicodeScalars)
        var out: [Unicode.Scalar] = []
        out.reserveCapacity(input.count)
        var i = 0
        while i < input.count {
            let scalar = input[i]
            if scalar == "\r" {
                out.append("\n")
                i += i + 1 < input.count && input[i + 1] == "\n" ? 2 : 1
                continue
            }
            let before = i > 0 ? input[i - 1] : nil
            let after = i + 1 < input.count ? input[i + 1] : nil
            if Self.isPlain(scalar) {
                out.append(scalar)
            } else if Self.isExcepted(scalar, before: before, after: after) {
                out.append(scalar)
                if !Self.isOrdinaryEmoji(scalar, before: before, after: after) { invisible += 1 }
            } else {
                let hex = String(scalar.value, radix: 16, uppercase: true)
                out.append(contentsOf: "⟨U+\(String(repeating: "0", count: max(0, 4 - hex.count)))\(hex)⟩".unicodeScalars)
            }
            i += 1
        }
        return (out, invisible)
    }

    /// Of the excepted uses, those every emoji keyboard types. After an emoji
    /// of the later planes that is a picture by itself, U+FE0F has no use.
    /// Whether two emoji are joined can hide one bit for each emoji that is
    /// seen: too little to carry a text unnoticed.
    private static func isOrdinaryEmoji(_ s: Unicode.Scalar, before: Unicode.Scalar?, after: Unicode.Scalar?) -> Bool {
        if s.value == 0x200D { return true }
        guard s.value == 0xFE0F, let before else { return false }
        if before.isASCII { return after?.value == 0x20E3 }
        return before.value <= 0xFFFF || !before.properties.isEmojiPresentation
    }

    private static func isPlain(_ s: Unicode.Scalar) -> Bool {
        if s == "\n" || s == "\t" { return true }
        if s.properties.isDefaultIgnorableCodePoint { return false }
        switch s.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .unassigned, .surrogate: return false
        default: return true
        }
    }

    /// The three uses that writing needs: the shape of an emoji, emoji joined
    /// into one, and one variant of a Han character.
    private static func isExcepted(_ s: Unicode.Scalar, before: Unicode.Scalar?, after: Unicode.Scalar?) -> Bool {
        guard let before else { return false }
        switch s.value {
        case 0xFE0E, 0xFE0F:
            return before.properties.isEmoji
        case 0x200D:
            let joins = before.properties.isEmojiPresentation || before.value == 0xFE0F || before.properties.isEmojiModifier
                || (before.properties.isEmoji && before.value > 0xFF)
            return joins && (after.map { $0.properties.isEmoji && $0.value > 0xFF } ?? false)
        case 0xE0100...0xE01EF:
            return before.properties.isIdeographic
        default:
            return false
        }
    }
}
