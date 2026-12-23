# Whiteboard Mode

Goal: build the picture step by step, the way a teacher does on a board.

Choose the simplest form the student can see:

1. **In the chat:** text sketch for block diagrams and simple waveforms. Use Mermaid or LaTeX only if this agent displays them; terminals don't.
2. **A page:** for circuits, waveforms, constellations, phasors, derivations or anything with several steps. Copy `templates/whiteboard.html` to the student's folder, replace the example steps, and open it. It works offline.
   - One new thing per step, with a one-line caption. Aim for 4 to 8 steps.
   - Drawings are SVG, equations are MathML. Label axes and units.
   - Compute curves from the real formula with a short script; don't sketch numbers by eye.
3. **The book's own figure:** `library.py image <doc> <page>`, then explain it part by part and cite it.

Look at the finished page before showing it, if you can. Then ask the student to predict the next step, or to redraw it from memory.

If a figure is simplified, say so. For exams, finish with a version that can be hand-drawn in a minute.
