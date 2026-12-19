-- model.lua — Pure-Lua diagram model, orthogonal routing, ASCII/box-drawing
-- cell grid renderer, undo/redo history, and .dio JSON codec for pyro-ascii-drawer.
-- Zero Pyro runtime dependencies; runs directly under LuaJIT for headless testing.

local M = {}

M.TOOLS = { "select", "rect", "line", "arrow", "text" }

-- ---- Deep copy & snapshot helpers -----------------------------------------

local function clone_shape(s)
    local out = {}
    for k, v in pairs(s) do
        out[k] = v
    end
    return out
end

local function clone_shapes(list)
    local out = {}
    for i = 1, #list do
        out[i] = clone_shape(list[i])
    end
    return out
end

-- ---- Minimal pure-Lua JSON codec (for .dio export/import) -----------------

local function json_escape(str)
    return (tostring(str):gsub('[\\"\b\f\n\r\t]', {
        ["\\"] = "\\\\",
        ['"']  = '\\"',
        ["\b"] = "\\b",
        ["\f"] = "\\f",
        ["\n"] = "\\n",
        ["\r"] = "\\r",
        ["\t"] = "\\t",
    }))
end

local function encode_val(v)
    local tv = type(v)
    if tv == "nil" then
        return "null"
    elseif tv == "boolean" then
        return v and "true" or "false"
    elseif tv == "number" then
        return tostring(v)
    elseif tv == "string" then
        return '"' .. json_escape(v) .. '"'
    elseif tv == "table" then
        -- Detect array vs object
        local is_arr = (#v > 0)
        if not is_arr then
            for k, _ in pairs(v) do
                if type(k) ~= "number" then is_arr = false; break end
            end
        end
        if is_arr or next(v) == nil then
            -- Treat empty table as array when called for entities; object otherwise handled explicitly
            local parts = {}
            for i = 1, #v do
                parts[i] = encode_val(v[i])
            end
            return "[" .. table.concat(parts, ",") .. "]"
        else
            local keys = {}
            for k, _ in pairs(v) do
                keys[#keys + 1] = tostring(k)
            end
            table.sort(keys)
            local parts = {}
            for _, k in ipairs(keys) do
                parts[#parts + 1] = '"' .. json_escape(k) .. '":' .. encode_val(v[k])
            end
            return "{" .. table.concat(parts, ",") .. "}"
        end
    end
    return "null"
end

M.encode_json = encode_val

local function decode_json(str)
    if type(str) ~= "string" then return nil, "expected string" end
    local pos = 1
    local len = #str

    local function skip_ws()
        while pos <= len do
            local c = str:sub(pos, pos)
            if c == " " or c == "\t" or c == "\n" or c == "\r" then
                pos = pos + 1
            else
                break
            end
        end
    end

    local parse_val

    local function parse_str()
        pos = pos + 1 -- skip opening '"'
        local out = {}
        while pos <= len do
            local c = str:sub(pos, pos)
            if c == '"' then
                pos = pos + 1
                return table.concat(out)
            elseif c == "\\" then
                pos = pos + 1
                local esc = str:sub(pos, pos)
                local map = { ['"'] = '"', ["\\"] = "\\", ["/"] = "/", b = "\b", f = "\f", n = "\n", r = "\r", t = "\t" }
                if map[esc] then
                    out[#out + 1] = map[esc]
                    pos = pos + 1
                elseif esc == "u" then
                    local hex = str:sub(pos + 1, pos + 4)
                    local code = tonumber(hex, 16)
                    if not code then return nil, "invalid unicode escape" end
                    if code < 128 then
                        out[#out + 1] = string.char(code)
                    elseif code < 0x800 then
                        out[#out + 1] = string.char(0xC0 + math.floor(code / 64), 0x80 + (code % 64))
                    else
                        out[#out + 1] = string.char(0xE0 + math.floor(code / 4096), 0x80 + (math.floor(code / 64) % 64), 0x80 + (code % 64))
                    end
                    pos = pos + 5
                else
                    return nil, "invalid escape: " .. esc
                end
            else
                out[#out + 1] = c
                pos = pos + 1
            end
        end
        return nil, "unterminated string"
    end

    local function parse_num()
        local s, e = str:find("^-?%d+%.?%d*[eE]?[+-]?%d*", pos)
        if not s then return nil, "invalid number at " .. pos end
        local n = tonumber(str:sub(s, e))
        if not n then return nil, "bad number" end
        pos = e + 1
        return n
    end

    local function parse_arr()
        pos = pos + 1 -- '['
        local arr = {}
        skip_ws()
        if str:sub(pos, pos) == "]" then
            pos = pos + 1
            return arr
        end
        while pos <= len do
            local v, err = parse_val()
            if err then return nil, err end
            arr[#arr + 1] = v
            skip_ws()
            local c = str:sub(pos, pos)
            if c == "]" then
                pos = pos + 1
                return arr
            elseif c == "," then
                pos = pos + 1
            else
                return nil, "expected ',' or ']' at " .. pos
            end
        end
        return nil, "unterminated array"
    end

    local function parse_obj()
        pos = pos + 1 -- '{'
        local obj = {}
        skip_ws()
        if str:sub(pos, pos) == "}" then
            pos = pos + 1
            return obj
        end
        while pos <= len do
            skip_ws()
            if str:sub(pos, pos) ~= '"' then return nil, "expected string key at " .. pos end
            local k, err = parse_str()
            if err then return nil, err end
            skip_ws()
            if str:sub(pos, pos) ~= ":" then return nil, "expected ':' at " .. pos end
            pos = pos + 1
            local v, err2 = parse_val()
            if err2 then return nil, err2 end
            obj[k] = v
            skip_ws()
            local c = str:sub(pos, pos)
            if c == "}" then
                pos = pos + 1
                return obj
            elseif c == "," then
                pos = pos + 1
            else
                return nil, "expected ',' or '}' at " .. pos
            end
        end
        return nil, "unterminated object"
    end

    parse_val = function()
        skip_ws()
        if pos > len then return nil, "unexpected EOF" end
        local c = str:sub(pos, pos)
        if c == '"' then return parse_str()
        elseif c == "{" then return parse_obj()
        elseif c == "[" then return parse_arr()
        elseif str:sub(pos, pos + 3) == "true" then pos = pos + 4; return true
        elseif str:sub(pos, pos + 4) == "false" then pos = pos + 5; return false
        elseif str:sub(pos, pos + 3) == "null" then pos = pos + 4; return nil
        else return parse_num()
        end
    end

    local res, err = parse_val()
    if err then return nil, err end
    return res
end

M.decode_json = decode_json

-- ---- Geometry & Routing helpers -------------------------------------------

function M.normalize_rect(x1, y1, x2, y2)
    local lx = math.min(x1, x2)
    local rx = math.max(x1, x2)
    local ty = math.min(y1, y2)
    local by = math.max(y1, y2)
    local w = math.max(2, rx - lx + 1)
    local h = math.max(2, by - ty + 1)
    return lx, ty, w, h
end

-- Compute orthogonal L-shaped segments from (x1, y1) to (x2, y2).
-- Returns list of segments { {x1,y1,x2,y2}, ... } and final direction {dx, dy}.
function M.route_orthogonal(x1, y1, x2, y2, elbow_mode)
    if x1 == x2 and y1 == y2 then
        return { { x1 = x1, y1 = y1, x2 = x2, y2 = y2 } }, 1, 0
    end
    if x1 == x2 then
        local dy = (y2 > y1) and 1 or -1
        return { { x1 = x1, y1 = y1, x2 = x2, y2 = y2 } }, 0, dy
    end
    if y1 == y2 then
        local dx = (x2 > x1) and 1 or -1
        return { { x1 = x1, y1 = y1, x2 = x2, y2 = y2 } }, dx, 0
    end
    if elbow_mode == "vh" then
        local dx = (x2 > x1) and 1 or -1
        return {
            { x1 = x1, y1 = y1, x2 = x1, y2 = y2 },
            { x1 = x1, y1 = y2, x2 = x2, y2 = y2 },
        }, dx, 0
    else
        -- Default: horizontal first, then vertical ("hv")
        local dy = (y2 > y1) and 1 or -1
        return {
            { x1 = x1, y1 = y1, x2 = x2, y2 = y1 },
            { x1 = x2, y1 = y1, x2 = x2, y2 = y2 },
        }, 0, dy
    end
end

-- Snap (x, y) to nearest Rect edge within radius (default 1).
-- Returns (sx, sy, rect_id, edge) or (x, y, nil, nil).
function M.snap_to_rect(shapes, x, y, radius, exclude_id)
    radius = radius or 1
    local best_d = radius + 0.001
    local best_x, best_y, best_id, best_edge = x, y, nil, nil

    for i = #shapes, 1, -1 do
        local s = shapes[i]
        if s.type == "Rect" and s.id ~= exclude_id then
            local x0, y0 = s.x, s.y
            local x1, y1 = s.x + s.w - 1, s.y + s.h - 1
            -- Project onto 4 edges
            local cx = math.max(x0, math.min(x1, x))
            local cy = math.max(y0, math.min(y1, y))
            local candidates = {
                { px = cx, py = y0, edge = "top" },
                { px = cx, py = y1, edge = "bottom" },
                { px = x0, py = cy, edge = "left" },
                { px = x1, py = cy, edge = "right" },
            }
            for _, c in ipairs(candidates) do
                local d = math.abs(x - c.px) + math.abs(y - c.py)
                if d < best_d then
                    best_d = d
                    best_x, best_y, best_id, best_edge = c.px, c.py, s.id, c.edge
                end
            end
        end
    end
    return best_x, best_y, best_id, best_edge
end

-- ---- Document class -------------------------------------------------------

local Doc = {}
Doc.__index = Doc

function M.new_doc()
    local self = setmetatable({
        shapes = {},
        next_id = 1,
        selected_id = nil,
        history = {},
        redo_stack = {},
        max_history = 200,
    }, Doc)
    return self
end

function Doc:_push_undo()
    self.history[#self.history + 1] = {
        shapes = clone_shapes(self.shapes),
        selected_id = self.selected_id,
    }
    if #self.history > self.max_history then
        table.remove(self.history, 1)
    end
    self.redo_stack = {}
end

function Doc:can_undo() return #self.history > 0 end
function Doc:can_redo() return #self.redo_stack > 0 end

function Doc:undo()
    if #self.history == 0 then return false end
    self.redo_stack[#self.redo_stack + 1] = {
        shapes = clone_shapes(self.shapes),
        selected_id = self.selected_id,
    }
    local snap = table.remove(self.history)
    self.shapes = snap.shapes
    self.selected_id = snap.selected_id
    return true
end

function Doc:redo()
    if #self.redo_stack == 0 then return false end
    self.history[#self.history + 1] = {
        shapes = clone_shapes(self.shapes),
        selected_id = self.selected_id,
    }
    local snap = table.remove(self.redo_stack)
    self.shapes = snap.shapes
    self.selected_id = snap.selected_id
    return true
end

function Doc:find_shape(id)
    if not id then return nil, nil end
    for i, s in ipairs(self.shapes) do
        if s.id == id then return s, i end
    end
    return nil, nil
end

function Doc:add_rect(x, y, w, h, text)
    self:_push_undo()
    local id = self.next_id
    self.next_id = self.next_id + 1
    local s = {
        id = id,
        type = "Rect",
        x = math.floor(x),
        y = math.floor(y),
        w = math.max(2, math.floor(w)),
        h = math.max(2, math.floor(h)),
        text = text or "",
    }
    self.shapes[#self.shapes + 1] = s
    self.selected_id = id
    return clone_shape(s)
end

function Doc:add_line(x1, y1, x2, y2, elbow)
    self:_push_undo()
    local id = self.next_id
    self.next_id = self.next_id + 1
    local s = {
        id = id,
        type = "Line",
        x1 = math.floor(x1),
        y1 = math.floor(y1),
        x2 = math.floor(x2),
        y2 = math.floor(y2),
        elbow = elbow or "hv",
    }
    self.shapes[#self.shapes + 1] = s
    self.selected_id = id
    return clone_shape(s)
end

function Doc:add_arrow(x1, y1, x2, y2, opts)
    opts = opts or {}
    self:_push_undo()
    local sx1, sy1, s_id = x1, y1, nil
    local sx2, sy2, e_id = x2, y2, nil
    if opts.snap ~= false then
        sx1, sy1, s_id = M.snap_to_rect(self.shapes, x1, y1, 1)
        sx2, sy2, e_id = M.snap_to_rect(self.shapes, x2, y2, 1)
    end
    local id = self.next_id
    self.next_id = self.next_id + 1
    local s = {
        id = id,
        type = "Arrow",
        x1 = math.floor(sx1),
        y1 = math.floor(sy1),
        x2 = math.floor(sx2),
        y2 = math.floor(sy2),
        elbow = opts.elbow or "hv",
        start_snap = s_id,
        end_snap = e_id,
    }
    self.shapes[#self.shapes + 1] = s
    self.selected_id = id
    return clone_shape(s)
end

function Doc:add_text(x, y, text)
    self:_push_undo()
    local id = self.next_id
    self.next_id = self.next_id + 1
    local s = {
        id = id,
        type = "Text",
        x = math.floor(x),
        y = math.floor(y),
        text = tostring(text or ""),
    }
    self.shapes[#self.shapes + 1] = s
    self.selected_id = id
    return clone_shape(s)
end

function Doc:move_shape(id, dx, dy, record_undo)
    local s = self:find_shape(id)
    if not s then return false end
    if dx == 0 and dy == 0 then return true end
    if record_undo ~= false then self:_push_undo() end
    if s.type == "Rect" or s.type == "Text" then
        s.x = s.x + dx
        s.y = s.y + dy
    elseif s.type == "Line" or s.type == "Arrow" then
        s.x1 = s.x1 + dx
        s.y1 = s.y1 + dy
        s.x2 = s.x2 + dx
        s.y2 = s.y2 + dy
    end
    return true
end

function Doc:set_text(id, text)
    local s = self:find_shape(id)
    if not s then return false end
    self:_push_undo()
    s.text = tostring(text or "")
    return true
end

function Doc:delete_shape(id)
    local _, idx = self:find_shape(id)
    if not idx then return false end
    self:_push_undo()
    table.remove(self.shapes, idx)
    if self.selected_id == id then
        self.selected_id = nil
    end
    return true
end

function Doc:clear()
    if #self.shapes == 0 then return false end
    self:_push_undo()
    self.shapes = {}
    self.selected_id = nil
    return true
end

-- Hit test: returns topmost shape id at canvas (x, y) or nil.
local function point_on_seg(px, py, x1, y1, x2, y2)
    if x1 == x2 then
        return px == x1 and py >= math.min(y1, y2) and py <= math.max(y1, y2)
    elseif y1 == y2 then
        return py == y1 and px >= math.min(x1, x2) and px <= math.max(x1, x2)
    end
    return false
end

function Doc:hit_test(x, y)
    for i = #self.shapes, 1, -1 do
        local s = self.shapes[i]
        if s.type == "Text" then
            local len = math.max(1, #s.text)
            if y == s.y and x >= s.x and x <= s.x + len - 1 then
                return s.id
            end
        elseif s.type == "Line" or s.type == "Arrow" then
            local segs = M.route_orthogonal(s.x1, s.y1, s.x2, s.y2, s.elbow)
            for _, seg in ipairs(segs) do
                if point_on_seg(x, y, seg.x1, seg.y1, seg.x2, seg.y2) then
                    return s.id
                end
            end
        elseif s.type == "Rect" then
            if x >= s.x and x <= s.x + s.w - 1 and y >= s.y and y <= s.y + s.h - 1 then
                return s.id
            end
        end
    end
    return nil
end

-- ---- Cell grid rendering --------------------------------------------------

local function key(x, y) return x .. "," .. y end

local function put_cell(grid, x, y, ch, selected, shape_id)
    local k = key(x, y)
    local prev = grid[k]
    if not prev then
        grid[k] = { x = x, y = y, ch = ch, selected = selected or false, shape_id = shape_id }
    else
        prev.ch = ch
        prev.selected = prev.selected or (selected or false)
        prev.shape_id = shape_id or prev.shape_id
    end
end

local function draw_segment_cells(grid, seg, unicode, selected, shape_id)
    local hch = unicode and "─" or "-"
    local vch = unicode and "│" or "|"
    if seg.y1 == seg.y2 then
        local sx, ex = math.min(seg.x1, seg.x2), math.max(seg.x1, seg.x2)
        for x = sx, ex do
            put_cell(grid, x, seg.y1, hch, selected, shape_id)
        end
    elseif seg.x1 == seg.x2 then
        local sy, ey = math.min(seg.y1, seg.y2), math.max(seg.y1, seg.y2)
        for y = sy, ey do
            put_cell(grid, seg.x1, y, vch, selected, shape_id)
        end
    end
end

local function corner_char(dx1, dy1, dx2, dy2, unicode)
    if not unicode then return "+" end
    -- Coming from (dx1,dy1) into corner, going out (dx2,dy2)
    -- Normalize incoming direction (from corner toward prev) and outgoing (from corner toward next)
    local left  = (dx1 > 0) or (dx2 < 0)
    local right = (dx1 < 0) or (dx2 > 0)
    local up    = (dy1 > 0) or (dy2 < 0)
    local down  = (dy1 < 0) or (dy2 > 0)
    if right and down then return "┌"
    elseif left and down then return "┐"
    elseif right and up then return "└"
    elseif left and up then return "┘"
    end
    return "+"
end

local function draw_shape(grid, s, unicode, selected)
    if s.type == "Rect" then
        local x0, y0 = s.x, s.y
        local x1, y1 = s.x + s.w - 1, s.y + s.h - 1
        local tl = unicode and "┌" or "+"
        local tr = unicode and "┐" or "+"
        local bl = unicode and "└" or "+"
        local br = unicode and "┘" or "+"
        local hch = unicode and "─" or "-"
        local vch = unicode and "│" or "|"
        for x = x0 + 1, x1 - 1 do
            put_cell(grid, x, y0, hch, selected, s.id)
            put_cell(grid, x, y1, hch, selected, s.id)
        end
        for y = y0 + 1, y1 - 1 do
            put_cell(grid, x0, y, vch, selected, s.id)
            put_cell(grid, x1, y, vch, selected, s.id)
        end
        put_cell(grid, x0, y0, tl, selected, s.id)
        put_cell(grid, x1, y0, tr, selected, s.id)
        put_cell(grid, x0, y1, bl, selected, s.id)
        put_cell(grid, x1, y1, br, selected, s.id)
        if s.text and #s.text > 0 and s.w >= 3 and s.h >= 3 then
            local inner_w = s.w - 2
            local lbl = s.text:sub(1, inner_w)
            local tx = x0 + 1 + math.floor((inner_w - #lbl) / 2)
            local ty = y0 + math.floor((s.h - 1) / 2)
            for i = 1, #lbl do
                put_cell(grid, tx + i - 1, ty, lbl:sub(i, i), selected, s.id)
            end
        end
    elseif s.type == "Line" or s.type == "Arrow" then
        local segs, dx, dy = M.route_orthogonal(s.x1, s.y1, s.x2, s.y2, s.elbow)
        for _, seg in ipairs(segs) do
            draw_segment_cells(grid, seg, unicode, selected, s.id)
        end
        if #segs == 2 then
            local s1, s2 = segs[1], segs[2]
            local d1x = (s1.x2 > s1.x1) and 1 or ((s1.x2 < s1.x1) and -1 or 0)
            local d1y = (s1.y2 > s1.y1) and 1 or ((s1.y2 < s1.y1) and -1 or 0)
            local d2x = (s2.x2 > s2.x1) and 1 or ((s2.x2 < s2.x1) and -1 or 0)
            local d2y = (s2.y2 > s2.y1) and 1 or ((s2.y2 < s2.y1) and -1 or 0)
            put_cell(grid, s1.x2, s1.y2, corner_char(d1x, d1y, d2x, d2y, unicode), selected, s.id)
        end
        if s.type == "Arrow" then
            local head
            if dx > 0 then head = unicode and "▶" or ">"
            elseif dx < 0 then head = unicode and "◀" or "<"
            elseif dy > 0 then head = unicode and "▼" or "v"
            else head = unicode and "▲" or "^"
            end
            put_cell(grid, s.x2, s.y2, head, selected, s.id)
        end
    elseif s.type == "Text" then
        for i = 1, #s.text do
            put_cell(grid, s.x + i - 1, s.y, s.text:sub(i, i), selected, s.id)
        end
    end
end

function Doc:render_grid(opts)
    opts = opts or {}
    local unicode = (opts.unicode ~= false)
    local grid = {}
    for _, s in ipairs(self.shapes) do
        local sel = (self.selected_id ~= nil and s.id == self.selected_id)
        draw_shape(grid, s, unicode, sel)
    end
    if opts.preview then
        draw_shape(grid, opts.preview, unicode, true)
    end

    local min_x, min_y, max_x, max_y
    for _, cell in pairs(grid) do
        if not min_x or cell.x < min_x then min_x = cell.x end
        if not max_x or cell.x > max_x then max_x = cell.x end
        if not min_y or cell.y < min_y then min_y = cell.y end
        if not max_y or cell.y > max_y then max_y = cell.y end
    end

    return {
        cells = grid,
        min_x = min_x,
        min_y = min_y,
        max_x = max_x,
        max_y = max_y,
    }
end

local function grid_to_ascii(cells, min_x, min_y, max_x, max_y)
    if not min_x then return "" end
    local lines = {}
    for y = min_y, max_y do
        local row = {}
        local last_non_space = 0
        for x = min_x, max_x do
            local c = cells[key(x, y)]
            local ch = c and c.ch or " "
            row[#row + 1] = ch
            if ch ~= " " then last_non_space = #row end
        end
        lines[#lines + 1] = table.concat(row, "", 1, last_non_space)
    end
    return table.concat(lines, "\n")
end

-- Compute bounding box { min_x, min_y, max_x, max_y, w, h } for a single shape.
function M.shape_bbox(s)
    if type(s) ~= "table" then return nil end
    local min_x, min_y, max_x, max_y
    if s.type == "Rect" then
        min_x = s.x
        min_y = s.y
        max_x = s.x + s.w - 1
        max_y = s.y + s.h - 1
    elseif s.type == "Line" or s.type == "Arrow" then
        min_x = math.min(s.x1, s.x2)
        max_x = math.max(s.x1, s.x2)
        min_y = math.min(s.y1, s.y2)
        max_y = math.max(s.y1, s.y2)
    elseif s.type == "Text" then
        local len = s.text and #s.text or 0
        if len == 0 then return nil end
        min_x = s.x
        min_y = s.y
        max_x = s.x + len - 1
        max_y = s.y
    else
        return nil
    end
    return {
        min_x = min_x,
        min_y = min_y,
        max_x = max_x,
        max_y = max_y,
        w = max_x - min_x + 1,
        h = max_y - min_y + 1,
    }
end

function Doc:shape_bbox(id)
    local s = self:find_shape(id)
    if not s then return nil end
    return M.shape_bbox(s)
end

function Doc:selected_bbox()
    if not self.selected_id then return nil end
    return self:shape_bbox(self.selected_id)
end

-- Render a single shape into its own bounding-box ASCII string.
-- Returns txt, bbox (or "", nil if shape not found / empty).
function Doc:render_shape_ascii(id, opts)
    opts = opts or {}
    local unicode = (opts.unicode ~= false)
    local s = self:find_shape(id)
    if not s then return "", nil end
    local bbox = M.shape_bbox(s)
    if not bbox then return "", nil end
    local grid = {}
    draw_shape(grid, s, unicode, false)
    local txt = grid_to_ascii(grid, bbox.min_x, bbox.min_y, bbox.max_x, bbox.max_y)
    return txt, bbox
end

function Doc:render_ascii(opts)
    local g = self:render_grid(opts)
    return grid_to_ascii(g.cells, g.min_x, g.min_y, g.max_x, g.max_y)
end

-- ---- .dio JSON Export / Import (asciiflow.com compatible) -----------------

function Doc:export_dio()
    local entities = {}
    for _, s in ipairs(self.shapes) do
        if s.type == "Rect" then
            entities[#entities + 1] = {
                type = "Rect",
                x = s.x,
                y = s.y,
                w = s.w,
                h = s.h,
                text = s.text or "",
            }
        elseif s.type == "Line" or s.type == "Arrow" then
            entities[#entities + 1] = {
                type = s.type,
                x = s.x1,
                y = s.y1,
                x2 = s.x2,
                y2 = s.y2,
                elbow = s.elbow or "hv",
            }
        elseif s.type == "Text" then
            entities[#entities + 1] = {
                type = "Text",
                x = s.x,
                y = s.y,
                text = s.text or "",
            }
        end
    end
    local parts = {}
    for i, e in ipairs(entities) do
        parts[i] = encode_val(e)
    end
    return '{"entities":[' .. table.concat(parts, ",") .. ']}'
end

function Doc:import_dio(json_str)
    local obj, err = decode_json(json_str)
    if not obj or type(obj) ~= "table" then
        return false, err or "invalid JSON root"
    end
    if type(obj.entities) ~= "table" then
        return false, "missing 'entities' array"
    end
    local loaded = {}
    local nid = 1
    for _, e in ipairs(obj.entities) do
        if type(e) == "table" then
            local t = e.type
            if t == "Rect" then
                loaded[#loaded + 1] = {
                    id = nid,
                    type = "Rect",
                    x = math.floor(tonumber(e.x) or 0),
                    y = math.floor(tonumber(e.y) or 0),
                    w = math.max(2, math.floor(tonumber(e.w) or 2)),
                    h = math.max(2, math.floor(tonumber(e.h) or 2)),
                    text = tostring(e.text or ""),
                }
                nid = nid + 1
            elseif t == "Line" or t == "Arrow" then
                loaded[#loaded + 1] = {
                    id = nid,
                    type = t,
                    x1 = math.floor(tonumber(e.x or e.x1) or 0),
                    y1 = math.floor(tonumber(e.y or e.y1) or 0),
                    x2 = math.floor(tonumber(e.x2) or tonumber(e.x) or 0),
                    y2 = math.floor(tonumber(e.y2) or tonumber(e.y) or 0),
                    elbow = e.elbow or "hv",
                }
                nid = nid + 1
            elseif t == "Text" then
                loaded[#loaded + 1] = {
                    id = nid,
                    type = "Text",
                    x = math.floor(tonumber(e.x) or 0),
                    y = math.floor(tonumber(e.y) or 0),
                    text = tostring(e.text or ""),
                }
                nid = nid + 1
            end
        end
    end
    self.shapes = loaded
    self.next_id = nid
    self.selected_id = nil
    self.history = {}
    self.redo_stack = {}
    return true
end

return M
