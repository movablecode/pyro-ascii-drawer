-- tests/test_ui.lua — Headless UI tests for init.lua with mocked pyro.tui & pyro.term.
package.path = "./?.lua;" .. package.path

local fails = 0
local total = 0
local function t(name, fn)
    total = total + 1
    local ok, err = pcall(fn)
    if ok then
        print("ok   " .. name)
    else
        fails = fails + 1
        print("FAIL " .. name .. ": " .. tostring(err))
    end
end
local function eq(a, b, msg)
    if a ~= b then
        error((msg and msg .. ": " or "") .. "expected " .. tostring(b) .. ", got " .. tostring(a), 2)
    end
end
local function truthy(a, msg)
    if not a then error(msg or "expected truthy", 2) end
end

local function make_mock(opts)
    opts = opts or {}
    local mock = {
        opens = 0,
        closes = 0,
        writes = {},
        mouse_subs = 0,
        on_mouse_cb = nil,
        inserted = {},
        clipboard = {},
        commands = {},
        next_tid = 1,
    }
    local tui = {
        open = function(spec)
            mock.opens = mock.opens + 1
            mock.last_open = spec
            local tid = mock.next_tid
            mock.next_tid = mock.next_tid + 1
            return tid
        end,
    }
    local term = {
        write = function(tid, data)
            mock.writes[#mock.writes + 1] = { tid = tid, data = data }
        end,
        close = function(tid)
            mock.closes = mock.closes + 1
            if mock.last_open and mock.last_open.on_close then
                mock.last_open.on_close(tid)
            end
        end,
    }
    if not opts.no_mouse then
        term.on_mouse = function(tid, fn)
            mock.mouse_subs = mock.mouse_subs + 1
            mock.on_mouse_cb = fn
            return true
        end
    end
    local buffer = {
        insert = function(txt)
            mock.inserted[#mock.inserted + 1] = txt
        end,
    }
    mock.pyro = {
        tui = tui,
        term = term,
        buffer = buffer,
        command = function(name, fn, desc)
            mock.commands[name] = { fn = fn, desc = desc }
        end,
    }
    if not opts.no_clipboard then
        mock.pyro.clipboard = {
            set_text = function(txt)
                mock.clipboard[#mock.clipboard + 1] = txt
            end,
        }
    end
    return mock
end

local function load_ui(opts)
    local mock = make_mock(opts)
    local env = setmetatable({ pyro = mock.pyro, os = os, io = io, package = package }, { __index = _G })
    local chunk = assert(loadfile("init.lua"))
    setfenv(chunk, env)
    local M = chunk()
    return M, mock
end

t("registers 4 commands and does not auto-open", function()
    local M, mock = load_ui()
    truthy(mock.commands["new"])
    truthy(mock.commands["insert"])
    truthy(mock.commands["save"])
    truthy(mock.commands["open"])
    eq(mock.opens, 0)
end)

t("cmd_new opens workarea TUI and subscribes to pyro.term.on_mouse", function()
    local M, mock = load_ui()
    local tid = M.cmd_new()
    eq(tid, 1)
    eq(mock.opens, 1)
    eq(mock.last_open.kind, "workarea")
    eq(mock.mouse_subs, 1)
    eq(M._mouse_ok, true)
    truthy(#mock.writes >= 1)
end)

t("graceful degrade when pyro.term.on_mouse is nil -> keyboard-only + status", function()
    local M, mock = load_ui({ no_mouse = true })
    M.cmd_new()
    eq(M._mouse_ok, false)
    local last_w = mock.writes[#mock.writes].data
    truthy(last_w:find("mouse unavailable", 1, true), "missing mouse unavailable notice")

    -- Keyboard drawing: select tool 2 (Rect), move cursor, Enter, move, Enter
    M._on_input(M._term_id, "2")
    eq(M._tool, "rect")
    M._on_input(M._term_id, "\r")
    M._on_input(M._term_id, "\x1b[C\x1b[C\x1b[C\x1b[B\x1b[B")
    M._on_input(M._term_id, "\r")
    eq(#M._doc.shapes, 1)
    eq(M._doc.shapes[1].type, "Rect")
end)

t("mouse press/drag/release draws Rect and snapped Arrow", function()
    local M, mock = load_ui()
    M.cmd_new()
    local cb = mock.on_mouse_cb
    -- Switch to Rect via toolbar click at col 9, row 1 ("[2:Rect]")
    cb({ type = "press", col = 9, row = 1, button = "left", shift = false, ctrl = false, alt = false })
    eq(M._tool, "rect")
    -- Draw rect (5,3)..(10,6) in screen coords -> canvas (5,2)..(10,5)
    cb({ type = "press",   col = 5,  row = 3, button = "left", shift = false, ctrl = false, alt = false })
    cb({ type = "drag",    col = 8,  row = 5, button = "left", shift = false, ctrl = false, alt = false })
    cb({ type = "drag",    col = 8,  row = 5, button = "left", shift = false, ctrl = false, alt = false }) -- throttled dup
    cb({ type = "release", col = 10, row = 6, button = "left", shift = false, ctrl = false, alt = false })
    eq(#M._doc.shapes, 1)
    eq(M._doc.shapes[1].x, 5); eq(M._doc.shapes[1].y, 2); eq(M._doc.shapes[1].w, 6); eq(M._doc.shapes[1].h, 4)

    -- Switch to Arrow via key '4' and draw from 1 cell off rect right edge (11,3) -> (18,3)
    M._on_input(M._term_id, "4")
    cb({ type = "press",   col = 11, row = 4, button = "left", shift = false, ctrl = false, alt = false })
    cb({ type = "drag",    col = 18, row = 4, button = "left", shift = false, ctrl = false, alt = false })
    cb({ type = "release", col = 18, row = 4, button = "left", shift = false, ctrl = false, alt = false })
    eq(#M._doc.shapes, 2)
    eq(M._doc.shapes[2].type, "Arrow")
    eq(M._doc.shapes[2].x1, 10, "arrow snapped to rect right edge x=10")
end)

t("mouse select drag moves shape as 1 atomic undo step + wheel pans", function()
    local M, mock = load_ui()
    M.cmd_new()
    M._doc:add_rect(5, 5, 4, 3, "B")
    local cb = mock.on_mouse_cb
    cb({ type = "press",   col = 5, row = 6, button = "left", shift = false, ctrl = false, alt = false })
    cb({ type = "drag",    col = 7, row = 7, button = "left", shift = false, ctrl = false, alt = false })
    cb({ type = "release", col = 7, row = 7, button = "left", shift = false, ctrl = false, alt = false })
    eq(M._doc.shapes[1].x, 7); eq(M._doc.shapes[1].y, 6)
    M._on_input(M._term_id, "u")
    eq(M._doc.shapes[1].x, 5); eq(M._doc.shapes[1].y, 5)

    cb({ type = "wheel", col = 10, row = 10, dx = 2, dy = -3, shift = false, ctrl = false, alt = false })
    eq(M._pan_x, 2); eq(M._pan_y, -3)
end)

t("cmd_insert inserts rendered ASCII and cmd_save/open roundtrips .dio", function()
    local M, mock = load_ui()
    M.cmd_new()
    M._doc:add_rect(1, 1, 5, 3, "HI")
    truthy(M.cmd_insert())
    eq(#mock.inserted, 1)
    truthy(mock.inserted[1]:find("┌───┐", 1, true))

    local tmp = os.tmpname() .. ".dio"
    truthy(M.cmd_save(tmp))
    M._doc:clear()
    eq(#M._doc.shapes, 0)
    truthy(M.cmd_open(tmp))
    eq(#M._doc.shapes, 1)
    eq(M._doc.shapes[1].text, "HI")
    os.remove(tmp)
end)

t("ASCII fallback toggle (g) and close (q)", function()
    local M, mock = load_ui()
    M.cmd_new()
    M._doc:add_rect(1, 1, 4, 3, "")
    M._on_input(M._term_id, "g")
    eq(M._unicode, false)
    local last_w = mock.writes[#mock.writes].data
    truthy(last_w:find("+--+", 1, true), "expected ASCII box chars after 'g'")
    M._on_input(M._term_id, "q")
    eq(mock.closes, 1)
    eq(M._term_id, nil)
end)

t("M.copy_region pure function extracts selected bbox or full canvas", function()
    local M = load_ui()
    local model = require("model")
    local doc = model.new_doc()

    local empty_txt, ew, eh, escope = M.copy_region(doc)
    eq(empty_txt, ""); eq(ew, 0); eq(eh, 0); eq(escope, "empty")

    local r1 = doc:add_rect(2, 2, 5, 3, "A")
    local r2 = doc:add_rect(12, 2, 5, 3, "B")
    doc.selected_id = r1.id

    local sel_txt, sw, sh, sscope, sbbox = M.copy_region(doc, { unicode = true })
    eq(sscope, "selection")
    eq(sw, 5); eq(sh, 3)
    eq(sbbox.min_x, 2); eq(sbbox.min_y, 2)
    eq(sel_txt, "┌───┐\n│ A │\n└───┘")
    eq(sel_txt:find("B", 1, true), nil)

    local sel_asc = M.copy_region(doc, { unicode = false })
    eq(sel_asc, "+---+\n| A |\n+---+")

    -- Nothing selected -> full canvas (same as doc:render_ascii)
    doc.selected_id = nil
    local full_txt, fw, fh, fscope = M.copy_region(doc, { unicode = true })
    eq(fscope, "canvas")
    eq(fw, 15); eq(fh, 3)
    eq(full_txt, doc:render_ascii({ unicode = true }))
    truthy(full_txt:find("A", 1, true))
    truthy(full_txt:find("B", 1, true))
end)

t("selection visibility emits reverse video and mouse cursor emits subtle underline", function()
    local M, mock = load_ui()
    M.cmd_new()
    -- Put cursor on empty cell (1,1) while mouse mode is active
    M._cursor_x, M._cursor_y = 1, 1
    M._doc:add_rect(5, 5, 4, 3, "") -- auto-selected
    M._draw()
    local frame = mock.writes[#mock.writes].data
    -- Selected shape cells must use reverse video + sky blue
    truthy(frame:find("\x1b[7;38;2;90;200;255m", 1, true), "selected shape missing reverse sky-blue ANSI")
    -- Mouse-mode cursor on empty cell must use subtle underline/dot, NOT plain block reverse \x1b[7m
    truthy(frame:find("\x1b[4;38;5;244m·\x1b[0m", 1, true), "mouse cursor missing subtle underline dot")
    eq(frame:find("\x1b[7m ", 1, true), nil, "mouse mode must not render block reverse cursor on empty cell")

    -- Non-mouse mode still renders block cursor
    local M2, mock2 = load_ui({ no_mouse = true })
    M2.cmd_new()
    local frame2 = mock2.writes[#mock2.writes].data
    truthy(frame2:find("\x1b[7m \x1b[0m", 1, true), "keyboard-only mode should show block cursor")
end)

t("c and Ctrl+C copy to pyro.clipboard + internal buffer; v and Ctrl+V paste into editor", function()
    local M, mock = load_ui()
    M.cmd_new()
    local r1 = M._doc:add_rect(1, 1, 5, 3, "X")
    local r2 = M._doc:add_rect(10, 1, 5, 3, "Y")
    M._doc.selected_id = r1.id

    -- Press 'c' with pyro.clipboard available
    M._on_input(M._term_id, "c")
    eq(#mock.clipboard, 1)
    eq(mock.clipboard[1], "┌───┐\n│ X │\n└───┘")
    eq(M._clipboard, mock.clipboard[1])
    truthy(M._status:find("Copied (5x3) to clipboard", 1, true), "unexpected status: " .. M._status)

    -- Press 'v' to paste into editor buffer
    M._on_input(M._term_id, "v")
    eq(#mock.inserted, 1)
    eq(mock.inserted[1], "┌───┐\n│ X │\n└───┘")
    truthy(M._status:find("Pasted into buffer", 1, true))

    -- Clear selection and press Ctrl+C (\x03) -> copies entire canvas
    M._doc.selected_id = nil
    M._on_input(M._term_id, "\x03")
    eq(#mock.clipboard, 2)
    truthy(mock.clipboard[2]:find("X", 1, true))
    truthy(mock.clipboard[2]:find("Y", 1, true))
    truthy(M._status:find("Copied (14x3) to clipboard", 1, true), "unexpected canvas status: " .. M._status)

    -- Press Ctrl+V (\x16) -> pastes full canvas
    M._on_input(M._term_id, "\x16")
    eq(#mock.inserted, 2)
    eq(mock.inserted[2], mock.clipboard[2])
end)

t("copy gracefully degrades when pyro.clipboard is unavailable and still pastes via Ctrl+V", function()
    local M, mock = load_ui({ no_clipboard = true })
    M.cmd_new()
    -- Copy on empty canvas
    M._on_input(M._term_id, "c")
    eq(M._status, "Nothing to copy")
    -- Paste before anything copied
    M._on_input(M._term_id, "v")
    eq(#mock.inserted, 0)
    truthy(M._status:find("Nothing copied", 1, true))

    -- Draw 3x2 rect and copy
    M._doc:add_rect(1, 1, 3, 2, "")
    M._on_input(M._term_id, "c")
    eq(M._status, "Copied (3x2) — clipboard unavailable, Ctrl+V to paste")
    eq(M._clipboard, "┌─┐\n└─┘")

    -- Paste via Ctrl+V still inserts into editor buffer
    M._on_input(M._term_id, "\x16")
    eq(#mock.inserted, 1)
    eq(mock.inserted[1], "┌─┐\n└─┘")
end)

t("permanent hint line, selection status hints, and Shift+U redo", function()
    local M, mock = load_ui()
    M.cmd_new()
    local frame = mock.writes[#mock.writes].data
    truthy(frame:find("1:Sel 2:Box 3:Line 4:Arr 5:Txt", 1, true), "missing tool hints")
    truthy(frame:find("i→editor", 1, true), "missing insert hint")
    truthy(frame:find("c:copy", 1, true), "missing copy hint")
    truthy(frame:find("v:paste", 1, true), "missing paste hint")
    truthy(frame:find("u/⇧u undo/redo", 1, true), "missing undo/redo hint")

    local r = M._doc:add_rect(5, 5, 4, 3, "S")
    -- Select via mouse click on (5, 6) -> canvas (5, 5)
    mock.on_mouse_cb({ type = "press", col = 5, row = 6, button = "left" })
    truthy(M._status:find("Selected #" .. r.id, 1, true), "missing selected id: " .. M._status)
    truthy(M._status:find("c:copy", 1, true), "missing c:copy in selection status: " .. M._status)
    truthy(M._status:find("x:delete", 1, true), "missing x:delete in selection status: " .. M._status)
    truthy(M._status:find("drag:move", 1, true), "missing drag:move in selection status: " .. M._status)

    -- Undo with 'u' and redo with Shift+U ('U')
    M._on_input(M._term_id, "u")
    eq(#M._doc.shapes, 0)
    M._on_input(M._term_id, "U")
    eq(#M._doc.shapes, 1)
end)

print(string.format("ui tests: %d/%d passed", total - fails, total))
os.exit(fails == 0 and 0 or 1)
