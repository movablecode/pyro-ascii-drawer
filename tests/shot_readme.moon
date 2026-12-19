-- tests/shot_readme.moon — reproducible README showcase screenshot for pyro-ascii-drawer.
--
-- Usage:
--   mkdir -p /tmp/ad-readme/project && git -C /tmp/ad-readme init -q
--   echo "# Architecture Notes" > /tmp/ad-readme/project/README.md
--   git -C /tmp/ad-readme add -A && git -C /tmp/ad-readme commit -q -m "init"
--   cd /tmp/ad-readme && timeout 180 /tmp/mgr/ascii/pyro/target/debug/pyro --shot /tmp/mgr/ascii/pyro-ascii-drawer/tests/shot_readme.moon

shot.init({ width: 960, height: 580, scale: 1, project: "/tmp/ad-readme/project", file: "/tmp/ad-readme/project/README.md" })
shot.wait_ms(4000)

-- Write a clean ASCIIFlow-compatible .dio data-flow diagram into cwd (loaded by ascii-drawer:open)
dio_json = [[{
  "entities": [
    {"type":"Text","x":36,"y":2,"text":"Order Pipeline — System Data-Flow"},
    {"type":"Rect","x":10,"y":5,"w":14,"h":5,"text":"Client App"},
    {"type":"Rect","x":31,"y":5,"w":17,"h":5,"text":"API Gateway"},
    {"type":"Rect","x":55,"y":5,"w":19,"h":5,"text":"Order Service"},
    {"type":"Rect","x":81,"y":5,"w":17,"h":5,"text":"Event Queue"},
    {"type":"Rect","x":31,"y":14,"w":17,"h":5,"text":"Auth / JWT"},
    {"type":"Rect","x":55,"y":14,"w":19,"h":5,"text":"PostgreSQL"},
    {"type":"Rect","x":81,"y":14,"w":17,"h":5,"text":"Audit Worker"},
    {"type":"Arrow","x":24,"y":7,"x2":30,"y2":7,"elbow":"hv"},
    {"type":"Arrow","x":48,"y":7,"x2":54,"y2":7,"elbow":"hv"},
    {"type":"Arrow","x":74,"y":7,"x2":80,"y2":7,"elbow":"hv"},
    {"type":"Arrow","x":39,"y":10,"x2":39,"y2":13,"elbow":"hv"},
    {"type":"Arrow","x":64,"y":10,"x2":64,"y2":13,"elbow":"hv"},
    {"type":"Arrow","x":89,"y":10,"x2":89,"y2":13,"elbow":"hv"},
    {"type":"Text","x":25,"y":6,"text":"HTTP"},
    {"type":"Text","x":49,"y":6,"text":"gRPC"},
    {"type":"Text","x":75,"y":6,"text":"pub"},
    {"type":"Text","x":41,"y":11,"text":"verify"},
    {"type":"Text","x":66,"y":11,"text":"SQL"},
    {"type":"Text","x":91,"y":11,"text":"sub"}
  ]
}]]

f = assert io.open("diagram.dio", "w")
f\write dio_json
f\close!

ESC = "\27"
ENTER = "\r"
DOWN, RIGHT = ESC .. "[B", ESC .. "[C"

shot.command("ascii-drawer:new")
shot.wait_ms(600)
shot.command("ascii-drawer:open")
shot.wait_ms(500)

-- Move keyboard cursor from initial (10,5) to (61,7) inside "Order Service" and select it
shot.term_input("1")
for i = 1, 51
  shot.term_input(RIGHT)
for i = 1, 2
  shot.term_input(DOWN)
shot.term_input(ENTER)
shot.wait_ms(400)

shot.capture_png("/tmp/ad-readme/shot-readme.png")
print "AD_README_SHOT_DONE"
