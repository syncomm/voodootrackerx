<img src="./assets/logo/vtx-logo.png" alt="VoodooTracker X" width="800" />

**Voodoo Tracker X: A modern resurrection of the classic 1990s FastTracker-style demo scene tracker.**

_VoodooTracker X_ is a modern macOS re-imagining of the classic scene trackers that inspired a generation of chip-tune and demo-scene musicians. Rebuilt from the ground up with modern tooling and macOS native UI in mind, the goal is to preserve the keyboard-first editing feel, pattern-based workflow, and compatibility with classic module formats — while giving the app a stable, testable, and extendable foundation for a future Pro release and iOS ports.

---

## Download

[`v0.5.0-alpha.1 — Playback & Composition Foundation Alpha`](https://github.com/syncomm/voodootrackerx/releases/tag/v0.5.0-alpha.1)
ships as a Developer ID signed and notarized universal app for macOS 26 or later
on Apple silicon and Intel. The downloadable disk image carries the notarization
ticket. [Download VoodooTrackerX-v0.5.0-alpha.1.dmg](https://github.com/syncomm/voodootrackerx/releases/download/v0.5.0-alpha.1/VoodooTrackerX-v0.5.0-alpha.1.dmg)
· [Release notes](docs/release-notes/v0.5.0-alpha.1.md)

## Try It With Tracker Modules

Good public places to look for tracker modules:

- [Modland](https://www.exotica.org.uk/wiki/Modland) - large searchable module
  archive with FastTracker/ProTracker-era formats.
- [The Mod Archive](https://modarchive.org/) - long-running community archive
  with searchable XM, MOD, and other tracker formats.
- [The Hornet Archive](https://www.hornet.org/music/) - historical demoscene
  music archive with song, sample, program, disk, and contest areas.
- [Amiga Music Preservation / AMP](https://amp.dascene.net/) - Amiga module
  archive and composer database with classic scene context.
- [Scene.org music archive](https://files.scene.org/browse/music/) - broader
  demoscene music archive with tracker releases and related collections.
- [Aminet mods](https://aminet.net/tree?path=mods) - Amiga software archive
  with many module-format directories, including XM and MOD areas.
- [Mirsoft / World of Game MODs](http://www.mirsoft.info/gamemods.php) -
  game-music module archive; useful for historical game tracker music.
- [Pouet](https://www.pouet.net/) - demoscene production/community archive;
  useful for discovering productions and scene context, not just raw module
  downloads.

Only download and use modules you have rights to use. For current VoodooTracker
X testing, prefer `.xm` and `.mod` files before trying broader tracker formats.
Some archives include formats VoodooTracker X does not currently support.

## Current Status

The shipped alpha pairs qualified XM playback with composition, editable pattern
Loop, Undo and export. Pattern and song editing is the next product phase. It
starts with direct instrument, volume and effect field entry before deeper
instrument and sample tools. [Roadmap](docs/roadmap.md)

## Known Limitations

- **Alpha release.** VoodooTracker X requires macOS 26 or later on Intel or
  Apple silicon. The supported tracker workflow is still developing.
- **Compatibility.** Loaded Linear and Amiga XM play read-only. Classic MOD
  opens for metadata inspection. The
  [XM command reference](docs/xm-effect-support.md) explains supported effects
  and intentional FastTracker II differences.
- **Project files.** Supported Linear XM can become an untitled editable copy.
  Loaded Amiga stays read-only. Export XM writes the supported editable subset.
  Save and Save As are planned. See the
  [editable-copy rules](docs/decisions/014-loaded-xm-editable-copy-planning.md).
- **Composition tools.** Direct instrument, volume and effect entry, block
  editing, graphical keymap assignment and deeper envelope and sample editing
  are planned. The [roadmap](docs/roadmap.md) also tracks live channel
  mute and solo and more consistent Space-key transport.
- **Audio export.** Export Audio renders whole songs at 48 kHz to Float32 WAV
  or AAC in an M4A file. Range and stem export are future work.

## Build/Test Quick Start

For source build and verification details, see
[docs/testing.md](docs/testing.md). To start from the repo root:

```bash
xcodebuild -project app/VoodooTrackerX/VoodooTrackerX.xcodeproj -scheme VoodooTrackerX -configuration Debug -destination 'platform=macOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO build
```

## Running the App

After building, launch the debug app:

```bash
open build/Build/Products/Debug/VoodooTrackerX.app
```

For XM files, use `File > Open...` and inspect the read-only tracker grid.
Basic navigation uses `Up`/`Down`, `Page Up`/`Page Down`, `Home`/`End`, and
`Left`/`Right`.

Playback uses the C mixer hosted by the CoreAudio DefaultOutput Audio Unit.

## Developer Audio Comparison

For local candidate and reference renders, follow
[the audio comparison guide](docs/audio-comparison.md). Keep private inputs and
generated audio, captures, traces and reports in approved maintainer-local
evidence locations under `/private/tmp`. Public tests use the repository's
redistributable fixtures. Use `./scripts/bench-render.sh` for Release
render/export measurements.

## Documentation Map

- [docs/README.md](docs/README.md) - concise documentation index for humans and agents.
- [docs/agent-current-state.md](docs/agent-current-state.md) - concise present product and runtime snapshot.
- [docs/audio-comparison.md](docs/audio-comparison.md) - current local-only candidate/reference WAV comparison workflow.
- [docs/xm-effect-support.md](docs/xm-effect-support.md) - public XM effect support matrix for the runtime/offline C mixer adapter path.
- [docs/diagnostic-tools.md](docs/diagnostic-tools.md) - diagnostic script inventory and consolidation plan.
- [docs/roadmap.md](docs/roadmap.md) - the canonical roadmap: completed milestones, current phase, outstanding work, future phases, and release gates.
- [docs/playback-trace.md](docs/playback-trace.md) - runtime trace and capture diagnostics.
- [docs/design/parsed-xm-to-c-mixer-adapter.md](docs/design/parsed-xm-to-c-mixer-adapter.md) - bounded parsed-XM-to-C-mixer adapter design and non-goals.
- [docs/decisions/](docs/decisions) - architecture decision records, including the software mixer transition and C mixer boundary.
- [ADR 012](docs/decisions/012-from-scratch-instrument-sample-composition-model.md) - from-scratch instrument, sample, import, mapping, lifecycle, and release contract.
- [v0.3.0-alpha.2 release notes](docs/release-notes/v0.3.0-alpha.2.md) - shipped Sample Lifecycle Alpha scope, validation, and limitations.
- [v0.3.0-alpha.1 release notes](docs/release-notes/v0.3.0-alpha.1.md) - shipped From-Scratch Composition Alpha scope and limitations.
- [docs/tracker-behavior-spec.md](docs/tracker-behavior-spec.md) - tracker viewport and editor behavior rules.
- [docs/testing.md](docs/testing.md) - local build/test commands, fixture rules, parser smoke tests, and golden snapshot workflow.
- [AGENTS.md](AGENTS.md) - contribution and automation requirements for humans and agents.

## Project Structure

- `app/` - macOS AppKit app and Xcode project.
- `core/ModuleCore/` - core module parsing package.
- `core/MixerCore/` - C-backed mixer core for runtime and offline rendering.
- `tools/` - Swift package command tools, including `mc_dump` and `vtx_render_bounded_xm`.
- `scripts/` - repository checks, golden-test helper, and local audio comparison utilities.
- `tests/` - unit tests, fixtures, and golden snapshots.
- `docs/` - roadmap, design notes, ADRs, testing guidance, and workflow docs.
- `assets/` - public visual assets and placeholders.

## License

MIT - see [LICENSE](LICENSE) for details.
