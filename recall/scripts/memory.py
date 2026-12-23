#!/usr/bin/env python3
"""Academic memory: profile, syllabus, mastery, mistakes, flashcards, past papers and sessions."""
import argparse
import datetime
import json
import sys
from collections import defaultdict
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from store import clip, connect, fail, terms, today  # noqa: E402

SCHEMA = """
CREATE TABLE IF NOT EXISTS profile(key TEXT PRIMARY KEY, value TEXT);
CREATE TABLE IF NOT EXISTS subject(name TEXT PRIMARY KEY, exam_date TEXT, source TEXT, confirmed INTEGER DEFAULT 0);
CREATE TABLE IF NOT EXISTS topic(
  id INTEGER PRIMARY KEY, subject TEXT, unit TEXT, name TEXT, score REAL, attempts INTEGER DEFAULT 0, last TEXT);
CREATE TABLE IF NOT EXISTS mistake(
  id INTEGER PRIMARY KEY, topic INTEGER, note TEXT, created TEXT, resolved TEXT);
CREATE TABLE IF NOT EXISTS card(
  id INTEGER PRIMARY KEY, subject TEXT, topic TEXT, front TEXT, back TEXT, source TEXT,
  ease REAL DEFAULT 2.5, days INTEGER DEFAULT 0, streak INTEGER DEFAULT 0, due TEXT);
CREATE TABLE IF NOT EXISTS question(
  id INTEGER PRIMARY KEY, subject TEXT, exam TEXT, year TEXT, marks REAL, unit TEXT, topic TEXT, text TEXT, source TEXT);
CREATE TABLE IF NOT EXISTS session(id INTEGER PRIMARY KEY, day TEXT, subject TEXT, mode TEXT, summary TEXT);
"""
RESULTS = {"right": 1.0, "partial": 0.5, "wrong": 0.0}
GRADES = {"again": 1, "hard": 3, "good": 4, "easy": 5}
WEAK = 0.6


def resolve(db, name, create=False):
    """Match a subject by exact name, then by an unambiguous part such as its code."""
    names = [r["name"] for r in db.execute("SELECT name FROM subject")]
    exact = [n for n in names if n.lower() == name.strip().lower()]
    found = exact or [n for n in names if name.strip().lower() in n.lower()]
    if len(found) == 1:
        return found[0]
    if len(found) > 1:
        fail(f"'{name}' matches several subjects: {', '.join(found)}")
    if not create:
        fail(f"unknown subject '{name}'. Known: {', '.join(names) or 'none'}")
    db.execute("INSERT INTO subject(name) VALUES(?)", (name.strip(),))
    return name.strip()


def topic_id(db, subject, name, unit=None):
    for row in db.execute("SELECT id,name,unit FROM topic WHERE subject=?", (subject,)):
        if terms(row["name"]) == terms(name) or row["name"].lower() == name.strip().lower():
            if unit and not row["unit"]:
                db.execute("UPDATE topic SET unit=? WHERE id=?", (unit, row["id"]))
            return row["id"]
    return db.execute("INSERT INTO topic(subject,unit,name) VALUES(?,?,?)",
                      (subject, unit, name.strip())).lastrowid


def load(path):
    try:
        return json.loads(sys.stdin.read() if path == "-" else Path(path).expanduser().read_text("utf-8"))
    except (OSError, ValueError) as error:
        fail(f"cannot read JSON: {error}")


def due_cards(db, subject=None, limit=1000):
    query, values = "SELECT * FROM card WHERE due<=?", [today().isoformat()]
    if subject:
        query, values = query + " AND subject=?", values + [subject]
    return db.execute(query + " ORDER BY due, id LIMIT ?", values + [limit]).fetchall()


def percent(score):
    return "new" if score is None else f"{round(score * 100)}%"


# --- Commands ---------------------------------------------------------------

