import Foundation

/// Cleans written text so a voice reads it naturally.
public enum SpeakableText {
    private static let replacements: [(String, String)] = [
        ("e.g.", "for example"), ("i.e.", "that is"), ("–", "-"), ("—", ", "), ("‑", "-"),
        ("“", "\""), ("”", "\""), ("‘", "'"), ("’", "'"), ("→", " to "), ("≥", " greater than or equal to "),
        ("≤", " less than or equal to "), ("≈", " approximately "), ("×", " times "), ("÷", " divided by "), ("=", " equals "),
        ("Δ", " delta "), ("π", " pi "), ("Σ", " sigma "), ("σ", " sigma "), ("μs", " microseconds "), ("µs", " microseconds "),
        ("Ω", " ohm "), ("²", " squared "), ("³", " cubed "), ("%", " percent "), ("&", " and "),
    ]

    public static func prepare(_ sentence: String) -> String {
        var text = sentence
        for (from, to) in replacements { text = text.replacingOccurrences(of: from, with: to) }
        text = text.replacing(/(\d)\s?(kHz|MHz|GHz|Hz|kB|KB|MB|ms|mV|kbps)\b/) { "\($0.1) \(Self.units[String($0.2)] ?? String($0.2))" }
        text = String(String.UnicodeScalarView(text.unicodeScalars.filter { scalar in
            !"*_`#|[]{}<>\\©♥".unicodeScalars.contains(scalar) && !(scalar.properties.isEmojiPresentation)
        }))
        text = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for mark in [",", ".", "!", "?", ";", ":", "।"] { text = text.replacingOccurrences(of: " \(mark)", with: mark) }
        guard let last = text.last, text.contains(where: { $0.isLetter || $0.isNumber }) else { return "" }
        if !".!?;:,'\")।".contains(last) { text += "." }
        return text.decomposedStringWithCompatibilityMapping
    }

    private static let units = [
        "kHz": "kilohertz", "MHz": "megahertz", "GHz": "gigahertz", "Hz": "hertz", "kB": "kilobytes", "KB": "kilobytes",
        "MB": "megabytes", "ms": "milliseconds", "mV": "millivolts", "kbps": "kilobits per second",
    ]
}
