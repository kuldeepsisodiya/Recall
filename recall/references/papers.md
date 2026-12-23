# Past papers, mock exams and revision plans

## Add past papers

1. Add files with `--kind paper`, then read them page by page (`library.py image` for scans).
2. Copy each question exactly into JSON shaped like `templates/papers.json` and run `memory.py add-papers -`. Split parts (a), (b) that carry separate marks. Leave out marks or topic if unclear.
3. Use the same topic names as the syllabus so results line up.

## Analyse

`memory.py papers --subject X` groups similar questions and counts topics. It compares wording, so merge questions you can see mean the same thing.

Report: repeated questions with years and marks, the most asked topics, and syllabus topics never asked. Always say how many papers this covers. It is past frequency, not a prediction. With fewer than three papers, say the pattern is weak.

## Mock exam

- Take the structure (sections, marks, choices, time) from a real paper or the student. If there is none, agree a structure and label it as made up.
- Mix repeated questions with new ones on the same topics, covering all units. Don't show answers.
- Format: `templates/mock-exam.md`. Mark one question at a time using `references/modes/exam.md`, then record each topic.

## Revision plan

1. `memory.py priorities --subject X` ranks topics by past marks, weakness and what's untested.
2. Ask for hours per day if unknown. Leave one session in five free for catching up, and the last day for revision only.
3. Give each session one or two topics, what to read (with pages from a search), and a check. Mix in due flashcards.
4. Use `templates/revision-plan.md`. Save it as a file only if the student wants one.
