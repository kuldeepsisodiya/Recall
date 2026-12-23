#!/usr/bin/env python3
"""Reference library: extract each page once, cache it, and return only the pages a question needs."""
import argparse
import html
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from collections import Counter
from pathlib import Path
from xml.etree import ElementTree

sys.path.insert(0, str(Path(__file__).resolve().parent))
from store import HOME, clip, connect, fail, terms, words  # noqa: E402

KINDS = ["book", "notes", "paper", "assignment", "syllabus"]
IMAGES = {".png", ".jpg", ".jpeg", ".heic", ".tiff"}
TEXT = {".txt", ".md", ".html", ".htm"}
SUPPORTED = {".pdf", ".docx", ".pptx"} | IMAGES | TEXT
MAX_BYTES = 600 * 1024 * 1024
MAX_XML = 60 * 1024 * 1024
MAX_PAGES = 6000
AUTO_OCR = 30
MAC_HELPER = Path(__file__).resolve().parent / "mac_pdf.js"

SCHEMA = """
CREATE TABLE IF NOT EXISTS folder(path TEXT PRIMARY KEY, subject TEXT, kind TEXT);
CREATE TABLE IF NOT EXISTS doc(
  id INTEGER PRIMARY KEY, path TEXT UNIQUE, title TEXT, subject TEXT, kind TEXT, unit TEXT,
  preferred INTEGER DEFAULT 0, pages INTEGER, size INTEGER, mtime REAL);
CREATE TABLE IF NOT EXISTS page(
  doc INTEGER, number INTEGER, printed TEXT, text TEXT, ocr INTEGER DEFAULT 0, PRIMARY KEY(doc, number));
CREATE VIRTUAL TABLE IF NOT EXISTS passage USING fts5(
  heading, text, doc UNINDEXED, number UNINDEXED,
  tokenize = "porter unicode61 remove_diacritics 0 categories 'L* N* Co Mn Mc'");
"""


# --- Extraction -------------------------------------------------------------

def run(command, timeout=600):
    result = subprocess.run(command, capture_output=True, timeout=timeout)
    if result.returncode:
        raise RuntimeError(result.stderr.decode("utf-8", "replace").strip()[-200:] or "command failed")
    return result.stdout.decode("utf-8", "replace")


def mac(*arguments):
    if sys.platform != "darwin":
        raise RuntimeError("needs macOS, or install poppler (pdftotext, pdftoppm)")
    return run(["osascript", "-l", "JavaScript", str(MAC_HELPER)] + [str(a) for a in arguments])


def pdf_pages(path):
    if shutil.which("pdftotext"):
        pages = run(["pdftotext", "-enc", "UTF-8", str(path), "-"]).split("\f")
        return pages[:-1] if pages and not pages[-1].strip() else pages
    if sys.platform == "darwin":
        return json.loads(mac("text", path))
    try:
        import pypdf
    except ImportError:
        raise RuntimeError("no PDF reader found; install poppler or pypdf")
    return [page.extract_text() or "" for page in pypdf.PdfReader(str(path)).pages]


def xml_text(archive, name, paragraph, text):
    if archive.getinfo(name).file_size > MAX_XML:
        raise RuntimeError("document part is too large")
    data = archive.read(name)
    if b"<!DOCTYPE" in data[:2000] or b"<!ENTITY" in data[:2000]:
        raise RuntimeError("document contains unsupported XML")
    lines = []
    for block in ElementTree.fromstring(data).iter(paragraph):
        line = "".join(node.text or "" for node in block.iter(text)).strip()
        if line:
            lines.append(line)
    return lines


def split_parts(lines, limit=2500):
    parts, current = [], []
    for line in lines:
        current.append(line)
        if sum(map(len, current)) > limit:
            parts.append("\n".join(current))
            current = []
    if current or not parts:
        parts.append("\n".join(current))
    return parts


