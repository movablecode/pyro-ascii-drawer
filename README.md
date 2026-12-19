# pyro-ascii-drawer

ASCIIFlow-style diagram editor plugin for Pyro (`Workarea TUI` + mouse/keyboard + `.dio` JSON export).

## Commands
- `ascii-drawer:new` — Open the Workarea TUI diagram editor tab
- `ascii-drawer:insert` — Render diagram as ASCII/box-drawing text and insert at active editor cursor (`pyro.buffer.insert`)
- `ascii-drawer:save` — Export diagram to `.dio` JSON (`{ "entities": [...] }`)
- `ascii-drawer:open` — Load diagram from `.dio` JSON

## Controls
- **Tools (`1`–`5` or click toolbar)**: `1` Select, `2` Rect, `3` Line, `4` Arrow, `5` Text
- **Mouse** (when `pyro.term.on_mouse` is available): press = start/select, drag = preview/move, release = commit, wheel = pan
- **Keyboard** (works even when `mouse unavailable`): arrows/`hjkl` move cursor, `Enter`/`Space` draw/commit/select, `u`/`Ctrl+Z` undo, `r`/`Ctrl+Y` redo, `x`/`Backspace` delete, `g` toggle Box-drawing vs ASCII (`+ - |`), `i` insert to editor, `q`/`Esc` close

## Running Tests
```bash
luajit tests/test_model.lua
luajit tests/test_ui.lua
```
