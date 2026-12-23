import RecallLibrary
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var removing: LibraryIndex.Document?

    var body: some View {
        Group {
            if model.documents.isEmpty, model.indexing == nil, model.indexProblems.isEmpty {
                ContentUnavailableView {
                    Label("No Textbooks Yet", systemImage: "books.vertical")
                } description: {
                    Text("Choose a folder of PDFs. Recall reads them on this Mac and never changes them.")
                } actions: {
                    Button("Choose Folder…") { model.isChoosingFolder = true }.buttonStyle(.borderedProminent)
                }
            } else {
                List {
                    ForEach(model.documents) { document in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(document.title)
                            Text(detail(for: document)).font(.callout).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        .contextMenu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([document.url]) }
                            Button("Remove from Library…", role: .destructive) { removing = document }
                        }
                    }
                    if !model.indexProblems.isEmpty {
                        Section("Couldn’t Be Added") {
                            ForEach(model.indexProblems, id: \.self) { Text($0).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let progress = model.indexing {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Reading “\(progress.title)”").lineLimit(1)
                    ProgressView(value: Double(progress.page), total: Double(max(progress.pageCount, 1)))
                }
                .padding(16)
                .frame(maxWidth: 420)
                .background(.regularMaterial, in: .rect(cornerRadius: 14))
                .padding(16)
            }
        }
        .navigationTitle("Library")
        .navigationSubtitle(model.folder?.lastPathComponent ?? "")
        .toolbar {
            Button("Check for New Books", systemImage: "arrow.clockwise") { model.indexFolder() }
                .disabled(model.folder == nil || model.indexing != nil)
                .help("Check the folder for new books")
            Button("Choose Folder", systemImage: "folder.badge.plus") { model.isChoosingFolder = true }
                .help("Choose a textbook folder")
        }
        .confirmationDialog("Remove “\(removing?.title ?? "")” from Recall?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { document in
            Button("Remove", role: .destructive) { Task { await model.remove(document) } }
        } message: { _ in Text("The PDF stays in your folder.") }
    }

    private func detail(for document: LibraryIndex.Document) -> String {
        if document.searchablePages == 0 { return "\(document.pageCount) pages. Scanned, so it can’t be searched yet." }
        let missing = document.pageCount - document.searchablePages
        return missing == 0 ? "\(document.pageCount) pages" : "\(document.pageCount) pages, \(missing) without readable text"
    }
}