def extract(path):
    """Return (unit name, list of page texts)."""
    suffix = path.suffix.lower()
    if suffix == ".pdf":
        return "page", pdf_pages(path)
    if suffix == ".pptx":
        ns = "{http://schemas.openxmlformats.org/drawingml/2006/main}"
        with zipfile.ZipFile(path) as archive:
            slides = [n for n in archive.namelist() if re.fullmatch(r"ppt/slides/slide\d+\.xml", n)]
            slides.sort(key=lambda n: int(re.findall(r"\d+", n)[0]))
            return "slide", ["\n".join(xml_text(archive, n, ns + "p", ns + "t")) for n in slides]
    if suffix == ".docx":
        ns = "{http://schemas.openxmlformats.org/wordprocessingml/2006/main}"
        with zipfile.ZipFile(path) as archive:
            return "part", split_parts(xml_text(archive, "word/document.xml", ns + "p", ns + "t"))
    if suffix in IMAGES:
        return "image", [""]
    raw = path.read_text("utf-8", "replace")
    if suffix in (".html", ".htm"):
        raw = re.sub(r"(?is)<(script|style|svg)\b.*?</\1>", " ", raw)
        raw = html.unescape(re.sub(r"(?s)<[^>]+>", "\n", raw))
    return "part", split_parts([line.strip() for line in raw.splitlines() if line.strip()])


def printed_numbers(pages):
    """Find printed page numbers that advance in step with the PDF, so a stray number is never trusted."""
    candidates = []
    for index, text in enumerate(pages, 1):
        lines = [line.strip() for line in text.splitlines() if line.strip()]
        found = set()
        for line in lines[:8] + lines[-3:]:
            for match in re.findall(r"^(\d{1,4})\b|\b(\d{1,4})$", line):
                found.add(int(match[0] or match[1]))
        candidates.append({index - number for number in found if number > 0})
    votes = Counter(offset for offsets in candidates for offset in offsets)
    labels = []
    for index, offsets in enumerate(candidates):
        near = Counter(o for other in candidates[max(0, index - 12):index + 13] for o in other)
        label = None
        if near:
            offset, count = max(near.items(), key=lambda item: (item[1], votes[item[0]]))
            if count >= 5 and index + 1 - offset > 0:
                label = str(index + 1 - offset)
        labels.append(label)
    # A numbering that holds for only a few pages is a coincidence (years, tables, front matter).
    offsets = [index - int(label) if label else None for index, label in enumerate(labels, 1)]
    return [label if offsets.count(offset) >= 10 else None for label, offset in zip(labels, offsets)]


def running_headers(pages):
    """Lines repeated at the top or bottom of many pages, ignoring their numbers."""
    seen = Counter()
    for text in pages:
        lines = [line.strip() for line in text.splitlines() if line.strip()]
        seen.update({re.sub(r"\d+", "#", line) for line in lines[:8] + lines[-3:]})
    return {line for line, count in seen.items() if count >= 6}


def body(text, headers):
    """Page text without running headers and lone page numbers, for searching only."""
    lines = text.splitlines()
    edge = {i for i, line in enumerate(lines) if line.strip()}
    edge = set(sorted(edge)[:8] + sorted(edge)[-3:])
    return "\n".join(line for i, line in enumerate(lines)
                     if i not in edge or re.sub(r"\d+", "#", line.strip()) not in headers)


HEADING = re.compile(r"^(?:\d+(?:\.\d+)*(?:[-–]\d+)?[.)]?\s+[A-Z]|(?i:unit|chapter|module|experiment|section)\b)")


def headings(text):
    """Section titles such as '6.3-2 The Huffman Coding Algorithm'."""
    found = []
    for line in text.splitlines():
        line = line.strip()
        letters = [c for c in line if c.isalpha()]
        if not 4 <= len(line) <= 90 or len(letters) < 4 or line[-1] in ".,;:?" or "=" in line:
            continue
        long_words = [w for w in re.findall(r"[^\W\d_]+", line) if len(w) > 3]
        if sum(w[0].isupper() for w in long_words) * 2 < len(long_words) or not long_words:
            continue
        numbered = HEADING.match(line)
        capitals = line.isupper() and len(letters) / len(line) > 0.7
        if numbered or capitals:
            found.append(line)
    return " / ".join(found[:12])


