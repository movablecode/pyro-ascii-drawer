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

print(string.format("ui tests: %d/%d passed", total - fails, total))
os.exit(fails == 0 and 0 or 1)