def brief(db, args):
    """Everything a new session needs, kept short on purpose."""
    profile = {r["key"]: r["value"] for r in db.execute("SELECT * FROM profile")}
    if not profile:
        print("No profile yet. Follow references/setup.md.")
        return
    print("Profile: " + "; ".join(f"{k}={clip(v, 80)}" for k, v in sorted(profile.items())))
    only = resolve(db, args.subject) if args.subject else None
    for row in db.execute("SELECT * FROM subject ORDER BY exam_date IS NULL, exam_date, name").fetchall():
        if only and row["name"] != only:
            continue
        total, seen = db.execute("SELECT COUNT(*), COALESCE(SUM(attempts>0),0) FROM topic WHERE subject=?",
                                 (row["name"],)).fetchone()
        exam = ""
        if row["exam_date"]:
            days = (datetime.date.fromisoformat(row["exam_date"]) - today()).days
            exam = f" | exam {row['exam_date']} ({days} days)" if days >= 0 else " | exam date passed"
        print(f"- {row['name']}: {seen}/{total} topics tested{exam}"
              + ("" if row["confirmed"] or not total else " | syllabus not confirmed"))
    where, values = (" AND topic.subject=?", [only]) if only else ("", [])
    weak = db.execute("SELECT * FROM topic WHERE attempts>0 AND score<?" + where + " ORDER BY score LIMIT 6",
                      [WEAK] + values).fetchall()
    if weak:
        print("Weak: " + "; ".join(f"{r['name']} {percent(r['score'])}" for r in weak))
    for row in db.execute("SELECT mistake.id, note, topic.name FROM mistake JOIN topic ON topic.id=mistake.topic "
                          "WHERE resolved IS NULL" + where + " ORDER BY mistake.id DESC LIMIT 4", values):
        print(f"Mistake #{row['id']} ({row['name']}): {clip(row['note'], 140)}")
    print(f"Cards due: {len(due_cards(db, only))}")
    where, values = (" WHERE subject=?", [only]) if only else ("", [])
    for row in db.execute("SELECT * FROM session" + where + " ORDER BY id DESC LIMIT 2", values):
        print(f"Last {row['day']} [{row['mode'] or '-'}] {row['subject'] or ''}: {clip(row['summary'], 180)}")


def profile(db, args):
    for pair in args.pairs:
        key, separator, value = pair.partition("=")
        if not separator or not key.strip():
            fail("use key=value")
        if value.strip():
            db.execute("INSERT OR REPLACE INTO profile VALUES(?,?)", (key.strip(), value.strip()))
        else:
            db.execute("DELETE FROM profile WHERE key=?", (key.strip(),))
    for row in db.execute("SELECT * FROM profile ORDER BY key"):
        print(f"{row['key']}={row['value']}")


def subject(db, args):
    name = resolve(db, args.name, create=True)
    if args.exam_date:
        try:
            datetime.date.fromisoformat(args.exam_date)
        except ValueError:
            fail("exam date must look like 2027-01-15")
        db.execute("UPDATE subject SET exam_date=? WHERE name=?", (args.exam_date, name))
    if args.confirm:
        db.execute("UPDATE subject SET confirmed=1 WHERE name=?", (name,))
    print(f"{name} saved")


def syllabus(db, args):
    if args.file:
        data = load(args.file)
        if not isinstance(data, dict) or not data.get("subject") or not data.get("source") \
                or not isinstance(data.get("units"), list):
            fail("syllabus needs subject, source and units. See templates/syllabus.json")
        name = resolve(db, data["subject"], create=True)
        # New content must be confirmed again by the student.
        db.execute("UPDATE subject SET source=?, confirmed=0 WHERE name=?", (data["source"], name))
        for unit in data["units"]:
            for item in unit["topics"]:
                topic_id(db, name, item, unit["name"])
    else:
        name = resolve(db, args.subject or fail("give --subject or a JSON file"))
    row = db.execute("SELECT * FROM subject WHERE name=?", (name,)).fetchone()
    print(f"{name} | source: {row['source'] or 'none'} | {'confirmed' if row['confirmed'] else 'NOT confirmed'}")
    units = defaultdict(list)
    for item in db.execute("SELECT * FROM topic WHERE subject=? ORDER BY id", (name,)):
        units[item["unit"] or "Not in syllabus"].append(f"{item['name']} ({percent(item['score'])})")
    for unit, items in units.items():
        print(f"{unit}: " + "; ".join(items))


def record(db, args):
    name = resolve(db, args.subject, create=True)
    topic = topic_id(db, name, args.topic)
    old = db.execute("SELECT score FROM topic WHERE id=?", (topic,)).fetchone()["score"]
    start = 0.5 if old is None else old
    # Recent answers count most, but one answer never decides mastery alone.
    score = start + 0.35 * (RESULTS[args.result] - start)
    db.execute("UPDATE topic SET score=?, attempts=attempts+1, last=? WHERE id=?",
               (score, today().isoformat(), topic))
    if args.mistake:
        db.execute("INSERT INTO mistake(topic,note,created) VALUES(?,?,?)",
                   (topic, args.mistake, today().isoformat()))
    print(f"{args.topic}: {percent(score)}" + (" (weak)" if score < WEAK else ""))


def fixed(db, args):
    if not db.execute("UPDATE mistake SET resolved=? WHERE id=? AND resolved IS NULL",
                      (today().isoformat(), args.id)).rowcount:
        fail(f"no open mistake #{args.id}")
    print(f"Mistake #{args.id} resolved")


