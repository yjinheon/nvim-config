local logo = require("config.snacks_logos").pick()

return {
  "folke/snacks.nvim",
  priority = 1000,
  lazy = false,
  keys = require("config.snacks_keys"),
  opts = {
    bigfile = { enabled = true },
    bufdelete = { enabled = true },
    debug = { enabled = false },
    git = { enabled = true },
    gitbrowse = { enabled = true },
    lazygit = { enabled = true },
    notify = { enabled = true },
    notifier = {
      enabled = true,
      timeout = 3000,
    },
    picker = {
      hidden = true,
      ignored = true,
      sources = {
        files = {
          hidden = true,
          --ignored = true,
          actions = require("util.picker_file_actions").actions,
          win = {
            input = { keys = require("util.picker_file_actions").keys },
            list = { keys = require("util.picker_file_actions").keys },
          },
        },
      },
    },
    quickfile = { enabled = true },
    rename = { enabled = false },
    statuscolumn = { enabled = true },
    terminal = { enabled = true },
    toggle = { enabled = true },
    win = { enabled = true },
    words = { enabled = true },
    styles = {
      notification = {
        wo = { wrap = true }, -- wrap notifications
      },
    },

    dashboard = {
      preset = {
        header = logo,
      },
      sections = {
        { section = "header" },
        --{ icon = " ", title = "keymaps", section = "keys", indent = 2, padding = 1 },
        { icon = " ", title = "recent files", section = "recent_files", indent = 2, padding = 1 },
        { icon = " ", title = "projects", section = "projects", indent = 2, padding = 1 },
        { section = "startup" },
      },
    },
  },
}
