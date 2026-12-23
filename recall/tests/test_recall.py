"""Run with: python3 tests/test_recall.py   (standard library only, uses a temporary data folder)"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def make_pdf(path, pages):
    """A minimal text PDF, so tests need no sample files."""
    objects = ["<< /Type /Catalog /Pages 2 0 R >>", None, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
    kids = []
    for lines in pages:
        stream = "BT /F1 12 Tf 60 740 Td 16 TL " + " ".join(f"({line}) Tj T*" for line in lines) + " ET"
        objects.append(f"<< /Length {len(stream)} >>\nstream\n{stream}\nendstream")
        objects.append(f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents {len(objects)} 0 R "
                       "/Resources << /Font << /F1 3 0 R >> >> >>")
        kids.append(f"{len(objects)} 0 R")
    objects[1] = f"<< /Type /Pages /Kids [{' '.join(kids)}] /Count {len(kids)} >>"
    data, offsets = "%PDF-1.4\n", []
    for number, body in enumerate(objects, 1):
        offsets.append(len(data))
        data += f"{number} 0 obj\n{body}\nendobj\n"
    start = len(data)
    data += f"xref\n0 {len(objects) + 1}\n0000000000 65535 f \n" + "".join(f"{o:010d} 00000 n \n" for o in offsets)
    data += f"trailer << /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{start}\n%%EOF"
    path.write_bytes(data.encode("latin-1"))


class RecallTest(unittest.TestCase):
    def setUp(self):
        self.folder = Path(tempfile.mkdtemp()).resolve()
        self.env = dict(os.environ, RECALL_HOME=str(self.folder / "home"), RECALL_TODAY="2027-01-01",
                        PYTHONDONTWRITEBYTECODE="1")

    def tearDown(self):
        shutil.rmtree(self.folder)

    def run_script(self, name, *args, ok=True, text=None):
        result = subprocess.run([sys.executable, str(ROOT / "scripts" / name), *map(str, args)],
                                capture_output=True, text=True, env=self.env, input=text)
        self.assertEqual(result.returncode == 0, ok, result.stdout + result.stderr)
        return result.stdout + result.stderr

    def library(self, *args, **options):
        return self.run_script("library.py", *args, **options)

    def memory(self, *args, **options):
        return self.run_script("memory.py", *args, **options)


class LibraryTests(RecallTest):
    def book(self):
        books = self.folder / "books"
        books.mkdir()
        # Printed page 1 is PDF page 3.
        pages = [["Contents"], ["Preface"]]
        for number in range(1, 21):
            lines = [f"{number} Digital Notes", f"Filler paragraph about topic number {number * 7}."]
            if number == 5:
                lines += ["2.1 Delta Modulation", "Slope overload happens when the input rises too fast."]
            if number == 9:
                lines += ["Exercise: mention delta modulation in passing."]
            pages.append(lines)
        make_pdf(books / "Digital Notes.pdf", pages)
        return books

    def test_search_cites_printed_and_pdf_page(self):
        self.library("add", self.book(), "--subject", "EC502", "--kind", "book")
        found = self.library("search", "delta modulation kya hota hai", "-n", 1)
        self.assertIn("p. 5 (PDF p. 7)", found)
        self.assertIn("Slope overload", self.library("page", 1, 5, "--printed"))

    def test_check_rejects_wrong_page(self):
        self.library("add", self.book())
        self.assertIn("Found on", self.library("check", 1, 7, "Slope overload happens"))
        self.assertIn("It is on PDF page 7", self.library("check", 1, 8, "Slope overload happens", ok=False))

    def test_unchanged_files_are_not_read_again_and_deleted_ones_go(self):
        books = self.book()
        self.library("add", books)
        self.assertIn("1 unchanged", self.library("sync"))
        (books / "Digital Notes.pdf").unlink()
        self.assertIn("file deleted", self.library("sync"))
        self.assertIn("empty", self.library("list"))

    def test_missing_folder_keeps_cached_pages(self):
        books = self.book()
        self.library("add", books)
        books.rename(self.folder / "moved")
        self.assertIn("cached pages kept", self.library("sync"))
        self.assertIn("Slope", self.library("search", "slope overload"))

    def test_student_settings_survive_changes(self):
        books = self.book()
        self.library("add", books, "--subject", "EC502")
        self.library("set", 1, "--subject", "EC777", "--prefer", 1)
        os.utime(books / "Digital Notes.pdf", (1, 1))
        self.library("sync")
        self.assertIn("EC777 | notes | 22 pages | preferred", self.library("list"))

    def test_office_and_text_files(self):
        folder = self.folder / "files"
        folder.mkdir()
        word = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
        with zipfile.ZipFile(folder / "Assignment.docx", "w") as archive:
            archive.writestr("word/document.xml", f'<w:document xmlns:w="{word}"><w:body><w:p><w:r>'
                             "<w:t>Compare RS232 levels</w:t></w:r></w:p></w:body></w:document>")
        draw = "http://schemas.openxmlformats.org/drawingml/2006/main"
        with zipfile.ZipFile(folder / "Slides.pptx", "w") as archive:
            for number, line in ((1, "Intro"), (2, "Doppler shift basics")):
                archive.writestr(f"ppt/slides/slide{number}.xml",
                                 f'<p xmlns:a="{draw}"><a:p><a:r><a:t>{line}</a:t></a:r></a:p></p>')
        (folder / "hindi.txt").write_text("प्रतिचयन प्रमेय का अर्थ", "utf-8")
        (folder / "broken.pdf").write_text("not a pdf")
        self.assertIn("could not read broken.pdf", self.library("add", folder))
        self.assertIn("Assignment, part 1", self.library("search", "RS232"))
        self.assertIn("Slides, slide 2", self.library("search", "doppler"))
        self.assertIn("hindi, part 1", self.library("search", "प्रतिचयन"))

    def test_refuses_whole_home_folder_and_never_deletes_files(self):
        self.assertIn("choose a study folder", self.library("add", Path.home(), ok=False))
        books = self.book()
        self.library("add", books)
        self.library("remove", books)
        self.assertTrue((books / "Digital Notes.pdf").exists())

    @unittest.skipUnless(sys.platform == "darwin", "uses macOS PDFKit and Vision")
    def test_mac_reader_and_text_recognition_without_poppler(self):
        books = self.book()
        self.env["PATH"] = "/usr/bin:/bin"
        self.library("add", books)
        self.assertIn("p. 5 (PDF p. 7)", self.library("search", "slope overload"))
        picture = self.library("image", 1, 7).strip()
        shutil.copy(picture, self.folder / "photo.png")
        self.library("add", self.folder / "photo.png")
        self.assertIn("may contain errors", self.library("search", "slope overload", "--doc", 2))


class MemoryTests(RecallTest):
    def test_new_student_is_sent_to_setup(self):
        self.assertIn("references/setup.md", self.memory("brief"))

    def test_mastery_mistakes_and_brief(self):
        self.memory("profile", "name=Asha", "language=hinglish")
        self.memory("subject", "EC502 Digital Communication", "--exam-date", "2027-01-11")
        self.memory("record", "--subject", "ec502", "--topic", "Delta modulation", "--result", "wrong",
                    "--mistake", "Mixed up slope overload and granular noise")
        summary = self.memory("brief")
        for part in ("language=hinglish", "(10 days)", "Delta modulation 32%", "Mistake #1"):
            self.assertIn(part, summary)
        for _ in range(3):
            self.memory("record", "--subject", "EC502", "--topic", "delta modulation", "--result", "right")
        self.memory("fixed", 1)
        self.assertNotIn("Mistake", self.memory("brief"))
        self.assertNotIn("Weak:", self.memory("brief"))

    def test_ambiguous_subject_is_refused(self):
        self.memory("subject", "EC502 A")
        self.memory("subject", "EC503 B")
        self.assertIn("several", self.memory("record", "--subject", "EC50", "--topic", "x", "--result", "right", ok=False))

    def test_template_files_import(self):
        shown = self.memory("syllabus", ROOT / "templates/syllabus.json")
        self.assertIn("NOT confirmed", shown)
        self.assertIn("Added 1 cards", self.memory("add-cards", ROOT / "templates/cards.json"))
        self.assertIn("Added 0 cards", self.memory("add-cards", ROOT / "templates/cards.json"))
        self.assertIn("Added", self.memory("add-papers", ROOT / "templates/papers.json"))

    def test_sm2_schedule(self):
        self.memory("add-cards", "-", text=json.dumps([{"subject": "S", "front": "f", "back": "b"}]))
        for today, grade, due in (("2027-01-01", "good", "2027-01-02"), ("2027-01-02", "good", "2027-01-08"),
                                  ("2027-01-08", "good", "2027-01-23"), ("2027-01-23", "again", "2027-01-24")):
            self.env["RECALL_TODAY"] = today
            self.assertIn(due, self.memory("review", 1, grade))

    def test_repeated_questions(self):
        rows = [("2023", "Explain slope overload in delta modulation", "Delta modulation", 7),
                ("2024", "What is slope overload? Explain delta modulation", "Delta modulation", 10),
                ("2024", "Derive the matched filter output", "Matched filter", 7)]
        self.memory("add-papers", "-", text=json.dumps(
            [{"subject": "S", "year": y, "text": t, "topic": p, "marks": m, "source": "paper"} for y, t, p, m in rows]))
        result = self.memory("papers", "--subject", "S")
        self.assertIn("2x What is slope overload", result)
        self.assertIn("Delta modulation: in 2/2 papers, 2 questions, 17 marks", result)
        self.assertNotIn("2x Derive", result)

    def test_priorities_prefer_weak_and_often_asked(self):
        self.memory("add-papers", "-", text=json.dumps(
            [{"subject": "S", "year": "2024", "text": "q one", "topic": "Asked", "marks": 10, "source": "p"}]))
        for topic, result in (("Asked", "wrong"), ("Strong", "right")):
            self.memory("record", "--subject", "S", "--topic", topic, "--result", result)
        lines = self.memory("priorities", "--subject", "S").splitlines()
        self.assertTrue(lines[1].startswith("- Asked"))

    def test_forget_needs_confirmation(self):
        self.memory("subject", "S")
        self.memory("forget", "--subject", "S")
        self.assertIn("S", self.memory("syllabus", "--subject", "S"))
        self.memory("forget", "--subject", "S", "--yes")
        self.memory("syllabus", "--subject", "S", ok=False)

    def test_data_is_private(self):
        self.memory("brief")
        self.assertEqual((self.folder / "home").stat().st_mode & 0o777, 0o700)
        self.assertEqual((self.folder / "home/memory.db").stat().st_mode & 0o777, 0o600)


class SkillTests(unittest.TestCase):
    def test_skill_file_is_valid_and_short(self):
        text = (ROOT / "SKILL.md").read_text("utf-8")
        lines = text.splitlines()
        self.assertEqual(lines[0], "---")
        keys = [line.split(":")[0] for line in lines[1:lines.index("---", 1)]]
        self.assertEqual(keys, ["name", "description"])
        self.assertEqual(lines[1], "name: recall")
        self.assertLess(len(lines[2]), 1024)
        self.assertLessEqual(len(lines), 120)

    def test_every_mentioned_file_exists(self):
        import re
        for document in [ROOT / "SKILL.md", *ROOT.glob("references/**/*.md")]:
            for name in re.findall(r"\b((?:references|templates|scripts)/[\w./-]+\.\w+)", document.read_text("utf-8")):
                self.assertTrue((ROOT / name).exists(), f"{document.name} mentions missing {name}")

    def test_speech_text_is_clean(self):
        sys.path.insert(0, str(ROOT / "scripts"))
        import voice
        self.assertEqual(voice.speakable("## Title\n- **Slope** overload [Book, p. 5 (PDF p. 7)] occurs."),
                         "Title Slope overload occurs.")


if __name__ == "__main__":
    unittest.main()
