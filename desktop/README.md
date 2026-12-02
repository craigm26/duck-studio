# Microduck Studio for Windows and Linux (and the browser)

One web front end, two ways to run it: a Tauri 2 desktop app (Windows x64 and
arm64, Linux x86_64 and aarch64) and the same build served as a web page. The
plan and the decisions behind it are in `docs/plans/desktop-and-pose-library.md`.

It looks like the iPhone app because it is drawn from the iPhone app's design
system: `src/theme/palette.css` is generated from StudioKit's `Palette.swift`
(via `StudioKit/Tests/StudioKitTests/Fixtures/desktop/palette.json`), not typed.

## What 0.1 has

- **Play.** The practice duck: MuJoCo physics and Pollen's trained policies,
  driven with W A S D or the arrows, the on-screen stick, or a gamepad. Face
  buttons A/B/X/Y and the mode chips play the duck's skills. Stop is Esc or
  Space, and the red disc. Skates on and off.
- **Moves.** Every skill as a tile, plus the motions you kept.
- **Studio > Poses.** Pose the duck with handles on the picture or a slider and
  number per joint, undo and redo, mirror, keep by name with a description.
  Open and save `.duckpose`.
- **Studio > Motions.** Poses in order, timed, run on the practice duck, kept,
  saved as `.duckintent`.
- **Studio > Draft with words.** Ask for a motion or a pose. Ollama on this
  computer, or your own Claude or OpenAI-compatible key.
- **Settings.** Pond Day, Night Pond, or match the computer.

Not yet: a real duck (needs the Rust side to reach robotd on the LAN), and
everything listed in `docs/desktop/parity.md` as later.

## Run it

```sh
cd desktop
npm install
npm run dev            # browser, http://127.0.0.1:5181
npm test               # file-format tests against StudioKit's fixtures
npm run check          # svelte-check
npm run tauri dev      # the desktop app (needs the system packages below)
npm run tauri build    # installers: .deb + .AppImage on Linux, NSIS .exe on Windows
```

Linux needs `sudo apt install libwebkit2gtk-4.1-dev librsvg2-dev libayatana-appindicator3-dev`
to build. Windows needs WebView2 (already on Windows 11) and the Rust MSVC toolchain.
Builds are local; there is no GitHub Actions workflow.

The Windows installer can be cross-compiled on Linux (done on the Pi 5 for 0.1.0):
`sudo apt install clang lld llvm nsis`, `cargo install cargo-xwin`, a `clang-cl`
on PATH (Debian ships `clang-cl-19`; symlink it), then
`npx tauri build --runner cargo-xwin --target x86_64-pc-windows-msvc`. The result
is unsigned, so SmartScreen warns until there is a code-signing certificate.

## The pinned duck

`scripts/vendor_bench.mjs` copies the practice duck (MuJoCo wasm, scenes,
policies, `duckloop.mjs`, `render.js`, `chat.mjs`) from duckbench `site/` into
`public/bench/` and checks every file against `bench.lock.json`. A duckbench
change fails the build until someone runs `node scripts/vendor_bench.mjs --update`
and commits the new lock, so the desktop duck never changes silently.

The stage repaints the bench scene in the app's stage tokens at load (lavender
walls, cream blocks, orange ball, nothing red) in memory only; the vendored
files stay byte-identical.

## Staying in step with the iPhone app

- Colours: `PaletteExportTests` in StudioKit fails when `Palette.swift` changes
  and `palette.json` was not regenerated.
- Files: `test/files.test.ts` reads the same fixtures StudioKit's
  `BrowserFilesTests` reads, and writes files of the same shape.
- Joint words: the test checks `VOCAB` against the vendored chat vocabulary,
  which is the iPhone's `MotionProposal.jointVocabulary`.
- Screens: `docs/desktop/parity.md`.
