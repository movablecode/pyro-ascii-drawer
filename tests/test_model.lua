-- tests/test_model.lua — Headless unit tests for model.lua under LuaJIT.
package.path = "./?.lua;" .. package.path
local model = require("model")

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

t("normalize_rect clamps minimum 2x2 and handles reverse drag", function()
    local x, y, w, h = model.normalize_rect(10, 8, 5, 4)
    eq(x, 5); eq(y, 4); eq(w, 6); eq(h, 5)
    local x2, y2, w2, h2 = model.normalize_rect(3, 3, 3, 3)
    eq(x2, 3); eq(y2, 3); eq(w2, 2); eq(h2, 2)
end)

t("render rect in box-drawing and ASCII fallback", function()
    local doc = model.new_doc()
    doc:add_rect(1, 1, 7, 3, "API")
    local box = doc:render_ascii({ unicode = true })
    truthy(box:find("┌─────┐", 1, true), "top border missing: " .. box)
    truthy(box:find("│ API │", 1, true), "label missing: " .. box)
    truthy(box:find("└─────┘", 1, true), "bottom border missing: " .. box)

    local asc = doc:render_ascii({ unicode = false })
    truthy(asc:find("+-----+", 1, true), "ascii top missing: " .. asc)
    truthy(asc:find("| API |", 1, true), "ascii label missing: " .. asc)
    truthy(asc:find("+-----+", 1, true), "ascii bottom missing: " .. asc)
end)

