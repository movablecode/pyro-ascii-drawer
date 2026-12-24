{
  name: "ascii-drawer"
  version: "0.2.0"
  description: "ASCIIFlow-style diagram editor (Workarea TUI + mouse/keyboard + .dio export)"
  author: "Pyro ASCII Drawer contributors"
  min_pyro: "0.7.0"
  entry: "init.lua"
  vm: "main"
  standalone: true

  activation: {
    on_command: {
      "ascii-drawer:new"
      "ascii-drawer:insert"
      "ascii-drawer:copy"
      "ascii-drawer:paste"
      "ascii-drawer:save"
      "ascii-drawer:open"
    }
  }

  commands: {
    { id: "ascii-drawer:new",    desc: "ASCII Drawer: New / Open Workarea" }
    { id: "ascii-drawer:insert", desc: "ASCII Drawer: Insert ASCII at Cursor" }
    { id: "ascii-drawer:copy",   desc: "ASCII Drawer: Copy Selection / Canvas" }
    { id: "ascii-drawer:paste",  desc: "ASCII Drawer: Paste Copied ASCII to Buffer" }
    { id: "ascii-drawer:save",   desc: "ASCII Drawer: Save .dio JSON" }
    { id: "ascii-drawer:open",   desc: "ASCII Drawer: Open .dio JSON" }
  }

  permissions: {
    fs: true
  }
}
