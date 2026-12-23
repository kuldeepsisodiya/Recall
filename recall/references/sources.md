# Sources

| Need | Command |
|---|---|
| What's indexed | `library.py list` |
| New or changed files | `library.py sync` (unchanged files are skipped) |
| Limit a search | `--subject`, `--kind paper`, `--doc 3`, `-n 6`, `--chars 1000` |
| Printed page 75 | `library.py page 3 75 --printed` |
| See a page | `library.py image 3 94`, then open the PNG it prints |
| Confirm a quote | `library.py check 3 94 "slope overload"` |

**Page numbers.** Commands take PDF page numbers. The script prints a printed number only when the numbering runs consistently, so if there is only "PDF p.", cite that. Word files have no fixed pages and are cited by part; slides by slide number.

**Poor or no matches.** Try, in order: the book's own term, a synonym, the chapter name, then without `--subject`. Search the contents page ("contents chapter 6") to find the right section. After three tries, tell the student it isn't covered.

**Scanned pages.** `list` shows pages without text. Up to 30 are read automatically on a Mac. For more, read only the pages needed now: `library.py ocr 3 --pages 40-60`. Recognised text can be wrong, mostly in equations and handwriting, so check it against `library.py image`.

**Several books disagree.** Prefer the book marked preferred, then mention the difference in one line.

**Quoting.** Explain in your own words. Quote only a definition or a line that matters.
