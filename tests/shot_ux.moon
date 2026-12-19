-- tests/shot_ux.moon — Pyro --shot E2E verification for v0.2.0 UX
-- (selection visibility, hint bar, c/v copy & paste of selected shape vs full canvas).
-- Reference invocation:
--   pyro --shot tests/shot_ux.moon  (with /tmp/ad-e2e project & plugin installed)

pass = 0
fail = 0
ok = (name, cond) ->
  if cond
    pass += 1
    print "PASS: " .. name
  else
    fail += 1
    print "FAIL: " .. name

shot.init({ width: 1600, height: 1000, scale: 1, project: "/tmp/ad-e2e/project", file: "/tmp/ad-e2e/project/ux_notes.txt" })
shot.wait_ms(4000)

ESC = "\27"
ENTER = "\r"
UP, DOWN, LEFT, RIGHT = ESC .. "[A", ESC .. "[B", ESC .. "[D", ESC .. "[C"

shot.command("ascii-drawer:new")
shot.wait_ms(600)
t = shot.term_text()
ok("workarea opened with hint bar", t != nil and string.find(t, "c:copy", 1, true) != nil and string.find(t, "v:paste", 1, true) != nil and string.find(t, "i\xe2\x86\x92editor", 1, true) != nil)

-- Shape 1: Rect at initial cursor (10,5) -> (15,7) => 6x3
shot.term_input("2")
shot.term_input(ENTER)
for i = 1, 5
  shot.term_input(RIGHT)
for i = 1, 2
  shot.term_input(DOWN)
shot.term_input(ENTER)
t = shot.term_text()
ok("shape 1 (6x3 Rect) committed", string.find(t, "Shapes:1", 1, true) != nil)

-- Shape 2: Text "SECOND" well separated below at (15,11)
shot.term_input("5")
for i = 1, 4
  shot.term_input(DOWN)
shot.term_input(ENTER)
shot.term_input("SECOND")
shot.term_input(ENTER)
t = shot.term_text()
ok("shape 2 (Text SECOND) committed", string.find(t, "Shapes:2", 1, true) != nil and string.find(t, "SECOND", 1, true) != nil)

-- Select shape 1 at (15,7) via tool 1 (Select)
shot.term_input("1")
for i = 1, 4
  shot.term_input(UP)
shot.term_input(ENTER)
t = shot.term_text()
ok("selected shape #1 with action hints", string.find(t, "Selected #1", 1, true) != nil and string.find(t, "c:copy", 1, true) != nil)
shot.capture_png("/tmp/ad-e2e/shot-ux-selected.png")

-- Copy selected shape #1 with 'c' -> should report 6x3
shot.term_input("c")
shot.wait_ms(200)
t = shot.term_text()
ok("copied selected shape #1 (6x3)", string.find(t, "Copied (6x3)", 1, true) != nil)

-- Paste copied selection into editor buffer with 'v'
shot.term_input("v")
shot.wait_ms(200)
t = shot.term_text()
ok("pasted selection into buffer", string.find(t, "Pasted into buffer", 1, true) != nil)

-- Close drawer, save editor buffer, verify ONLY shape #1 (box) and NOT shape #2 ("SECOND")
shot.term_input("q")
shot.wait_ms(300)
shot.command("save")
shot.wait_ms(500)
shot.capture_png("/tmp/ad-e2e/shot-ux-pasted.png")

fh = io.open("/tmp/ad-e2e/project/ux_notes.txt", "r")
body = if fh then fh.read(fh, "*a") or "" else ""
if fh then fh.close(fh)
ok("pasted file contains box border of shape #1", string.find(body, "\xe2\x94\x8c\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80\xe2\x94\x80\xe2\x94\x90", 1, true) != nil)
ok("pasted file excludes unselected shape #2 (SECOND)", string.find(body, "SECOND", 1, true) == nil)

print("E2E_UX_RESULT pass=" .. pass .. " fail=" .. fail)