def chunks(text, size=1200, overlap=150):
    text = re.sub(r"(\w)-\n(\w)", r"\1\2", text)
    text = re.sub(r"\s+", " ", text).strip()
    start = 0
    while start < len(text):
        end = min(len(text), start + size)
        if end < len(text):
            space = text.rfind(" ", start + size // 2, end)
            end = space if space > 0 else end
        yield text[start:end]
        if end == len(text):
            break
        start = max(end - overlap, start + 1)


def render(path, number, target):
    if path.suffix.lower() in IMAGES:
        shutil.copyfile(path, target)
    elif shutil.which("pdftoppm"):
        run(["pdftoppm", "-f", str(number), "-l", str(number), "-r", "150", "-png", "-singlefile",
             str(path), str(target.with_suffix(""))])
    else:
        mac("render", path, number, target)


# --- Index ------------------------------------------------------------------

def save_page(db, doc, number, text, printed=None, ocr=0, headers=frozenset()):
    db.execute("DELETE FROM passage WHERE doc=? AND number=?", (doc, number))
    db.execute("INSERT OR REPLACE INTO page VALUES(?,?,?,?,?)", (doc, number, printed, text, ocr))
    clean = body(text, headers)
    # A heading belongs to the passage it appears in, not to the whole page.
    titles = headings(clean).split(" / ")
    db.executemany("INSERT INTO passage(heading,text,doc,number) VALUES(?,?,?,?)", [
        (" / ".join(t for t in titles if t and re.sub(r"\s+", " ", t) in chunk), chunk, doc, number)
        for chunk in chunks(clean)])


def drop(db, doc):
    for table in ("passage", "page"):
        db.execute(f"DELETE FROM {table} WHERE doc=?", (doc,))
    db.execute("DELETE FROM doc WHERE id=?", (doc,))


def title_of(path):
    name = re.sub(r"[_\s]+", " ", path.stem)
    name = re.sub(r"\b[0-9a-f]{8}-?(?:[0-9a-f]{4}-?){3}[0-9a-f]{12}\b", "", name)
    return re.sub(r"\s+", " ", name).strip(" -") or path.stem


def index_file(db, path, subject, kind):
    """Returns 'new', 'unchanged' or raises. Settings chosen by the student survive a re-index."""
    stat = path.stat()
    old = db.execute("SELECT * FROM doc WHERE path=?", (str(path),)).fetchone()
    if old and old["size"] == stat.st_size and old["mtime"] == stat.st_mtime:
        db.execute("UPDATE doc SET subject=COALESCE(?,subject), kind=COALESCE(?,kind) WHERE id=?",
                   (subject, kind, old["id"]))
        return "unchanged"
    if stat.st_size > MAX_BYTES:
        raise RuntimeError("file is over 600 MB")
    unit, pages = extract(path)
    if len(pages) > MAX_PAGES:
        raise RuntimeError(f"more than {MAX_PAGES} pages")
    keep = dict(old) if old else {}
    if old:
        drop(db, old["id"])
    doc = db.execute(
        "INSERT INTO doc(path,title,subject,kind,unit,preferred,pages,size,mtime) VALUES(?,?,?,?,?,?,?,?,?)",
        (str(path), keep.get("title") or title_of(path), subject or keep.get("subject"),
         kind or keep.get("kind") or "notes", unit, keep.get("preferred", 0), len(pages),
         stat.st_size, stat.st_mtime)).lastrowid
    labels = printed_numbers(pages) if unit == "page" else [None] * len(pages)
    headers = running_headers(pages) if unit in ("page", "slide") else frozenset()
    for number, (text, label) in enumerate(zip(pages, labels), 1):
        save_page(db, doc, number, text, label, headers=headers)
    missing = empty_pages(db, doc)
    if missing and len(missing) <= AUTO_OCR and unit in ("page", "image") and sys.platform == "darwin":
        try:
            recognise(db, doc, missing)
        except RuntimeError as error:
            print(f"  text recognition skipped for {path.name}: {error}")
    return "new"


def empty_pages(db, doc):
    return [r["number"] for r in db.execute(
        "SELECT number FROM page WHERE doc=? AND ocr=0 AND length(trim(text))<40 ORDER BY number", (doc,))]


def recognise(db, doc, numbers):
    row = db.execute("SELECT * FROM doc WHERE id=?", (doc,)).fetchone()
    for start in range(0, len(numbers), 10):
        batch = numbers[start:start + 10]
        with tempfile.TemporaryDirectory() as folder:
            files = [Path(folder) / f"{n}.png" for n in batch]
            for number, file in zip(batch, files):
                render(Path(row["path"]), number, file)
            try:
                texts = json.loads(mac("ocr", *files))
            except RuntimeError:  # the first run ever can fail while macOS prepares its model
                texts = json.loads(mac("ocr", *files))
        for number, text in zip(batch, texts):
            printed = db.execute("SELECT printed FROM page WHERE doc=? AND number=?", (doc, number)).fetchone()
            save_page(db, doc, number, text, printed["printed"] if printed else None, 1)
        db.commit()


def files_in(root):
    if root.is_file():
        return [root]
    found = []
    for folder, names, files in os.walk(root):
        names[:] = sorted(n for n in names if not n.startswith("."))
        for name in sorted(files):
            path = Path(folder) / name
            if name[0] not in ".~" and path.suffix.lower() in SUPPORTED and not path.is_symlink():
                found.append(path)
    return found


def index_folder(db, root, subject, kind):
    counts = Counter()
    for path in files_in(root):
        try:
            counts[index_file(db, path, subject, kind)] += 1
            db.commit()
        except Exception as error:  # one broken file must not stop the rest
            db.rollback()
            counts["failed"] += 1
            print(f"  could not read {path.name}: {clip(str(error), 160)}")
    print(f"{root}: " + (", ".join(f"{n} {k}" for k, n in counts.items()) or "no supported files"))


# --- Commands ---------------------------------------------------------------

def find_doc(db, key):
    if str(key).isdigit():
        rows = db.execute("SELECT * FROM doc WHERE id=?", (int(key),)).fetchall()
    else:
        rows = [r for r in db.execute("SELECT * FROM doc") if key.lower() in r["title"].lower()]
    if len(rows) != 1:
        fail(f"{len(rows)} documents match '{key}'. Use an id from: library.py list")
    return rows[0]


def locate(doc, number, printed):
    """Citation text. The PDF page is always given because printed numbers can be missing."""
    if doc["unit"] != "page":
        return f"{doc['title']}, {doc['unit']} {number}"
    if printed and printed != str(number):
        return f"{doc['title']}, p. {printed} (PDF p. {number})"
    return f"{doc['title']}, PDF p. {number}"


def add(db, args):
    root = Path(args.path).expanduser().resolve()
    if not root.exists():
        fail(f"not found: {root}")
    if root in (Path.home(), Path("/")):
        fail("choose a study folder, not your whole home folder or disk")
    if root.is_file() and root.suffix.lower() not in SUPPORTED:
        fail(f"unsupported file type: {root.suffix}")
    db.execute("INSERT OR REPLACE INTO folder VALUES(?,?,?)", (str(root), args.subject, args.kind))
    db.commit()
    index_folder(db, root, args.subject, args.kind)
    if args.prefer:
        db.execute("UPDATE doc SET preferred=1 WHERE path=? OR path LIKE ?", (str(root), str(root) + "/%"))
    show(db, args)


def sync(db, args):
    folders = db.execute("SELECT * FROM folder").fetchall()
    if not folders:
        fail("no folders yet. Use: library.py add <folder>")
    for row in folders:
        root = Path(row["path"])
        if not root.exists():
            print(f"{root}: missing (moved, renamed or on a disconnected drive); cached pages kept")
            continue
        for doc in db.execute("SELECT id,path FROM doc WHERE path LIKE ?", (str(root) + "/%",)).fetchall():
            if not Path(doc["path"]).exists():
                drop(db, doc["id"])
                print(f"  removed from the index (file deleted): {Path(doc['path']).name}")
        # Passing None keeps any subject or kind the student changed per document.
        known = {r["path"] for r in db.execute("SELECT path FROM doc")}
        new = [p for p in files_in(root) if str(p) not in known]
        index_folder(db, root, None, None)
        for path in new:
            db.execute("UPDATE doc SET subject=COALESCE(subject,?), kind=COALESCE(?,kind) WHERE path=?",
                       (row["subject"], row["kind"], str(path)))


def show(db, args):
    rows = db.execute("SELECT * FROM doc ORDER BY subject, preferred DESC, title").fetchall()
    wanted = getattr(args, "subject", None)
    for row in rows:
        if wanted and wanted.lower() not in (row["subject"] or "").lower():
            continue
        scans = len(empty_pages(db, row["id"]))
        print(f"[{row['id']}] {clip(row['title'], 70)} | {row['subject'] or 'no subject'} | {row['kind']}"
              f" | {row['pages']} {row['unit']}s" + (" | preferred" if row["preferred"] else "")
              + (f" | {scans} without text" if scans and row["unit"] in ("page", "image") else ""))
    if not rows:
        print("Library is empty. Ask the student which folder to use, then: library.py add <folder>")


def set_doc(db, args):
    doc = find_doc(db, args.doc)
    for field in ("title", "subject", "kind"):
        if getattr(args, field):
            db.execute(f"UPDATE doc SET {field}=? WHERE id=?", (getattr(args, field), doc["id"]))
    if args.prefer is not None:
        db.execute("UPDATE doc SET preferred=? WHERE id=?", (args.prefer, doc["id"]))
    print("Updated " + find_doc(db, str(doc["id"]))["title"])


def remove(db, args):
    path = str(Path(args.path).expanduser().resolve())
    docs = db.execute("SELECT id FROM doc WHERE path=? OR path LIKE ?", (path, path + "/%")).fetchall()
    for doc in docs:
        drop(db, doc["id"])
    db.execute("DELETE FROM folder WHERE path=?", (path,))
    print(f"Forgot {len(docs)} documents. Your files were not touched.")


def stem(term):
    return term[:max(4, len(term) - 3)]


def rank(row, query_terms):
    """Lower is better. bm25 alone favours contents pages, exercises and passing mentions."""
    text, heading = row["text"].lower(), row["heading"].lower()
    share = len(query_terms)
    present = sum(stem(t) in text for t in query_terms) / share
    titled = sum(stem(t) in heading for t in query_terms) / share
    pairs = list(zip(query_terms, query_terms[1:]))
    adjacent = sum(bool(re.search(re.escape(stem(a)) + r"\w*[\s-]+" + re.escape(stem(b)), text)) for a, b in pairs)
    score = row["score"] * (0.2 + present ** 2) * (1 + titled) * (1 + 0.6 * (adjacent / len(pairs) if pairs else 0))
    if re.search(r"\b(is defined as|is called|are called|is known as|refers to|definition|consists? of)\b", text):
        score *= 1.1
    if row["preferred"]:
        score *= 1.25
    if heading.count(" / ") >= 4:  # a contents page lists many sections and explains none
        return score * 0.1
    # Contents and index pages are mostly short entries and page numbers.
    tokens = words(text)
    numbers = sum(t.isdigit() for t in tokens)
    if len(tokens) > 40 and (numbers / len(tokens) > 0.2 or len(re.findall(r"\. ?\. ?\.|, \d{1,4}\b|\d[-–]\d+ [A-Z]", row["text"])) > 12):
        score *= 0.35
    if len(re.findall(r"\b(?:Hint:|Determine|Show that|Prove that|Sketch|Compute the|Suppose that)|\b\d+\.\d+ [A-Z]", row["text"])) >= 3:
        score *= 0.6
    return score


def excerpt(text, query_terms, limit):
    """The part of a passage where the most query terms meet."""
    if len(text) <= limit:
        return text.strip()
    low = text.lower()
    spots = [m.start() for t in query_terms for m in re.finditer(re.escape(stem(t)), low)] or [0]
    begin = max(spots, key=lambda s: sum(stem(t) in low[s:s + limit] for t in query_terms) - s / 10 ** 6)
    begin = max(0, begin - 60)
    if begin:
        begin = low.find(" ", begin) + 1
    return ("… " if begin else "") + clip(text[begin:], limit)


def search(db, args):
    query_terms = terms(args.query)
    if not query_terms:
        fail("the query has no searchable words")
    where, values = "", []
    if args.subject:
        where += " AND doc.subject LIKE ?"
        values.append(f"%{args.subject}%")
    if args.kind:
        where += " AND doc.kind=?"
        values.append(args.kind)
    if args.doc:
        where += " AND doc.id=?"
        values.append(find_doc(db, args.doc)["id"])
    match = " OR ".join('"' + t.replace('"', "") + '"' for t in query_terms)
    rows = db.execute(
        "SELECT passage.heading, passage.text, passage.number, bm25(passage, 5.0, 1.0) AS score, doc.preferred, doc.id AS doc_id "
        "FROM passage JOIN doc ON doc.id=passage.doc WHERE passage MATCH ?" + where +
        " ORDER BY score LIMIT 120", [match] + values).fetchall()
    ranked = sorted(rows, key=lambda r: rank(r, query_terms))
    shown = set()
    for row in ranked:
        key = (row["doc_id"], row["number"])
        if key in shown:
            continue
        shown.add(key)
        doc = db.execute("SELECT * FROM doc WHERE id=?", (row["doc_id"],)).fetchone()
        page = db.execute("SELECT * FROM page WHERE doc=? AND number=?", key).fetchone()
        print(f"[{doc['id']}:{row['number']}] {locate(doc, row['number'], page['printed'])}"
              + (" (scanned text, may contain errors)" if page["ocr"] else ""))
        print("  " + excerpt(row["text"], query_terms, args.chars) + "\n")
        if len(shown) >= args.count:
            break
    if not shown:
        print("No matching pages. Try other terms (the book may use a different name), or tell the student "
              "the library does not cover this.")


def parse_range(text, last):
    numbers = []
    for part in text.split(","):
        match = re.fullmatch(r"\s*(\d+)(?:-(\d+))?\s*", part)
        if not match:
            fail(f"bad page range: {text}")
        first = int(match[1])
        numbers += range(first, min(int(match[2] or first), last) + 1)
    return [n for n in numbers if 1 <= n <= last]


def page(db, args):
    doc = find_doc(db, args.doc)
    numbers = parse_range(args.pages, doc["pages"])
    if args.printed:
        numbers = [r["number"] for r in db.execute("SELECT number,printed FROM page WHERE doc=?", (doc["id"],))
                   if r["printed"] and int(r["printed"]) in parse_range(args.pages, 10 ** 6)]
    if not numbers:
        fail(f"no such page. This document has {doc['pages']} {doc['unit']}s")
    if len(numbers) > 8:
        fail("ask for at most 8 pages at a time")
    for number in numbers:
        row = db.execute("SELECT * FROM page WHERE doc=? AND number=?", (doc["id"], number)).fetchone()
        print(f"--- [{doc['id']}:{number}] {locate(doc, number, row['printed'])}")
        body = re.sub(r"\n\s*\n+", "\n", row["text"]).strip()
        print(clip(body, args.chars) or "(no text on this page; use: library.py image)")


def image(db, args):
    doc = find_doc(db, args.doc)
    if doc["unit"] not in ("page", "image") or not 1 <= args.page <= doc["pages"]:
        fail("only PDF pages and pictures can be shown as images")
    folder = HOME / "pages"
    folder.mkdir(exist_ok=True)
    target = folder / f"{doc['id']}-{args.page}.png"
    if not target.exists() or target.stat().st_mtime < doc["mtime"]:
        render(Path(doc["path"]), args.page, target)
    print(target)


def check(db, args):
    """Confirm that a phrase really is on the page being cited."""
    doc = find_doc(db, args.doc)
    row = db.execute("SELECT * FROM page WHERE doc=? AND number=?", (doc["id"], args.page)).fetchone()
    if not row:
        fail("no such page")

    def flat(text):
        return " ".join(words(re.sub(r"(\w)-\n(\w)", r"\1\2", text)))

    place = locate(doc, args.page, row["printed"])
    if flat(args.phrase) and flat(args.phrase) in flat(row["text"]):
        print("Found on " + place)
        return
    others = [r["number"] for r in db.execute("SELECT number,text FROM page WHERE doc=?", (doc["id"],))
              if flat(args.phrase) and flat(args.phrase) in flat(r["text"])]
    print(f"NOT on {place}." + (f" It is on PDF page {', '.join(map(str, others[:5]))}." if others else ""))
    sys.exit(1)


def ocr(db, args):
    doc = find_doc(db, args.doc)
    if doc["unit"] not in ("page", "image"):
        fail("text recognition is only for PDFs and pictures")
    numbers = parse_range(args.pages, doc["pages"]) if args.pages else empty_pages(db, doc["id"])
    if len(numbers) > 200:
        fail(f"{len(numbers)} pages is slow; pass --pages with up to 200, starting with the unit you need")
    recognise(db, doc["id"], numbers)
    print(f"Recognised {len(numbers)} pages of {doc['title']}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    def command(name, action, help_text):
        p = sub.add_parser(name, help=help_text)
        p.set_defaults(action=action)
        return p

    p = command("add", add, "index a folder or file the student chose")
    p.add_argument("path")
    p.add_argument("--subject")
    p.add_argument("--kind", choices=KINDS)
    p.add_argument("--prefer", action="store_true", help="rank these first")
    command("sync", sync, "pick up new, changed and deleted files")
    p = command("list", show, "documents and their ids")
    p.add_argument("--subject")
    p = command("set", set_doc, "fix a title, subject, kind or preference")
    p.add_argument("doc")
    p.add_argument("--title")
    p.add_argument("--subject")
    p.add_argument("--kind", choices=KINDS)
    p.add_argument("--prefer", type=int, choices=[0, 1])
    p = command("remove", remove, "forget a folder or file (never deletes it)")
    p.add_argument("path")
    p = command("search", search, "best matching pages")
    p.add_argument("query")
    p.add_argument("--subject")
    p.add_argument("--kind", choices=KINDS)
    p.add_argument("--doc")
    p.add_argument("-n", "--count", type=int, default=4)
    p.add_argument("--chars", type=int, default=600)
    p = command("page", page, "full text of specific pages")
    p.add_argument("doc")
    p.add_argument("pages", help="for example 94 or 94-96")
    p.add_argument("--printed", action="store_true", help="treat numbers as printed page numbers")
    p.add_argument("--chars", type=int, default=5000)
    p = command("image", image, "page as a picture, for figures, equations and handwriting")
    p.add_argument("doc")
    p.add_argument("page", type=int)
    p = command("check", check, "confirm a phrase is on a page before citing it")
    p.add_argument("doc")
    p.add_argument("page", type=int)
    p.add_argument("phrase")
    p = command("ocr", ocr, "read scanned pages")
    p.add_argument("doc")
    p.add_argument("--pages")

    args = parser.parse_args()
    db = connect("library.db", SCHEMA)
    try:
        args.action(db, args)
        db.commit()
    except (RuntimeError, OSError, subprocess.TimeoutExpired) as error:
        fail(str(error))
    finally:
        db.close()


if __name__ == "__main__":
    main()
