# MODEL.md — `model.lua` Architecture & Invariants

`model.lua` is a pure-Lua diagram model with zero Pyro runtime dependencies, designed for headless LuaJIT unit testing.

## Shape Model
- **Rect**: `{ id, type = "Rect", x, y, w, h, text }` (`w >= 2`, `h >= 2`; centered label when `w >= 3, h >= 3`).
- **Line**: `{ id, type = "Line", x1, y1, x2, y2, elbow = "hv" | "vh" }`.
- **Arrow**: `{ id, type = "Arrow", x1, y1, x2, y2, elbow = "hv" | "vh", start_snap, end_snap }`.
  - Endpoints snap to any `Rect` edge within 1 cell (`snap_to_rect`).
  - Renders directional arrowhead (`▶ ◀ ▲ ▼` in box-drawing mode, `> < ^ v` in ASCII fallback).
- **Text**: `{ id, type = "Text", x, y, text }`.

## Orthogonal Routing
`route_orthogonal(x1, y1, x2, y2, elbow_mode)` splits diagonal endpoints into two axis-aligned segments (`hv` or `vh`) and emits corner glyphs (`┌ ┐ └ ┘` or `+`).

## Undo / Redo
Every committed mutation (`add_*`, `move_shape`, `set_text`, `delete_shape`, `clear`) pushes a deep snapshot onto `history` (capped at `max_history = 200`) and clears `redo_stack`. Drag previews mutate without pushing snapshots until release, then commit as one atomic undo step.

## `.dio` JSON Codec
`export_dio()` / `import_dio(json)` implement a pure-Lua JSON codec compatible with asciiflow.com (`{ "entities": [ { "type": "Rect"|"Arrow"|"Line"|"Text", ... } ] }`).
