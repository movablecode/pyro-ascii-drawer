# pyro-ascii-drawer

**Draw ASCII diagrams inside the editor: boxes, arrows, and lines on a grid, finished as plain text — an ASCIIFlow-benchmark plugin.**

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
- **Mouse-first, keyboard-complete:** on pyro 0.7.0+ the tab subscribes to `pyro.term.on_mouse` (press/drag/release to draw and move, wheel to pan); on older pyro it degrades to full keyboard control automatically — nothing breaks
- **Import to editor:** `i` in the drawer (or the insert command) renders the whole canvas and inserts it at the active editor cursor
- **Save/load:** `.dio` JSON export/import, round-trip tested
- **Undo/redo** across all drawing operations

## Commands

| Command | What it does |
| --- | --- |
| `ascii-drawer:new` | Open the diagram editor as a Workarea TUI tab |
| `ascii-drawer:insert` | Render the diagram as text and insert it at the active editor cursor |
| `ascii-drawer:save` | Export the diagram to `.dio` JSON |
| `ascii-drawer:open` | Load a diagram from `.dio` JSON |

## Controls

- **Tools (`1`–`5` or click toolbar):** `1` Select, `2` Rect, `3` Line, `4` Arrow, `5` Text
- **Mouse** (pyro ≥ 0.7.0): press = start/select, drag = preview/move, release = commit, wheel = pan
- **Keyboard** (always available): arrows/`hjkl` move cursor, `Enter`/`Space` draw/commit/select, `u`/`Ctrl+Z` undo, `r`/`Ctrl+Y` redo, `x`/`Backspace` delete, `g` toggle box-drawing vs ASCII (`+ - |`), `i` insert into editor, `q`/`Esc` close

## Running tests

```bash
luajit tests/test_model.lua
luajit tests/test_ui.lua
```

## License

MIT — see [LICENSE](LICENSE).
