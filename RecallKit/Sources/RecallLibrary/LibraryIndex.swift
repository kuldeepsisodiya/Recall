import CryptoKit
import Foundation
import GRDB
import PDFKit
import RecallCore

/// Full-text index of the student's books. Only this Mac ever sees the whole text.
public actor LibraryIndex {
    public struct Progress: Sendable, Equatable {
        public var title: String
        public var page: Int
        public var pageCount: Int
    }

    public struct Summary: Sendable, Equatable {
        public var pages: Int
        public var passages: Int
        /// Pages with no usable text layer, which need OCR.
        public var pagesWithoutText: [Int]
        public var alreadyIndexed: Bool
    }

    public struct Document: Sendable, Equatable, Identifiable {
        public var id: String
        public var title: String
        public var url: URL
        public var pageCount: Int
        /// Pages with searchable text. Fewer than `pageCount` means some are scans or blank.
        public var searchablePages: Int
    }

    public enum IndexError: LocalizedError, Sendable, Equatable {
        case unreadable, locked, tooLarge

        public var errorDescription: String? {
            switch self {
            case .unreadable: "This PDF couldn’t be opened."
            case .locked: "This PDF is password-protected."
            case .tooLarge: "This PDF is too large to index."
            }
        }
    }

    private static let maximumBytes = 1_000_000_000
    private static let maximumPages = 10_000
    private let database: DatabaseQueue
    private var matcher: SoundMatcher?

    /// Pass nil for an in-memory index.
    public init(url: URL?) throws {
        if let url {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            database = try DatabaseQueue(path: url.path)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } else {
            database = try DatabaseQueue()
        }
        try Self.migrator.migrate(database)
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("library-v1") { db in
            try db.execute(sql: """
                CREATE TABLE document (
                    id TEXT PRIMARY KEY, title TEXT NOT NULL, path TEXT NOT NULL,
                    pageCount INTEGER NOT NULL, indexedAt REAL NOT NULL);
                CREATE TABLE passage (
                    id INTEGER PRIMARY KEY,
                    documentID TEXT NOT NULL REFERENCES document(id) ON DELETE CASCADE,
                    pageIndex INTEGER NOT NULL, pageLabel TEXT, text TEXT NOT NULL);
                CREATE INDEX passage_document ON passage(documentID, pageIndex);
                CREATE VIRTUAL TABLE passage_fts USING fts5(
                    text, content='passage', content_rowid='id', tokenize='porter unicode61 remove_diacritics 0');
                CREATE TRIGGER passage_insert AFTER INSERT ON passage BEGIN
                    INSERT INTO passage_fts(rowid, text) VALUES (new.id, new.text);
                END;
                CREATE TRIGGER passage_delete AFTER DELETE ON passage BEGIN
                    INSERT INTO passage_fts(passage_fts, rowid, text) VALUES ('delete', old.id, old.text);
                END;
                """)
        }
        return migrator
    }

    /// The same file content is indexed once, whatever it's called.
    @discardableResult
    public func add(_ url: URL, progress: (@Sendable (Progress) -> Void)? = nil) throws -> Summary {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= Self.maximumBytes else { throw IndexError.tooLarge }
        let id = try Self.fingerprint(of: url)
        if let pages = try database.read({ try Int.fetchOne($0, sql: "SELECT pageCount FROM document WHERE id = ?", arguments: [id]) }) {
            // The file may have been moved or renamed since.
            try database.write { try $0.execute(sql: "UPDATE document SET path = ? WHERE id = ?", arguments: [url.path, id]) }
            return Summary(pages: pages, passages: 0, pagesWithoutText: [], alreadyIndexed: true)
        }
        guard let pdf = PDFDocument(url: url) else { throw IndexError.unreadable }
        guard !pdf.isLocked else { throw IndexError.locked }
        guard pdf.pageCount <= Self.maximumPages else { throw IndexError.tooLarge }

        let title = url.deletingPathExtension().lastPathComponent
        var summary = Summary(pages: pdf.pageCount, passages: 0, pagesWithoutText: [], alreadyIndexed: false)
        var rows: [(page: Int, label: String?, text: String)] = []
        for index in 0..<pdf.pageCount {
            try Task.checkCancellation()
            autoreleasepool {
                let page = pdf.page(at: index)
                let passages = PageChunker.passages(from: page?.string ?? "")
                if passages.isEmpty { summary.pagesWithoutText.append(index) }
                rows += passages.map { (index, page?.label, $0) }
            }
            if index.isMultiple(of: 10) { progress?(Progress(title: title, page: index + 1, pageCount: pdf.pageCount)) }
        }
        summary.passages = rows.count
        matcher = nil
        try database.write { db in
            try db.execute(sql: "INSERT INTO document VALUES (?, ?, ?, ?, ?)",
                           arguments: [id, title, url.path, pdf.pageCount, Date().timeIntervalSince1970])
            let insert = try db.makeStatement(sql: "INSERT INTO passage (documentID, pageIndex, pageLabel, text) VALUES (?, ?, ?, ?)")
            for row in rows { try insert.execute(arguments: [id, row.page, row.label, row.text]) }
        }
        return summary
    }

    /// Best passages for a question, at most one per page.
    public func search(_ question: String, limit: Int = 5) throws -> [SourcePassage] {
        let terms = QueryTerms.extract(from: question)
        guard !terms.isEmpty else { return [] }
        let pattern = terms.map { "\"\($0)\"" }.joined(separator: " OR ")
        let candidates = try database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT p.id, p.documentID, d.title, p.pageIndex, p.pageLabel, p.text
                FROM passage_fts f JOIN passage p ON p.id = f.rowid JOIN document d ON d.id = p.documentID
                WHERE passage_fts MATCH ? ORDER BY bm25(passage_fts) LIMIT ?
                """, arguments: [pattern, limit * 8]).map {
                SourcePassage(id: $0[0], documentID: $0[1], documentTitle: $0[2], pageIndex: $0[3], pageLabel: $0[4], text: $0[5])
            }
        }
        var pages = Set<String>()
        return Array(PassageRanker.rank(candidates, terms: terms).filter { pages.insert("\($0.documentID)#\($0.pageIndex)").inserted }.prefix(limit))
    }

    public func spokenHints(for question: String) throws -> SpokenHints {
        let current = try matcher ?? SoundMatcher(texts: database.read { try String.fetchAll($0, sql: "SELECT text FROM passage") })
        matcher = current
        return current.hints(for: question)
    }

    public func documents() throws -> [Document] {
        try database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT d.id, d.title, d.path, d.pageCount, COUNT(DISTINCT p.pageIndex)
                FROM document d LEFT JOIN passage p ON p.documentID = d.id GROUP BY d.id ORDER BY d.title COLLATE NOCASE
                """).map { Document(id: $0[0], title: $0[1], url: URL(filePath: $0[2]), pageCount: $0[3], searchablePages: $0[4]) }
        }
    }

    /// Forgets a document. The file itself isn't touched.
    public func remove(_ documentID: String) throws {
        matcher = nil
        try database.write { try $0.execute(sql: "DELETE FROM document WHERE id = ?", arguments: [documentID]) }
    }

    public func location(of documentID: String) throws -> URL? {
        try database.read { try String.fetchOne($0, sql: "SELECT path FROM document WHERE id = ?", arguments: [documentID]) }
            .map { URL(filePath: $0) }
    }

    private static func fingerprint(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
