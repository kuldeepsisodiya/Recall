# Setup

Keep it to one short message. Ask only for what's missing, and let the student skip anything.

1. **Profile.** Name, university or college, branch, semester, and language.
   `memory.py profile name=… university=… branch=… semester=… language=hinglish`
   Other useful keys: `exam_language`, `level` (basic, average, strong), `goal`, `answer_rules` (their university's marks rules).
2. **Reference folder.** Ask which folder holds their books, notes, papers and assignments. Suggest one folder per subject instead of all of Downloads.
   `library.py add "<folder>" --subject "EC502 Digital Communication" --kind book --prefer`
   `--kind` is book, notes, paper, assignment or syllabus. For mixed folders leave it out, then fix single files with `library.py set <id> --kind paper`.
   Ask which textbook they prefer: `library.py set <id> --prefer 1`.
   File names make ugly citations, so give books a short title: `library.py set <id> --title "Proakis & Salehi, 5th ed."`
3. **Syllabus.** Ask for the file or an official link.
   - Read it with `library.py page`, or `library.py image` if it's a scan.
   - Copy the units and topics exactly into JSON shaped like `templates/syllabus.json`, then `memory.py syllabus -` with the JSON on standard input.
   - Show the units briefly and ask if they're right. Only after a yes: `memory.py subject "<subject>" --confirm`.
   - Autonomous colleges such as PIEMR can differ from the affiliating university, so check which syllabus and year applies.
   - No syllabus available: carry on without it. Topics are added as they're studied.
4. **Exam date**, if known: `memory.py subject "<subject>" --exam-date 2027-01-15`

Use the same subject name everywhere. A code such as `EC502` is enough once the subject exists.

To see or remove data: `memory.py export`, `memory.py forget --subject X` (ask first), `library.py remove <folder>`.
