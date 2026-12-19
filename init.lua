-- init.lua — Pyro ASCII Drawer Workarea TUI shell (model lives in model.lua).
--
-- Loads as a Pyro main-VM plugin (`vm: "main"`, permissions: { fs: true })
-- and as a plain LuaJIT chunk for headless tests via `loadfile("init.lua")`
-- with a mocked `pyro` global.

local ok_model, model = pcall(require, "model")
if not ok_model then model = nil end

local M = {}

M.COLS = 100
M.ROWS = 30

M._doc = nil
M._term_id = nil
M._cols = M.COLS
M._rows = M.ROWS
M._tool = "select"
M._unicode = true
M._pan_x = 0
M._pan_y = 0
M._cursor_x = 10
M._cursor_y = 5
M._mouse_ok = false
M._status = ""
M._drag = nil
M._kbd_draw = nil
M._text_input = nil
M._last_file = "diagram.dio"
M._clipboard = nil

local TOOL_LABELS = {
    { id = "select", key = "1", label = "[1:Sel]" },
    { id = "rect",   key = "2", label = "[2:Rect]" },
    { id = "line",   key = "3", label = "[3:Line]" },
    { id = "arrow",  key = "4", label = "[4:Arrow]" },
    { id = "text",   key = "5", label = "[5:Text]" },
}

local HINT_LINE = "1:Sel 2:Box 3:Line 4:Arr 5:Txt | i→editor  c:copy  v:paste  x:del  u/⇧u undo/redo  g:box  q:quit"

-- Display column count for UTF-8 strings containing ASCII + single-width BMP symbols (→, ⇧, —, ·).
local function utf8_cols(s)
    local n = 0
    local i = 1
    local len = #s
    while i <= len do
        local b = s:byte(i)
        if b < 0x80 then i = i + 1
        elseif b < 0xE0 then i = i + 2
        elseif b < 0xF0 then i = i + 3
        else i = i + 4
        end
        n = n + 1
    end
    return n
end

local function utf8_trunc(s, max_cols)
    if max_cols <= 0 then return "", 0 end
    local n = 0
    local i = 1
    local len = #s
    while i <= len and n < max_cols do
        local b = s:byte(i)
        if b < 0x80 then i = i + 1
        elseif b < 0xE0 then i = i + 2
        elseif b < 0xF0 then i = i + 3
        else i = i + 4
        end
        n = n + 1
    end
    return s:sub(1, i - 1), n
end

local function selection_status(id)
    if M._mouse_ok then
        return string.format("Selected #%d — c:copy  x:delete  drag:move", id)
    end
    return string.format("Selected #%d — c:copy  x:delete", id)
end

-- Pure function: extract ASCII text + dimensions for the current selection bbox,
-- or the full canvas when nothing is selected.
-- Returns: txt, w, h, scope ("selection" | "canvas" | "empty"), bbox
function M.copy_region(doc, opts)
    if not doc then return "", 0, 0, "empty", nil end
    opts = opts or {}
    local unicode = opts.unicode
    if unicode == nil then unicode = M._unicode end
    local bbox = doc:selected_bbox()
    if bbox then
        local txt = doc:render_shape_ascii(doc.selected_id, { unicode = unicode })
        if #txt > 0 then
            return txt, bbox.w, bbox.h, "selection", bbox
        end
    end
    local g = doc:render_grid({ unicode = unicode })
    if not g.min_x then
        return "", 0, 0, "empty", nil
    end
    local txt = doc:render_ascii({ unicode = unicode })
    local w = g.max_x - g.min_x + 1
    local h = g.max_y - g.min_y + 1
    local full_bbox = { min_x = g.min_x, min_y = g.min_y, max_x = g.max_x, max_y = g.max_y, w = w, h = h }
    return txt, w, h, "canvas", full_bbox
end

local function ensure_doc()
    if not M._doc and model then
        M._doc = model.new_doc()
    end
    return M._doc
end

