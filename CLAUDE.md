# wpaint

A new Swift paint app for macOS, a spiritual successor to the original Paintbrush (sourceforge.net/p/paintbrush, by Michael Schreiber).

## Start here
- `PLAN.md` is the living plan and the source of truth for scope and milestones. Decisions are in this file. Read it before starting work.
- When a step is finished, update `PLAN.md` in the same commit. When a decision changes, update this file in the same commit.
- Work through the milestones in order unless the user says otherwise.

## Fixed decisions (change only if the user asks)
- Name: **wpaint**, all lowercase, even at the start of a sentence. It was called "westernwand's Paintbrush" up to `v0.1.0`. "Paintbrush" now only means Michael Schreiber's original app.
- Bundle ID `io.github.westernwand.wpaint`. Cask token `wpaint`. Swift package and executable `wpaint`.
- Platform: macOS 27 minimum, Apple silicon (arm64) only, with no Intel builds and no availability checks for older macOS.
- License: GPLv3. Keep the original copyright notices and credit the original app in CREDITS.md.
- Rendering: Core Graphics. Write our own pixel code only for what it doesn't offer (flood fill, color picking, undo comparisons).
- Native format: our own package, `.wpaint` (a folder that macOS shows as one file; layout below). OpenRaster (`.ora`) is import and export only. PNG, JPEG, TIFF, BMP, GIF and HEIC are flattened exports.
- v1 text tool behaves like the legacy one: placed text becomes pixels. Editable text layers come after v1.
- Distribution is free:
  - GitHub repo `westernwand/wpaint`, plus the tap `westernwand/homebrew-tap` (cloned at `~/homebrew-tap`).
  - The cask is ad-hoc signed. There is no Apple Developer Program account.
  - Never strip quarantine automatically.
  - Only the prebuilt cask: no build-from-source formula, no updates inside the app (Sparkle), and no paid signing or notarization. Decided on 2026-12-29.

## How the app works (decided, keep it this way)
### Files
- `.wpaint` is a package (a folder that macOS shows as one file):
  - `document.json`: format version, canvas size, and each layer's properties.
  - `layers/<layer ID>.png`: each layer's own pixels, before its transform.
  - `preview.png`: the flattened image, so the work can be recovered without the app.
- Saving rewrites only the layers that changed. Files from a newer format version are refused, not opened with parts missing.
- Files change only when the user saves. A hidden copy of unsaved changes is kept in case of a crash. This replaced autosave and Versions on 2026-12-23.
- Other images, including `.ora`, open as a new, untitled project, so saving can never flatten layers into the original file.
- `.ora` stores only a whole-pixel position per layer, so export applies scale and rotation to the pixels.

### Engine
- Every layer is a raster layer in v1, but the layer type leaves room for other kinds without changing undo or the file format.
- Undo finds what changed by comparing the document before and after each step, so tools don't record anything. A drag is one step. History is limited by memory (512 MB), not by a number of steps.
- Core Graphics' soft light, dodge and burn differ from the W3C formulas, so layered files can look slightly different in other apps.
- In the app, every layer's pixels cover at least the whole canvas, so tools can draw anywhere on any layer.
- Windows use 8-bit sRGB, like the images. Deeper formats made drawing much slower.

### Behaviour
- Fill replaces pixels, so see-through colors can be filled with. Flood Selection matches colors by the same rules, on the current layer, with its own tolerance.
- A selection can have any shape, but only covers what is on the canvas. Moving it leaves a transparent hole, not the background color. "Leave out background color" matches the color exactly.
- Everything pasted opens in Free Transform, as one undo step. Added image files only do if they are larger than the canvas.
- Lock Transparency affects painting and erasing. Moving, transforming, pasting and merging still work, as they act on whole pieces.
- Image-wide changes include hidden and locked layers. Making the canvas smaller keeps what is outside it, and cropping discards it.
- Dropped from the original on purpose: the default file format, the number of undos, hiding the toolbox, the update check, moving to Applications, Find, Jump to Selection and Page Setup.

## Toolchain constraints
- The Command Line Tools (Swift 6.4, macOS 27.3 SDK) are the active toolchain. Don't switch it with `xcode-select -s`.
- Xcode 27.3 is installed but optional, for Instruments, the view debugger and SwiftUI previews. To use it for one command, prefix `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.
- Run tests with `scripts/test.sh` (it passes arguments to `swift test`). Plain `swift test` fails intermittently with the Command Line Tools: `plugin for module 'TestingMacros' not found`.
- Test the engine with `scripts/test.sh --package-path Packages/PaintCore` and the app with `scripts/test.sh --package-path App`. `scripts/build-app.sh` puts the app in `build/`.
- Everything must build and test with the Command Line Tools alone:
  - Build the interface in code. No `.xib`, storyboard or asset catalog (those need Xcode).
  - Tests use Swift Testing (`import Testing`). XCTest is unavailable without Xcode.
  - In SwiftUI, don't use `@State`: its macro plugin only comes with Xcode. Use an `@Observable` model with `@Bindable`.
  - Use `iconutil` / `sips` for icons.

## Repo layout
- The original Paintbrush 2.x Objective-C source (SVN r165) was removed after feature parity. Read it at the tag `legacy-reference`, for example `git show legacy-reference:legacy/SWDocument.m`. Never rewrite history to purge it.
- `Packages/PaintCore/`: the engine (documents, layers, tools, file I/O).
- `App/`: the Mac app (AppKit shell, SwiftUI panels).

## History notes
- Converted from SourceForge SVN with one commit per revision. Each converted commit has a `git-svn-id:` trailer naming the SVN path and revision.
- The SVN side lines are archived as the tags `archive/svn-1.x`, `archive/svn-2.0` and `archive/svn-3.0`.
- `git log --follow legacy-reference -- legacy/<file>` traces a file back through its SVN history.