def cards(db, args):
    name = resolve(db, args.subject) if args.subject else None
    rows = due_cards(db, name, args.count)
    for row in rows:
        print(f"#{row['id']} {row['front']}" + (f"\n   = {row['back']}" + (f" [{row['source']}]" if row["source"] else "")
                                               if args.answers else ""))
    if not rows:
        following = db.execute("SELECT MIN(due) FROM card").fetchone()[0]
        print("No cards due." + (f" Next: {following}" if following else ""))


def add_cards(db, args):
    data, added = load(args.file), 0
    if not isinstance(data, list):
        fail("cards must be a JSON list. See templates/cards.json")
    for item in data:
        if not isinstance(item, dict) or not all(item.get(k) for k in ("subject", "front", "back")):
            fail("every card needs subject, front and back")
        name = resolve(db, item["subject"], create=True)
        if db.execute("SELECT 1 FROM card WHERE subject=? AND lower(front)=lower(?)", (name, item["front"])).fetchone():
            continue
        db.execute("INSERT INTO card(subject,topic,front,back,source,due) VALUES(?,?,?,?,?,?)",
                   (name, item.get("topic"), item["front"], item["back"], item.get("source"), today().isoformat()))
        added += 1
    print(f"Added {added} cards, skipped {len(data) - added} duplicates")


def review(db, args):
    """SM-2 scheduling."""
    row = db.execute("SELECT * FROM card WHERE id=?", (args.id,)).fetchone()
    if not row:
        fail(f"no card #{args.id}")
    quality = GRADES[args.grade]
    if quality < 3:
        streak, days = 0, 1
    else:
        streak = row["streak"] + 1
        days = 1 if streak == 1 else 6 if streak == 2 else round(row["days"] * row["ease"])
    ease = max(1.3, row["ease"] + 0.1 - (5 - quality) * (0.08 + (5 - quality) * 0.02))
    due = (today() + datetime.timedelta(days=days)).isoformat()
    db.execute("UPDATE card SET ease=?,days=?,streak=?,due=? WHERE id=?", (ease, days, streak, due, args.id))
    print(f"#{args.id} next on {due}")


def add_papers(db, args):
    data, added = load(args.file), 0
    if not isinstance(data, list):
        fail("papers must be a JSON list. See templates/papers.json")
    for item in data:
        if not isinstance(item, dict) or not all(item.get(k) for k in ("subject", "year", "text", "source")):
            fail("every question needs subject, year, text and source")
        name = resolve(db, item["subject"], create=True)
        same = (name, str(item["year"]), item.get("exam"), item["text"])
        if db.execute("SELECT 1 FROM question WHERE subject=? AND year=? AND exam IS ? AND text=?", same).fetchone():
            continue
        db.execute("INSERT INTO question(subject,exam,year,marks,unit,topic,text,source) VALUES(?,?,?,?,?,?,?,?)",
                   (name, item.get("exam"), str(item["year"]), item.get("marks"), item.get("unit"),
                    item.get("topic"), item["text"], item["source"]))
        added += 1
    print(f"Added {added} questions, skipped {len(data) - added} duplicates")


def similar(first, second):
    if not first or not second:
        return False
    shared = len(first & second)
    # Two shared words are required so that one common word never links questions.
    return shared >= 2 and shared / len(first | second) >= 0.5 or first == second


def papers(db, args):
    name = resolve(db, args.subject)
    rows = db.execute("SELECT * FROM question WHERE subject=? ORDER BY year", (name,)).fetchall()
    if not rows:
        fail(f"no past questions saved for {name}")
    exams = sorted({(r["year"], r["exam"] or "") for r in rows})
    print(f"{name}: {len(rows)} questions from {len(exams)} papers: "
          + ", ".join(" ".join(e).strip() for e in exams))
    groups = []
    for row in rows:
        key = {t.rstrip("s") for t in terms(row["text"])}
        group = next((g for g in groups if similar(key, g[0])), None)
        if group:
            group[1].append(row)
        else:
            groups.append((key, [row]))
    print("Repeated questions (similar wording):")
    repeated = [g for _, g in groups if len({(r["year"], r["exam"]) for r in g}) > 1]
    for group in sorted(repeated, key=len, reverse=True)[:args.count]:
        print(f"  {len(group)}x {clip(group[-1]['text'], 130)} | "
              + ", ".join(f"{r['year']} {r['exam'] or ''}".strip() + (f" {r['marks']:g}m" if r["marks"] else "")
                          for r in group))
    if not repeated:
        print("  none")
    totals = defaultdict(lambda: [0, 0.0, set()])
    for row in rows:
        entry = totals[row["topic"] or "(no topic set)"]
        entry[0] += 1
        entry[1] += row["marks"] or 0
        entry[2].add((row["year"], row["exam"]))
    print("Topics:")
    for topic, (count, marks, seen) in sorted(totals.items(), key=lambda t: (-len(t[1][2]), -t[1][1]))[:args.count]:
        print(f"  {topic}: in {len(seen)}/{len(exams)} papers, {count} questions, {marks:g} marks")
    print("This is past frequency, not a prediction.")


