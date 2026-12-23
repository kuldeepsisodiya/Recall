import Foundation

/// A passage from the student's own library, offered to the tutor as evidence.
public struct SourcePassage: Sendable, Identifiable, Hashable {
    public var id: Int64
    public var documentID: String
    public var documentTitle: String
    /// Zero-based page position in the PDF.
    public var pageIndex: Int
    /// The page number printed in the book, when the PDF provides one.
    public var pageLabel: String?
    public var text: String

    public init(id: Int64, documentID: String, documentTitle: String, pageIndex: Int, pageLabel: String?, text: String) {
        self.id = id
        self.documentID = documentID
        self.documentTitle = documentTitle
        self.pageIndex = pageIndex
        self.pageLabel = pageLabel
        self.text = text
    }

    public var displayPage: String { pageLabel ?? String(pageIndex + 1) }
}

/// Separates `[S1]` markers from streamed prose. The model can only point at passages it was
/// given; page numbers always come from the index, and unknown markers are dropped.
public struct CitationFilter: Sendable {
    public struct Output: Sendable, Equatable {
        public var text = ""
        public var citations: [Int] = []
    }

    private let sourceCount: Int
    private var held = ""

    public init(sourceCount: Int) { self.sourceCount = sourceCount }

    public mutating func append(_ text: String) -> Output {
        var output = Output()
        for character in text {
            if held.isEmpty {
                if character == "[" { held = "[" } else { output.text.append(character) }
            } else {
                held.append(character)
                if character == "]" {
                    resolve(into: &output)
                } else if !Self.canContinue(held) {
                    output.text += held
                    held = ""
                }
            }
        }
        return output
    }

    public mutating func finish() -> Output {
        defer { held = "" }
        // A cut-off marker such as "[S1" is noise; other brackets are real text.
        return Output(text: held.hasPrefix("[S") ? "" : held)
    }

    private mutating func resolve(into output: inout Output) {
        for part in held.dropFirst().dropLast().split(separator: ",") {
            let label = part.trimmingCharacters(in: .whitespaces)
            if label.hasPrefix("S"), let number = Int(label.dropFirst()), (1...max(sourceCount, 1)).contains(number), sourceCount > 0 {
                output.citations.append(number)
            }
        }
        held = ""
    }

    /// True while the held text could still become `[S1]` or `[S1, S2]`.
    private static func canContinue(_ text: String) -> Bool {
        let body = text.dropFirst()
        guard body.count <= 24, body.first == "S" else { return false }
        return body.allSatisfy { $0 == "S" || $0 == "," || $0 == " " || ("0"..."9").contains($0) }
    }
}