local function make_preview_shape()
    if not model then return nil end
    local d = M._drag
    if d and d.kind == "draw" then
        if d.tool == "rect" then
            local x, y, w, h = model.normalize_rect(d.x1, d.y1, d.x2, d.y2)
            return { id = -1, type = "Rect", x = x, y = y, w = w, h = h, text = "" }
        elseif d.tool == "line" then
            return { id = -1, type = "Line", x1 = d.x1, y1 = d.y1, x2 = d.x2, y2 = d.y2, elbow = "hv" }
        elseif d.tool == "arrow" then
            local doc = ensure_doc()
            local sx1, sy1 = model.snap_to_rect(doc.shapes, d.x1, d.y1, 1)
            local sx2, sy2 = model.snap_to_rect(doc.shapes, d.x2, d.y2, 1)
            return { id = -1, type = "Arrow", x1 = sx1, y1 = sy1, x2 = sx2, y2 = sy2, elbow = "hv" }
        end
    end
    local kd = M._kbd_draw
    if kd then
        if kd.tool == "rect" then
            local x, y, w, h = model.normalize_rect(kd.x1, kd.y1, M._cursor_x, M._cursor_y)
            return { id = -1, type = "Rect", x = x, y = y, w = w, h = h, text = "" }
        elseif kd.tool == "line" then
            return { id = -1, type = "Line", x1 = kd.x1, y1 = kd.y1, x2 = M._cursor_x, y2 = M._cursor_y, elbow = "hv" }
        elseif kd.tool == "arrow" then
            local doc = ensure_doc()
            local sx1, sy1 = model.snap_to_rect(doc.shapes, kd.x1, kd.y1, 1)
            local sx2, sy2 = model.snap_to_rect(doc.shapes, M._cursor_x, M._cursor_y, 1)
            return { id = -1, type = "Arrow", x1 = sx1, y1 = sy1, x2 = sx2, y2 = sy2, elbow = "hv" }
        end
    end
    return nil
end

