# pyro-ascii-drawer

**Draw ASCII diagrams inside the editor: boxes, arrows, and lines on a grid, finished as plain text — an ASCIIFlow-benchmark plugin.**

![ascii-drawer screenshot](docs/screenshot.png)

pyro-ascii-drawer is a lazy-load plugin for [pyro](https://github.com/movablecode/pyro) that opens a diagram editor as a **Workarea TUI tab** inside the editor. You draw boxes, lines, arrows, and text on a grid with mouse or keyboard, then drop the result into any file as plain ASCII text — no image files, no external drawing app, no jumps to the browser.

Built for engineering artifacts that belong in text: **data-flow diagrams, system/architecture structure charts, and screen wireframes** — the stuff you'd otherwise sketch in ASCIIFlow and paste into a README, design doc, or code comment. It is a faithful clone of [ASCIIFlow](https://github.com/lewish/asciiflow/)'s core workflow, including its `.dio` JSON save format (`{ "entities": [...] }`), so diagrams can move between the two.

## Why a tab, not a window (or webview)

The drawer is a real editor tab rendered in the terminal grid — same fonts, same keybindings, same copy/paste as your buffers. It composes with everything else in pyro (split views, commands, undo), and the diagram lands in the buffer through the normal `pyro.buffer` API. Nothing here needs HTML or a webview.

## Identity

- **Type:** lazy plugin (separate repo, plugin-index install), requires **pyro ≥ 0.7.0**
- **Surface:** one Workarea TUI tab (100×30 grid, tools + status bar)
- **Output:** plain text — box-drawing (`┌─┐│└┘`) or pure ASCII (`+ - |`), toggle with `g`
- **Persistence:** `.dio` JSON, ASCIIFlow-compatible entity model (see `MODEL.md`)
- **Permissions:** `fs` only (for `.dio` save/open); draws nothing outside the grid

## Features

- **Grid drawing:** rectangle, line, arrow, free text, select/move/delete — ASCIIFlow toolset
- **Clear selection & focus:** selected shapes render in reverse-video sky blue (`\x1b[7;38;2;90;200;255m`) so they stand out immediately; in mouse mode the cursor cell shows a subtle underline/dot indicator without intrusive block inversion
- **Copy to clipboard & paste:** `c` / `Ctrl+C` copies the selected shape's bounding box (or the whole canvas when nothing is selected) to the system clipboard and internal storage; `v` / `Ctrl+V` pastes directly into the active editor buffer
- **Mouse-first, keyboard-complete:** on pyro 0.7.0+ the tab subscribes to `pyro.term.on_mouse` (press/drag/release to draw and move, wheel to pan); on older pyro it degrades to full keyboard control automatically — nothing breaks
- **Import to editor:** `i` in the drawer (or the insert command) renders the whole canvas and inserts it at the active editor cursor
- **Always-visible hint bar:** permanent bottom shortcut strip (`1:Sel 2:Box ... | i→editor c:copy v:paste x:del u/⇧u undo/redo g:box q:quit`) plus selection action hints
- **Save/load:** `.dio` JSON export/import, round-trip tested
- **Undo/redo** across all drawing operations

## Copy to clipboard

Press `c` or `Ctrl+C` inside the drawer to copy plain text:

- **With a shape selected:** copies only that shape's tight bounding-box ASCII (`w×h`), without surrounding whitespace or other shapes.
- **With nothing selected:** copies the entire canvas (same output as `i` / `doc:render_ascii`).

Copy always writes to two targets:

1. **System clipboard** via `pyro.clipboard.set_text(txt)` (available in pyro ≥ 0.8.1; skipped gracefully on older cores).
2. **Plugin internal storage**, so pressing `v` or `Ctrl+V` immediately pastes the copied region into the active editor buffer via `pyro.buffer.insert`.

The status bar reports the result explicitly:
- `Copied (WxH) to clipboard` — written to both system clipboard and internal storage.
- `Copied (WxH) — clipboard unavailable, Ctrl+V to paste` — stored internally and ready for `v` / `Ctrl+V`.

## Commands

| Command | What it does |
| --- | --- |
| `ascii-drawer:new` | Open the diagram editor as a Workarea TUI tab |
| `ascii-drawer:insert` | Render the diagram as text and insert it at the active editor cursor |
| `ascii-drawer:copy` | Copy the selected shape (or full canvas) to clipboard & internal storage |
| `ascii-drawer:paste` | Paste the last copied ASCII region into the active editor buffer |
| `ascii-drawer:save` | Export the diagram to `.dio` JSON |
| `ascii-drawer:open` | Load a diagram from `.dio` JSON |

## Controls

| Action | Keys / Input |
| --- | --- |
| Tools | `1` Select, `2` Rect/Box, `3` Line, `4` Arrow, `5` Text (or click toolbar) |
| Mouse (pyro ≥ 0.7.0) | Left press = start/select, drag = preview/move, release = commit, wheel = pan |
| Move cursor | Arrow keys or `h` `j` `k` `l` |
| Draw / Select / Commit | `Enter` or `Space` |
| Copy selection / canvas | `c` or `Ctrl+C` |
| Paste copied text to editor | `v` or `Ctrl+V` |
| Insert whole canvas to editor | `i` |
| Delete selected shape | `x` or `Backspace` |
| Undo / Redo | `u` / `Ctrl+Z` (undo), `U` (Shift+U) / `r` / `Ctrl+Y` (redo) |
| Toggle Box-drawing vs ASCII | `g` |
| Cancel draw / Close tab | `Esc` / `q` |

## Running tests

```bash
luajit tests/test_model.lua
luajit tests/test_ui.lua
```

## Changelog

### 0.2.0
- **Selection visibility:** selected shapes now render with reverse-video sky blue (`\x1b[7;38;2;90;200;255m`); mouse mode displays a subtle underlined/dot focus cue at the cursor cell instead of hiding it.
- **Copy & paste:** added `c` / `Ctrl+C` (`M.copy_region` / `ascii-drawer:copy`) to copy either the selected shape's bounding box or the full canvas to `pyro.clipboard.set_text` (when available) and plugin internal storage, plus `v` / `Ctrl+V` (`ascii-drawer:paste`) to insert into the editor buffer.
- **Discoverability:** added a permanent bottom hint bar, contextual `Selected #id — c:copy x:delete ...` status prompt, and `U` (Shift+U) redo binding.
- **Tests:** added pure bbox/copy-region unit tests, UI copy/paste/selection-ANSI tests, and `tests/shot_ux.moon` E2E script.

### 0.1.0
- Initial release: Workarea TUI diagram editor, mouse/keyboard drawing, `.dio` JSON export/import, undo/redo, and headless LuaJIT test suite.

## License

MIT — see [LICENSE](LICENSE).
