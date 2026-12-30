# Plan for wpaint

What is left to do. Decisions, the repo layout and how to release are in `CLAUDE.md`. Remove finished items in the same commit as the work, and move any decision that still matters to `CLAUDE.md`.

Version 1's features are finished, and were tried out by hand by 2026-12-29. `git log -p PLAN.md` has the milestones. The latest release is `v0.2.0`.

## Before v1 is done
- See the tap's checks pass on GitHub, including the install on a Mac.

## After v1: editable text layers
- A text layer kind that keeps its attributed text and layout, renders with Core Text and caches the result. It stays sharp when transformed.
- Type directly on the canvas, and click a text layer to edit it again. A text inspector covers alignment, line spacing, box wrapping, an anti-aliasing on/off switch, and outline/shadow.
- Rasterize Layer converts a text layer to pixels. Merging, flattening and flattened exports rasterize text automatically. Text layers get a "T" badge in the layers panel.
- In `.wpaint`, a text layer saves its editable text and also a rendered PNG. Exporting to `.ora` keeps only the rendered pixels.
