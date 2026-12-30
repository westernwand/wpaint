# Plan: wpaint, a Swift successor to Paintbrush

This file is the project's living plan and the source of truth for what is left to do. Decisions about how the app works are in `CLAUDE.md`. When a step is finished, update this file in the same commit. Remove finished milestones, and move the decisions that still matter to `CLAUDE.md`.

The original SourceForge code sat in `legacy/` while its features were rebuilt, and is kept at the tag `legacy-reference`. It is a reference: we port behaviour from it, not code structure. Layers and real transparency are new features designed into the engine from day one, but the default experience stays simple.

## Repo layout
- `Packages/PaintCore/`: a Swift package holding the drawing engine (documents, layers, tools, file I/O). It builds with `swift build`, tests with `scripts/test.sh`, and only needs the Command Line Tools.
- `App/`: the Mac app (AppKit shell, SwiftUI for panels and settings), with its interface built in code. It stays buildable with SwiftPM and the Command Line Tools, and Xcode is optional for debugging.
- `scripts/`: developer scripts. `scripts/test.sh` runs `swift test` and works around the Command Line Tools intermittently not finding the Swift Testing macro plugin.
- Root: `README.md`, `LICENSE` (GPLv3), `CREDITS.md` (credits Michael Schreiber's Paintbrush), `.gitignore`.

## Finished
Setup, the engine, the app shell, the original's tools, layers, the interface, image operations and retiring `legacy/` are done, and were tried out by hand by 2026-12-29. Their milestones were removed from this file; `git log -p PLAN.md` has them.

## Milestone 7: ship on GitHub via Homebrew (free first)
`v0.1.0` came out on 2026-12-22 and `v0.1.1` on 2026-12-23. The app icon, the tests on GitHub, the release script and workflow, the tap and its cask are done.

Left to do:
- Publish `v0.2.0`, with everything since `v0.1.1`: Lock Transparency, faster large images, Flood Selection, Invert Selection, the new tool list, and pasting into Free Transform.
- See the tap update its cask by itself for the first time, and its checks pass on GitHub.

How releases work:
- `scripts/release.sh 1.2.0` tests, builds, signs and zips a release into `dist/`, with its checksum.
- Pushing a version tag such as `v1.2.0` or `v1.2.0-beta.1` runs that script on GitHub and attaches the files to a draft release, to be published by hand. The tag sets the app's version number.
- GitHub is short of Macs, and had none free for `v0.1.0` or `v0.1.1`. Both were built with the script on a local Mac instead.
- The app stays buildable with SwiftPM and the Command Line Tools, which keeps the build-from-source route open.
- Unnotarized, macOS blocks the first launch, and users approve it with "Open Anyway". The README documents this, and quarantine is never stripped automatically.
- The tap looks for a new release every hour, points the cask at it, and starts its checks (`.github/workflows/update.yml` in the tap). It uses the tap's own permission, so there is no key to look after. Test versions such as `v1.2.0-beta.1` are left out. `scripts/update-cask.sh` does the same by hand.
- GitHub turns off scheduled workflows in a repo that has had no commits for 60 days. The tap's Actions page has a button to turn it on again.

## After v1: editable text layers
- A text layer kind that keeps its attributed text and layout, renders with Core Text and caches the result. It stays sharp when transformed.
- Type directly on the canvas, and click a text layer to edit it again. A text inspector covers alignment, line spacing, box wrapping, an anti-aliasing on/off switch, and outline/shadow.
- Rasterize Layer converts a text layer to pixels. Merging, flattening and flattened exports rasterize text automatically. Text layers get a "T" badge in the layers panel.
- In `.wpaint`, a text layer saves its editable text and also a rendered PNG. Exporting to `.ora` keeps only the rendered pixels.

## Later
- Localization (String Catalog), help book, tablet pressure, layer masks and adjustment layers.
