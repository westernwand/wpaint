# Plan for wpaint

What is left to do. Decisions, the repo layout and how to release are in `CLAUDE.md`. Remove finished items in the same commit as the work, and move any decision that still matters to `CLAUDE.md`.

Version 1's features are finished, and were tried out by hand by 2026-12-29. `git log -p PLAN.md` has the milestones. The latest release is `v0.2.0`.

## Editable text layers, for 0.3.0
The engine part is done (`TextContent.swift` and `TextRendering.swift`), but the app doesn't use it yet. Until files are done, saving would turn text layers into pixels.
- Type directly on the canvas, and click a text layer to edit it again. A text inspector covers alignment, line spacing, box wrapping, an anti-aliasing on/off switch, and outline/shadow.
- Add Rasterize Layer to the Layer menu, and a "T" badge in the layers panel. Tools beep on a text layer.
- In `.wpaint`, a text layer saves its editable text and also a rendered PNG. Exporting to `.ora` keeps only the rendered pixels.
