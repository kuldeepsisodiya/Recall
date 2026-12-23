import PDFKit
import RecallCore
import SwiftUI

/// The cited book page with the passage marked.
struct SourcePanel: View {
    @Environment(AppModel.self) private var model
    let source: AppModel.OpenSource

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(source.passage.documentTitle).font(.headline).lineLimit(1).help(source.passage.documentTitle)
                    Text("Page \(source.passage.displayPage)").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close", systemImage: "xmark") { model.source = nil }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Close source")
            }
            .padding(12)
            PDFPageView(url: source.url, passage: source.passage)
        }
    }
}

private struct PDFPageView: NSViewRepresentable {
    let url: URL
    let passage: SourcePassage

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePage
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        guard context.coordinator.shown != passage else { return }
        context.coordinator.shown = passage
        if view.document?.documentURL != url { view.document = PDFDocument(url: url) }
        guard let page = view.document?.page(at: passage.pageIndex) else { return }
        view.go(to: page)
        guard let selection = Self.selection(of: passage.text, on: page) else { return view.highlightedSelections = nil }
        selection.color = .systemYellow.withAlphaComponent(0.45)
        view.highlightedSelections = [selection]
        view.go(to: selection)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var shown: SourcePassage? }

    /// Passages are stored with tidied spacing, so match by words rather than exact text.
    static func selection(of text: String, on page: PDFPage) -> PDFSelection? {
        guard let content = page.string else { return nil }
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        func find(_ starts: some Sequence<Int>) -> NSRange? {
            for start in starts where start >= 0 && start + 5 <= words.count {
                let pattern = words[start..<start + 5].map(NSRegularExpression.escapedPattern).joined(separator: "\\s+")
                let match = try? NSRegularExpression(pattern: pattern).firstMatch(in: content, range: NSRange(content.startIndex..., in: content))
                if let match { return match.range }
            }
            return nil
        }
        guard let first = find(0..<min(words.count, 40)) else { return nil }
        let last = find(stride(from: words.count - 5, through: max(words.count - 45, 0), by: -1)) ?? first
        return page.selection(for: last.location >= first.location ? NSUnionRange(first, last) : first)
    }
}