def priorities(db, args):
    """Rank topics for a revision plan from past marks, weakness and what is still untested."""
    name = resolve(db, args.subject)
    marks = defaultdict(float)
    for row in db.execute("SELECT topic, marks FROM question WHERE subject=? AND topic IS NOT NULL", (name,)):
        marks[" ".join(terms(row["topic"]))] += row["marks"] or 1
    top = max(marks.values(), default=0)
    ranked = []
    for row in db.execute("SELECT * FROM topic WHERE subject=?", (name,)):
        asked = marks.get(" ".join(terms(row["name"])), 0)
        need = 0.6 if row["score"] is None else 1 - row["score"]
        ranked.append((need * (1 + (2 * asked / top if top else 0)), row, asked))
    ranked.sort(key=lambda item: -item[0])
    exam = db.execute("SELECT exam_date FROM subject WHERE name=?", (name,)).fetchone()[0]
    print(f"{name} | exam {exam or 'date not set'} | past marks {'included' if top else 'not available'}")
    for _, row, asked in ranked[:args.count]:
        print(f"- {row['name']} [{row['unit'] or 'no unit'}] mastery {percent(row['score'])}, past marks {asked:g}")


def session(db, args):
    name = resolve(db, args.subject, create=True) if args.subject else None
    db.execute("INSERT INTO session(day,subject,mode,summary) VALUES(?,?,?,?)",
               (today().isoformat(), name, args.mode, clip(args.summary, 400)))
    print("Session saved")


def export(db, args):
    tables = ("profile", "subject", "topic", "mistake", "card", "question", "session")
    print(json.dumps({t: [dict(r) for r in db.execute(f"SELECT * FROM {t}")] for t in tables},
                     ensure_ascii=False, indent=1))


def forget(db, args):
    name = resolve(db, args.subject)
    counts = {t: db.execute(f"SELECT COUNT(*) FROM {t} WHERE subject=?", (name,)).fetchone()[0]
              for t in ("topic", "card", "question", "session")}
    summary = ", ".join(f"{n} {t}s" for t, n in counts.items())
    if not args.yes:
        print(f"This would permanently delete {name}: {summary}. Ask the student, then repeat with --yes.")
        return
    db.execute("DELETE FROM mistake WHERE topic IN (SELECT id FROM topic WHERE subject=?)", (name,))
    for table in counts:
        db.execute(f"DELETE FROM {table} WHERE subject=?", (name,))
    db.execute("DELETE FROM subject WHERE name=?", (name,))
    print(f"Deleted {name}: {summary}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    def command(name, action, help_text, *arguments):
        p = sub.add_parser(name, help=help_text)
        p.set_defaults(action=action)
        for flags, options in arguments:
            p.add_argument(*flags, **options)

    need = (["--subject"], {"required": True})
    maybe = (["--subject"], {})
    count = (["-n", "--count"], {"type": int, "default": 10})
    file = (["file"], {"help": "JSON file, or - for standard input"})
    command("brief", brief, "short summary to start a session", maybe)
    command("profile", profile, "show or set key=value (empty value deletes)", (["pairs"], {"nargs": "*"}))
    command("subject", subject, "add a subject, exam date or syllabus confirmation", (["name"], {}),
            (["--exam-date"], {}), (["--confirm"], {"action": "store_true"}))
    command("syllabus", syllabus, "import a syllabus or show it", (["file"], {"nargs": "?"}), maybe)
    command("record", record, "save the result of one checked answer", need, (["--topic"], {"required": True}),
            (["--result"], {"required": True, "choices": list(RESULTS)}), (["--mistake"], {}))
    command("fixed", fixed, "mark a mistake as resolved", (["id"], {"type": int}))
    command("cards", cards, "flashcards due today", maybe, count, (["--answers"], {"action": "store_true"}))
    command("add-cards", add_cards, "add flashcards", file)
    command("review", review, "grade a flashcard", (["id"], {"type": int}), (["grade"], {"choices": list(GRADES)}))
    command("add-papers", add_papers, "add past-paper questions", file)
    command("papers", papers, "repeated questions and topic frequency", need, count)
    command("priorities", priorities, "topics to revise first", need, count)
    command("session", session, "save a one-line session summary", maybe, (["--mode"], {}), (["summary"], {}))
    command("export", export, "print all memory as JSON")
    command("forget", forget, "delete one subject", need, (["--yes"], {"action": "store_true"}))

    args = parser.parse_args()
    db = connect("memory.db", SCHEMA)
    with db:
        args.action(db, args)
    db.close()


if __name__ == "__main__":
    main()
