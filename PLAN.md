# Plan for wpaint

What is left to do. Decisions, the repo layout and how to release are in `CLAUDE.md`. Remove finished items in the same commit as the work, and move any decision that still matters to `CLAUDE.md`.

Version 1's features are finished, and were tried out by hand by 2026-12-29. `git log -p PLAN.md` has the milestones. The latest release is `v0.2.0`.

## Editable text layers, for 0.3.0
The engine, files and typing on the canvas are done.
- Try typing by hand: at different zooms, in Dark Mode, with Japanese input and emoji, right-to-left, and with the Fonts and Colors windows.
- Add a text inspector to the tool strip while a text layer is active: font, size, color, alignment, line spacing, box wrapping, an anti-aliasing on/off switch, outline and shadow.