M._draw = function()
    if not M._term_id or not pyro or not pyro.term or not pyro.term.write then return end
    local doc = ensure_doc()
    local cols = math.max(20, M._cols)
    local rows = math.max(7, M._rows)
    local out = {}
    out[#out + 1] = "\x1b[2J\x1b[H"

    -- Row 1: Toolbar
    local bar = {}
    local tb_plain = {}
    for _, t in ipairs(TOOL_LABELS) do
        tb_plain[#tb_plain + 1] = t.label
        if M._tool == t.id then
            bar[#bar + 1] = "\x1b[7;36m" .. t.label .. "\x1b[0;48;5;236;38;5;252m"
        else
            bar[#bar + 1] = t.label
        end
    end
    local mode_tag = M._unicode and "[Box]" or "[ASCII]"
    local mouse_tag = M._mouse_ok and "[Mouse]" or "[mouse unavailable]"
    local tb = table.concat(bar, " ") .. "  " .. mode_tag .. "  " .. mouse_tag
    local tb_vis_w = utf8_cols(table.concat(tb_plain, " ") .. "  " .. mode_tag .. "  " .. mouse_tag)
    out[#out + 1] = "\x1b[1;1H\x1b[48;5;236;38;5;252m" .. tb .. string.rep(" ", math.max(0, cols - tb_vis_w)) .. "\x1b[0m"

    -- Rows 2..rows-2: Canvas
    local preview = make_preview_shape()
    local grid = doc:render_grid({ unicode = M._unicode, preview = preview })
    local canvas_h = rows - 3
    for sy = 1, canvas_h do
        local cy = sy + M._pan_y
        local row_buf = { string.format("\x1b[%d;1H", sy + 1) }
        local sel_open = false
        for sx = 1, cols do
            local cx = sx + M._pan_x
            local c = grid.cells[cx .. "," .. cy]
            local is_cur = (cx == M._cursor_x and cy == M._cursor_y)
            local ch = c and c.ch or " "
            if is_cur and M._text_input then
                if sel_open then row_buf[#row_buf + 1] = "\x1b[0m"; sel_open = false end
                row_buf[#row_buf + 1] = "\x1b[7;33m" .. (ch == " " and "_" or ch) .. "\x1b[0m"
            elseif is_cur and not M._mouse_ok then
                if sel_open then row_buf[#row_buf + 1] = "\x1b[0m"; sel_open = false end
                row_buf[#row_buf + 1] = "\x1b[7m" .. ch .. "\x1b[0m"
            elseif is_cur and M._mouse_ok then
                if sel_open then row_buf[#row_buf + 1] = "\x1b[0m"; sel_open = false end
                if c and c.selected then
                    row_buf[#row_buf + 1] = "\x1b[4;7;38;2;90;200;255m" .. ch .. "\x1b[0m"
                elseif ch == " " then
                    row_buf[#row_buf + 1] = "\x1b[4;38;5;244m" .. (M._unicode and "·" or ".") .. "\x1b[0m"
                else
                    row_buf[#row_buf + 1] = "\x1b[4m" .. ch .. "\x1b[0m"
                end
            elseif c and c.selected then
                if not sel_open then
                    row_buf[#row_buf + 1] = "\x1b[7;38;2;90;200;255m"
                    sel_open = true
                end
                row_buf[#row_buf + 1] = ch
            else
                if sel_open then row_buf[#row_buf + 1] = "\x1b[0m"; sel_open = false end
                row_buf[#row_buf + 1] = ch
            end
        end
        if sel_open then row_buf[#row_buf + 1] = "\x1b[0m" end
        out[#out + 1] = table.concat(row_buf)
    end

    -- Row rows-1: Status bar
    local status_str
    if M._text_input then
        status_str = string.format("TEXT (%d,%d): %s_  [Enter=Commit Esc=Cancel]",
            M._text_input.x, M._text_input.y, M._text_input.buf)
    else
        local mouse_note = M._mouse_ok and "" or " | mouse unavailable"
        local msg = (M._status ~= "" and (" | " .. M._status) or "")
        status_str = string.format("Tool:%s | Shapes:%d | Cur:(%d,%d) Pan:(%d,%d)%s%s",
            M._tool, #doc.shapes, M._cursor_x, M._cursor_y, M._pan_x, M._pan_y, mouse_note, msg)
    end
    local st_fit, st_w = utf8_trunc(status_str, cols)
    out[#out + 1] = string.format("\x1b[%d;1H\x1b[48;5;236;38;5;250m%s%s\x1b[0m",
        rows - 1, st_fit, string.rep(" ", math.max(0, cols - st_w)))

    -- Row rows: Permanent hint bar
    local hint_fit, hint_w = utf8_trunc(HINT_LINE, cols)
    out[#out + 1] = string.format("\x1b[%d;1H\x1b[48;5;234;38;5;248m%s%s\x1b[0m",
        rows, hint_fit, string.rep(" ", math.max(0, cols - hint_w)))

    pyro.term.write(M._term_id, table.concat(out))
end

local function screen_to_canvas(col, row)
    return col + M._pan_x, (row - 1) + M._pan_y
end

local function commit_draw(tool, x1, y1, x2, y2)
    local doc = ensure_doc()
    if tool == "rect" then
        local x, y, w, h = model.normalize_rect(x1, y1, x2, y2)
        doc:add_rect(x, y, w, h, "")
        M._status = string.format("Rect %dx%d", w, h)
    elseif tool == "line" then
        doc:add_line(x1, y1, x2, y2, "hv")
        M._status = "Line added"
    elseif tool == "arrow" then
        doc:add_arrow(x1, y1, x2, y2, { snap = true, elbow = "hv" })
        M._status = "Arrow added"
    end
end

M._on_mouse = function(ev)
    if type(ev) ~= "table" or not M._term_id then return end
    local doc = ensure_doc()
    local col = math.floor(tonumber(ev.col) or 1)
    local row = math.floor(tonumber(ev.row) or 1)

    if ev.type == "wheel" then
        local dx = tonumber(ev.dx) or 0
        local dy = tonumber(ev.dy) or 0
        M._pan_x = M._pan_x + (dx >= 0 and math.floor(dx + 0.5) or math.ceil(dx - 0.5))
        M._pan_y = M._pan_y + (dy >= 0 and math.floor(dy + 0.5) or math.ceil(dy - 0.5))
        M._status = string.format("Pan (%d,%d)", M._pan_x, M._pan_y)
        M._draw()
        return
    end

    if ev.type == "press" and ev.button == "left" then
        if row == 1 then
            -- Toolbar click check
            local x = 1
            for _, t in ipairs(TOOL_LABELS) do
                local w = #t.label
                if col >= x and col <= x + w - 1 then
                    M._tool = t.id
                    M._kbd_draw = nil
                    M._status = "Tool: " .. t.id
                    M._draw()
                    return
                end
                x = x + w + 1
            end
            return
        end
        if row >= M._rows - 1 then return end

        local cx, cy = screen_to_canvas(col, row)
        M._cursor_x, M._cursor_y = cx, cy

        if M._tool == "select" then
            local hit = doc:hit_test(cx, cy)
            doc.selected_id = hit
            if hit then
                M._drag = {
                    kind = "move",
                    id = hit,
                    start_x = cx,
                    start_y = cy,
                    last_x = cx,
                    last_y = cy,
                    moved = false,
                }
                M._status = selection_status(hit)
            else
                M._drag = nil
                M._status = "Cleared selection"
            end
        elseif M._tool == "rect" or M._tool == "line" or M._tool == "arrow" then
            M._drag = {
                kind = "draw",
                tool = M._tool,
                x1 = cx,
                y1 = cy,
                x2 = cx,
                y2 = cy,
                last_x = cx,
                last_y = cy,
            }
        elseif M._tool == "text" then
            M._text_input = { x = cx, y = cy, buf = "" }
            M._status = "Type text + Enter"
        end
        M._draw()
    elseif ev.type == "drag" then
        local d = M._drag
        if not d then return end
        local cx, cy = screen_to_canvas(col, row)
        -- Throttle by cell change per SPEC_MOUSE.md
        if cx == d.last_x and cy == d.last_y then return end
        if d.kind == "move" then
            local step_dx = cx - d.last_x
            local step_dy = cy - d.last_y
            doc:move_shape(d.id, step_dx, step_dy, false)
            d.moved = true
            d.last_x, d.last_y = cx, cy
        elseif d.kind == "draw" then
            d.x2, d.y2 = cx, cy
            d.last_x, d.last_y = cx, cy
        end
        M._cursor_x, M._cursor_y = cx, cy
        M._draw()
    elseif ev.type == "release" then
        local d = M._drag
        if not d then return end
        M._drag = nil
        local cx, cy = screen_to_canvas(col, row)
        if d.kind == "move" then
            if d.moved then
                -- Revert incremental preview move, then commit single undoable move
                local total_dx = d.last_x - d.start_x
                local total_dy = d.last_y - d.start_y
                doc:move_shape(d.id, -total_dx, -total_dy, false)
                doc:move_shape(d.id, total_dx, total_dy, true)
                M._status = string.format("Moved #%d (%+d,%+d)", d.id, total_dx, total_dy)
            end
        elseif d.kind == "draw" then
            commit_draw(d.tool, d.x1, d.y1, cx, cy)
        end
        M._draw()
    end
end

local function close_ui()
    if M._term_id and pyro and pyro.term and pyro.term.close then
        local tid = M._term_id
        M._term_id = nil
        pyro.term.close(tid)
    else
        M._term_id = nil
    end
end

local function handle_single_key(key)
    local doc = ensure_doc()

    if M._text_input then
        if key == "ESC" then
            M._text_input = nil
            M._status = "Text cancelled"
        elseif key == "ENTER" then
            if #M._text_input.buf > 0 then
                doc:add_text(M._text_input.x, M._text_input.y, M._text_input.buf)
                M._status = "Text added"
            end
            M._text_input = nil
        elseif key == "BACKSPACE" then
            local b = M._text_input.buf
            if #b > 0 then
                M._text_input.buf = b:sub(1, #b - 1)
            end
        elseif #key == 1 and key:byte() >= 32 and key:byte() <= 126 then
            M._text_input.buf = M._text_input.buf .. key
        end
        M._draw()
        return
    end

    if key == "1" then M._tool = "select"; M._kbd_draw = nil; M._status = "Tool: select"
    elseif key == "2" then M._tool = "rect"; M._kbd_draw = nil; M._status = "Tool: rect"
    elseif key == "3" then M._tool = "line"; M._kbd_draw = nil; M._status = "Tool: line"
    elseif key == "4" then M._tool = "arrow"; M._kbd_draw = nil; M._status = "Tool: arrow"
    elseif key == "5" then M._tool = "text"; M._kbd_draw = nil; M._status = "Tool: text"
    elseif key == "UP" or key == "k" then M._cursor_y = M._cursor_y - 1
    elseif key == "DOWN" or key == "j" then M._cursor_y = M._cursor_y + 1
    elseif key == "LEFT" or key == "h" then M._cursor_x = M._cursor_x - 1
    elseif key == "RIGHT" or key == "l" then M._cursor_x = M._cursor_x + 1
    elseif key == "ENTER" or key == " " then
        if M._tool == "select" then
            doc.selected_id = doc:hit_test(M._cursor_x, M._cursor_y)
            M._status = doc.selected_id and selection_status(doc.selected_id) or "No shape at cursor"
        elseif M._tool == "text" then
            M._text_input = { x = M._cursor_x, y = M._cursor_y, buf = "" }
            M._status = "Type text + Enter"
        elseif M._kbd_draw then
            commit_draw(M._kbd_draw.tool, M._kbd_draw.x1, M._kbd_draw.y1, M._cursor_x, M._cursor_y)
            M._kbd_draw = nil
        else
            M._kbd_draw = { tool = M._tool, x1 = M._cursor_x, y1 = M._cursor_y }
            M._status = "Drawing " .. M._tool .. " (move + Enter)"
        end
    elseif key == "u" or key == "CTRL_Z" then
        M._status = doc:undo() and "Undo" or "Nothing to undo"
    elseif key == "r" or key == "U" or key == "CTRL_Y" then
        M._status = doc:redo() and "Redo" or "Nothing to redo"
    elseif key == "c" or key == "CTRL_C" then
        M.cmd_copy()
        return
    elseif key == "v" or key == "CTRL_V" then
        M.cmd_paste()
        return
    elseif key == "x" or key == "BACKSPACE" then
        if doc.selected_id and doc:delete_shape(doc.selected_id) then
            M._status = "Deleted"
        end
    elseif key == "g" then
        M._unicode = not M._unicode
        M._status = M._unicode and "Box-drawing ON" or "ASCII fallback ON"
    elseif key == "i" then
        M.cmd_insert()
        return
    elseif key == "ESC" then
        if M._kbd_draw then
            M._kbd_draw = nil
            M._status = "Cancelled"
        else
            close_ui()
            return
        end
    elseif key == "q" then
        close_ui()
        return
    end
    M._draw()
end

M._on_input = function(_tid, bytes)
    if type(bytes) ~= "string" then return end
    local i = 1
    while i <= #bytes do
        local b = bytes:byte(i)
        if b == 27 then -- ESC or CSI sequence
            if bytes:sub(i, i + 2) == "\x1b[A" then handle_single_key("UP"); i = i + 3
            elseif bytes:sub(i, i + 2) == "\x1b[B" then handle_single_key("DOWN"); i = i + 3
            elseif bytes:sub(i, i + 2) == "\x1b[C" then handle_single_key("RIGHT"); i = i + 3
            elseif bytes:sub(i, i + 2) == "\x1b[D" then handle_single_key("LEFT"); i = i + 3
            else handle_single_key("ESC"); i = i + 1
            end
        elseif b == 13 or b == 10 then
            handle_single_key("ENTER"); i = i + 1
        elseif b == 127 or b == 8 then
            handle_single_key("BACKSPACE"); i = i + 1
        elseif b == 3 then
            handle_single_key("CTRL_C"); i = i + 1
        elseif b == 22 then
            handle_single_key("CTRL_V"); i = i + 1
        elseif b == 26 then
            handle_single_key("CTRL_Z"); i = i + 1
        elseif b == 25 then
            handle_single_key("CTRL_Y"); i = i + 1
        else
            handle_single_key(bytes:sub(i, i)); i = i + 1
        end
    end
end

function M.cmd_new()
    ensure_doc()
    if M._term_id then return M._term_id end
    if not pyro or not pyro.tui or not pyro.tui.open then return nil end

    M._cols = M.COLS
    M._rows = M.ROWS
    M._drag = nil
    M._kbd_draw = nil
    M._text_input = nil

    local tid = pyro.tui.open({
        kind = "workarea",
        title = "ASCII Drawer",
        cols = M._cols,
        rows = M._rows,
        on_input = function(id, bytes) M._on_input(id, bytes) end,
        on_resize = function(_id, cols, rows)
            M._cols = cols or M._cols
            M._rows = rows or M._rows
            M._draw()
        end,
        on_close = function(_id)
            M._term_id = nil
            M._drag = nil
            M._kbd_draw = nil
        end,
    })
    M._term_id = tid

    if tid and pyro.term and type(pyro.term.on_mouse) == "function" then
        local ok_m = pcall(pyro.term.on_mouse, tid, M._on_mouse)
        M._mouse_ok = ok_m and true or false
    else
        M._mouse_ok = false
    end
    M._status = M._mouse_ok and "Ready" or "mouse unavailable"
    M._draw()
    return tid
end

local function insert_into_buffer(txt, ok_msg)
    if pyro and pyro.buffer and type(pyro.buffer.insert) == "function" then
        pyro.buffer.insert(txt)
        M._status = ok_msg
        M._draw()
        return true
    elseif pyro and type(pyro.insert) == "function" then
        pyro.insert(txt)
        M._status = ok_msg
        M._draw()
        return true
    else
        M._status = "pyro.buffer.insert unavailable"
        M._draw()
        return false
    end
end

function M.cmd_copy()
    local doc = ensure_doc()
    local txt, w, h = M.copy_region(doc, { unicode = M._unicode })
    if #txt == 0 then
        M._status = "Nothing to copy"
        M._draw()
        return false, ""
    end
    M._clipboard = txt
    local clip_ok = false
    if pyro and pyro.clipboard and type(pyro.clipboard.set_text) == "function" then
        local ok = pcall(pyro.clipboard.set_text, txt)
        clip_ok = ok and true or false
    end
    if clip_ok then
        M._status = string.format("Copied (%dx%d) to clipboard", w, h)
    else
        M._status = string.format("Copied (%dx%d) — clipboard unavailable, Ctrl+V to paste", w, h)
    end
    M._draw()
    return true, txt
end

function M.cmd_paste()
    local txt = M._clipboard
    if not txt or #txt == 0 then
        M._status = "Nothing copied — press c first"
        M._draw()
        return false
    end
    return insert_into_buffer(txt, "Pasted into buffer")
end

function M.cmd_insert()
    local doc = ensure_doc()
    local txt = doc:render_ascii({ unicode = M._unicode })
    if #txt == 0 then
        M._status = "Nothing to insert"
        M._draw()
        return false
    end
    return insert_into_buffer(txt, "Inserted into buffer")
end

function M.cmd_save(path)
    local p = path or M._last_file
    local doc = ensure_doc()
    local json_str = doc:export_dio()
    local f, err = io.open(p, "w")
    if not f then
        M._status = "Save failed: " .. tostring(err)
        M._draw()
        return false, err
    end
    f:write(json_str)
    f:close()
    M._last_file = p
    M._status = "Saved " .. p
    M._draw()
    return true
end

function M.cmd_open(path)
    local p = path or M._last_file
    local f, err = io.open(p, "r")
    if not f then
        M._status = "Open failed: " .. tostring(err)
        M._draw()
        return false, err
    end
    local raw = f:read("*a")
    f:close()
    local doc = ensure_doc()
    local ok, ierr = doc:import_dio(raw)
    if not ok then
        M._status = "Invalid .dio: " .. tostring(ierr)
        M._draw()
        return false, ierr
    end
    M._last_file = p
    M._status = "Opened " .. p
    M._draw()
    return true
end

if pyro and type(pyro.command) == "function" then
    pyro.command("new",    function() M.cmd_new() end,    "ASCII Drawer: New / Open Workarea")
    pyro.command("insert", function() M.cmd_insert() end, "ASCII Drawer: Insert ASCII at Cursor")
    pyro.command("copy",   function() M.cmd_copy() end,   "ASCII Drawer: Copy Selection / Canvas")
    pyro.command("paste",  function() M.cmd_paste() end,  "ASCII Drawer: Paste Copied ASCII to Buffer")
    pyro.command("save",   function(arg) M.cmd_save(arg) end, "ASCII Drawer: Save .dio JSON")
    pyro.command("open",   function(arg) M.cmd_open(arg) end, "ASCII Drawer: Open .dio JSON")
end

return M