t("orthogonal routing hv and vh corners and arrowheads", function()
    local segs, dx, dy = model.route_orthogonal(1, 1, 5, 4, "hv")
    eq(#segs, 2); eq(dx, 0); eq(dy, 1)
    local doc = model.new_doc()
    doc:add_arrow(1, 1, 5, 4, { snap = false, elbow = "hv" })
    local box = doc:render_ascii({ unicode = true })
    truthy(box:find("────┐", 1, true), "hv corner missing: " .. box)
    truthy(box:find("▼", 1, true), "down arrowhead missing: " .. box)

    local doc2 = model.new_doc()
    doc2:add_arrow(1, 1, 5, 4, { snap = false, elbow = "vh" })
    local asc2 = doc2:render_ascii({ unicode = false })
    truthy(asc2:find(">", 1, true), "right ascii arrowhead missing: " .. asc2)
    truthy(asc2:find("+", 1, true), "vh ascii corner missing: " .. asc2)
end)

t("arrow snaps endpoints to nearby rect edges", function()
    local doc = model.new_doc()
    local r1 = doc:add_rect(1, 1, 5, 3, "A")  -- x:1..5, y:1..3
    local r2 = doc:add_rect(10, 1, 5, 3, "B") -- x:10..14, y:1..3
    -- Click 1 cell off right edge of r1 (x=6,y=2) and 1 cell off left edge of r2 (x=9,y=2)
    local a = doc:add_arrow(6, 2, 9, 2, { snap = true })
    eq(a.x1, 5, "start snapped to r1 right edge")
    eq(a.y1, 2)
    eq(a.x2, 10, "end snapped to r2 left edge")
    eq(a.y2, 2)
    eq(a.start_snap, r1.id)
    eq(a.end_snap, r2.id)
end)

t("hit_test respects z-order across Rect, Line/Arrow, Text", function()
    local doc = model.new_doc()
    local r = doc:add_rect(1, 1, 10, 5, "")
    local tx = doc:add_text(3, 3, "hello")
    eq(doc:hit_test(4, 3), tx.id, "text on top of rect")
    eq(doc:hit_test(1, 1), r.id, "rect border")
    eq(doc:hit_test(50, 50), nil, "empty cell")
end)

t("undo and redo restore shapes and clear redo on new edit", function()
    local doc = model.new_doc()
    local r = doc:add_rect(1, 1, 4, 3, "X")
    doc:move_shape(r.id, 3, 2, true)
    eq(doc:find_shape(r.id).x, 4)
    truthy(doc:undo())
    eq(doc:find_shape(r.id).x, 1)
    truthy(doc:undo())
    eq(#doc.shapes, 0)
    truthy(doc:redo())
    eq(#doc.shapes, 1)
    -- New edit clears redo stack
    doc:add_text(2, 2, "new")
    eq(doc:can_redo(), false)
end)

t(".dio JSON export and import roundtrip all 4 entity types", function()
    local doc = model.new_doc()
    doc:add_rect(2, 3, 8, 4, 'Svc "A"')
    doc:add_line(10, 5, 14, 5)
    doc:add_arrow(14, 5, 20, 8, { snap = false, elbow = "vh" })
    doc:add_text(1, 1, "Title\nLine2")
    local raw = doc:export_dio()
    truthy(raw:find('"entities"', 1, true))

    local doc2 = model.new_doc()
    local ok, err = doc2:import_dio(raw)
    truthy(ok, err)
    eq(#doc2.shapes, 4)
    eq(doc2.shapes[1].type, "Rect")
    eq(doc2.shapes[1].text, 'Svc "A"')
    eq(doc2.shapes[2].type, "Line")
    eq(doc2.shapes[3].type, "Arrow")
    eq(doc2.shapes[3].elbow, "vh")
    eq(doc2.shapes[4].type, "Text")
    eq(doc2.shapes[4].text, "Title\nLine2")

    local bad_ok, _ = doc2:import_dio("{bad json")
    eq(bad_ok, false)
end)

t("shape_bbox and selected_bbox compute tight bounds for all shape types", function()
    local doc = model.new_doc()
    eq(doc:selected_bbox(), nil, "empty doc has nil selected_bbox")

    local r = doc:add_rect(4, 2, 6, 3, "BOX")
    local rb = doc:selected_bbox()
    truthy(rb)
    eq(rb.min_x, 4); eq(rb.min_y, 2); eq(rb.max_x, 9); eq(rb.max_y, 4)
    eq(rb.w, 6); eq(rb.h, 3)

    local ln = doc:add_line(10, 8, 6, 5, "hv")
    local lb = doc:shape_bbox(ln.id)
    eq(lb.min_x, 6); eq(lb.min_y, 5); eq(lb.max_x, 10); eq(lb.max_y, 8)
    eq(lb.w, 5); eq(lb.h, 4)

    local ar = doc:add_arrow(12, 2, 16, 4, { snap = false, elbow = "vh" })
    local ab = doc:shape_bbox(ar.id)
    eq(ab.min_x, 12); eq(ab.min_y, 2); eq(ab.max_x, 16); eq(ab.max_y, 4)
    eq(ab.w, 5); eq(ab.h, 3)

    local tx = doc:add_text(3, 9, "HELLO")
    local tb = doc:shape_bbox(tx.id)
    eq(tb.min_x, 3); eq(tb.min_y, 9); eq(tb.max_x, 7); eq(tb.max_y, 9)
    eq(tb.w, 5); eq(tb.h, 1)

    local empty_tx = doc:add_text(1, 1, "")
    eq(doc:shape_bbox(empty_tx.id), nil, "empty text has nil bbox")

    doc.selected_id = nil
    eq(doc:selected_bbox(), nil, "cleared selection returns nil")
end)

t("render_shape_ascii extracts only selected shape bbox in unicode and ASCII", function()
    local doc = model.new_doc()
    local r1 = doc:add_rect(1, 1, 5, 3, "A")
    local r2 = doc:add_rect(15, 1, 5, 3, "B")

    local s1_uni, b1 = doc:render_shape_ascii(r1.id, { unicode = true })
    eq(b1.w, 5); eq(b1.h, 3)
    eq(s1_uni, "┌───┐\n│ A │\n└───┘")
    eq(s1_uni:find("B", 1, true), nil, "must not include other shape")

    local s2_asc, b2 = doc:render_shape_ascii(r2.id, { unicode = false })
    eq(b2.w, 5); eq(b2.h, 3)
    eq(s2_asc, "+---+\n| B |\n+---+")
    eq(s2_asc:find("A", 1, true), nil, "must not include first shape")
end)

print(string.format("model tests: %d/%d passed", total - fails, total))
os.exit(fails == 0 and 0 or 1)
