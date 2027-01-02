# wpaint

A paint app for macOS in Swift, a spiritual successor to Michael Schreiber's Paintbrush (sourceforge.net/p/paintbrush). It adds layers and real transparency, but the default experience stays simple.

- `PLAN.md` says what is left to do. Read it before starting a new feature or a release, and update it in the same commit as the work. Remove what is finished.
- This file holds the decisions. When one changes, update it in the same commit.

## Commands
- Engine tests: `scripts/test.sh --package-path Packages/PaintCore`
- App tests: `scripts/test.sh --package-path App` (add `--filter SelectionTests` for one suite)
- Build the app: `scripts/build-app.sh`, then `open build/wpaint.app`. It replaces that app, so check first that it isn't running.
- The two test commands use separate build folders, so they can run at the same time. Run both after changing the engine.
- Don't use plain `swift test`. With the Command Line Tools it sometimes fails with `plugin for module 'TestingMacros' not found`, which the script works around.

## Layout
- `Packages/PaintCore/`: the engine (documents, layers, drawing, file formats). It has no interface code.
- `App/`: the Mac app. AppKit for windows, menus and the canvas, and SwiftUI for panels and dialogs.
- `~/homebrew-tap`: a clone of the Homebrew tap, `westernwand/homebrew-tap`.
- The original app's Objective-C source is only at the tag `legacy-reference`, for example `git show legacy-reference:legacy/SWDocument.m`. Copy its behaviour, not its structure.

## Toolchain
Everything must build and test with the Command Line Tools alone (Swift 6.4, macOS 27.3 SDK):
- Build the interface in code. No `.xib`, storyboard or asset catalog.
- Write tests with Swift Testing (`import Testing`), not XCTest.
- In SwiftUI, don't use `@State`, because its macro plugin only comes with Xcode. Use an `@Observable` model with `@Bindable`.
- Make icons with `iconutil` and `sips`.
- Don't run `xcode-select -s`. To use Xcode for one command, prefix it with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

## Fixed decisions (change only if the user asks)
- The name is **wpaint**, in lowercase even at the start of a sentence. "Paintbrush" only means the original app.
- The bundle ID is `io.github.westernwand.wpaint`.
- macOS 27 or later on Apple silicon only: no Intel builds, and no availability checks for older versions.
- GPLv3. Keep the original copyright notices, and credit the original app in `CREDITS.md`.
- Draw with Core Graphics. Write our own pixel code only for what it doesn't offer, such as flood fill, or does too slowly.
- Distribution is free, through the prebuilt Homebrew cask and GitHub Releases. No build-from-source formula, no updates inside the app (Sparkle), and no paid signing or notarization.
- Never strip quarantine automatically. macOS blocks the first launch, and the README tells users how to approve it.
- Never rewrite history. The commits converted from SVN and the `archive/svn-*` tags stay.

## How the app works
### Files
- `.wpaint` is a folder that macOS shows as one file:
  - `document.json`: format version, canvas size, and each layer's properties and editable text.
  - `layers/<layer ID>.png`: each layer's own pixels, before its transform.
  - `preview.png`: the flattened image, so the work can be recovered without the app.
- Saving rewrites only the layers that changed. Files from a newer format version are refused, not opened with parts missing. Each file gets the oldest version that can hold it: 2 with text layers, otherwise 1.
- Opening a file shows text as its saved pixels, so it looks the same without its fonts.
- Files change only when the user saves. There is no autosave or Versions, only a hidden copy of unsaved changes in case of a crash.
- Every other format, including `.ora`, opens as a new, untitled project and is written only by Export. Saving can then never flatten layers into the original file.
- `.ora` stores only a whole-pixel position per layer, so export applies scale and rotation to the pixels.

### Engine
- Undo compares the document before and after each step, so tools don't record anything. A drag is one step. History is limited by memory, not by a number of steps.
- Layers hold pixels or text. A text layer is drawn again from its text whenever it is scaled or turned, so it stays sharp. Its pixels only cover the text, and tools can't draw on it.
- Image-wide changes keep text editable. Merging and flattening turn it into pixels.
- In the app, every pixel layer covers at least the whole canvas, so tools can draw anywhere on any layer.
- Windows use 8-bit sRGB, like the images. Deeper formats made drawing much slower.
- Core Graphics' soft light, dodge and burn differ from the W3C formulas, so layered files can look slightly different in other apps. This is accepted.

### Behaviour
- Fill replaces pixels, so see-through colors can be filled with. Flood Selection matches colors by the same rules, on the current layer, with its own tolerance.
- A selection can have any shape, but only covers what is on the canvas. Moving it leaves a transparent hole, not the background color.
- "Leave out background color" matches the color exactly.
- Everything pasted opens in Free Transform, as one undo step. Added image files only do if they are larger than the canvas.
- The Text tool types into a text box over the canvas (`TextEditor`), and each text is its own layer. Anything that takes over finishes the text, and only Escape or Cancel drops it.
- Text must not move when its box closes. The text box uses TextKit 1, which lets `TextEditor` put each line where Core Text will draw it. Left alone, neither TextKit version matches. `LanguageTests` checks this in many scripts, and with emoji.
- Drawing, erasing, cutting and moving a selection beep on a text layer, until Layer > Rasterize Layer. Pasting there makes a new layer.
- Free Transform stretches a text layer's pixels while dragging, and draws the text again at the end.
- The left strip only has the tools. The colors and the chosen tool's options are in the bar across the top (`OptionsBar`), which is always there. It has a second row with the Text tool, whether or not there is text, so the image only moves when the tool changes.
- With the Text tool, the bar shows everything about the active text layer's look, without popups other than the font list. While typing, it changes the selected letters, or all of them if none are selected. Quick changes of the same kind join into one undo step.
- The text box can't show outlines, shadows or hard edges. They appear when the text is finished.
- The font list (`FontPicker`) shows fonts on the text as you move through it. Return or a click keeps one as a single undo step, Escape goes back, and clicking elsewhere keeps what is shown.
- Ask before anything replaces a missing font.
- Lock Transparency affects painting and erasing. Moving, transforming, pasting and merging still work.
- Image-wide changes include hidden and locked layers. Making the canvas smaller keeps what is outside it, and cropping discards it.
- Dropped from the original on purpose: the default file format, the number of undos, hiding the toolbox, the update check, moving to Applications, Find, Jump to Selection and Page Setup.

## Releases
Only release when the user asks. For version 1.2.0:
1. Commit everything, and tag that commit `v1.2.0`. The tag sets the app's version number.
2. Run `scripts/release.sh 1.2.0`. It tests, builds, signs and zips into `dist/`, and refuses to run with uncommitted changes.
3. Push `main` and the tag. GitHub builds it again and makes a draft release.
4. The user adds what's new to the draft and publishes it.
5. Update the version in `README.md`.

- If GitHub has no free Mac, the job fails after 15 minutes with "not acquired by Runner". That isn't a test failure. Run it again, or attach both files from `dist/` to a release by hand.
- The tap looks for a published release every hour, updates its cask and starts its checks. To do it at once, run "Update the cask" on the tap's Actions page. `scripts/update-cask.sh 1.2.0` does the same by hand, without committing.
- GitHub turns that schedule off after 60 days without a commit to the tap. The tap's Actions page can turn it on again.
- Test versions such as `v1.2.0-beta.1` become prereleases, and never reach Homebrew.
- After changing the tap, run `brew style .` in it. Its Linux job leaves out the audits that need a Mac, and its Mac job runs them all.
