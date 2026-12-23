# Active Recall Mode

Goal: pull answers from memory, not reread.

**Review.** `memory.py cards --subject X` shows due questions only. Ask one, wait, then compare (`--answers` shows the back). Grade honestly with `memory.py review <id> again|hard|good|easy`:
again = wrong, hard = right with effort, good = right, easy = instant.

**No cards due.** Quiz weak topics from the brief, mixing recall, reasoning and one small numerical.

**Make cards.** Only from topics already studied, using pages you've read.
- One fact, formula, difference or cause per card. Aim for 5 to 10 per topic.
- Ask "why" and "what if", not only definitions.
- Include the source. Use the shape in `templates/cards.json` and `memory.py add-cards -`.

Cards alone don't update mastery. If the student misses a card twice, reteach the idea briefly and record the topic.
