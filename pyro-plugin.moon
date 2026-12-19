{
  name: "ascii-drawer"
  version: "0.1.0"
  description: "ASCIIFlow-style diagram editor (Workarea TUI + mouse/keyboard + .dio export)"
  author: "Pyro ASCII Drawer contributors"
  min_pyro: "0.7.0"
  entry: "init.lua"
  vm: "main"

  activation: {
    on_command: {
      "ascii-drawer:new"
      "ascii-drawer:insert"
      "ascii-drawer:save"
      "ascii-drawer:open"
    }
  }

  commands: {
    { id: "ascii-drawer:new",    desc: "ASCII Drawer: New / Open Workarea" }
    { id: "ascii-drawer:insert", desc: "ASCII Drawer: Insert ASCII at Cursor" }
    { id: "ascii-drawer:save",   desc: "ASCII Drawer: Save .dio JSON" }
    { id: "ascii-drawer:open",   desc: "ASCII Drawer: Open .dio JSON" }
  }

  permissions: {
    fs: true
  }
}
