-- Neovim adds `after/` only for the standard config directory. This config is
-- also loaded with `-u` (Nix wrapper, tests), so add its own `after/` for
-- `after/ftplugin/*`.
local init_path = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")
vim.opt.runtimepath:append(
  vim.fs.normalize(vim.fs.joinpath(vim.fs.dirname(init_path), "after"))
)

local o, g = vim.o, vim.g
o.pumheight = 10 -- max height of completion menu
g.mapleader = " "
g.maplocalleader = "\r"

-- remove netrw banner for cleaner looking
g.netrw_banner = 0

o.clipboard = "unnamedplus"
o.cursorline = true -- enable cursor line
o.termguicolors = true -- enable rgb colors
o.confirm = true -- show dialog for unsaved file(s) before quit
o.updatetime = 200 -- save swap file with 200ms debouncing
o.ignorecase = true -- case-insensitive search
o.smartcase = true -- , until search pattern contains upper case characters
o.smartindent = true -- auto-indenting when starting a new line
o.shiftround = true -- round indent to multiple of 'shiftwidth'
o.shiftwidth = 0 -- 0 to follow the 'tabstop' value
o.tabstop = 4 -- tab width
o.undofile = true -- enable persistent undo
o.undolevels = 10000 -- 10x more undo levels

o.list = true -- use special characters to represent things like tabs or trailing spaces
o.listchars = {
  tab = "▏ ",
  trail = "·",
  extends = "»",
  precedes = "«",
}

require("ui")
require("icons")
require("picker")
require("treesitter")
require("completion")
require("lsp")
require("lang").setup()
require("surround")
require("autopair")
require("indentscope")
require("pins").setup()
require("tab").setup()

-- Debugger loads on first use; see lua/debugger.lua.
local function debugger(fn)
  return function()
    require("debugger")[fn]()
  end
end
for lhs, fn in pairs({
  ["<F5>"] = "start_or_continue",
  ["<S-F5>"] = "terminate",
  ["<F9>"] = "toggle_breakpoint",
  ["<F10>"] = "step_over",
  ["<F11>"] = "step_into",
  ["<S-F11>"] = "step_out",
  ["<F8>"] = "frame_up",
  ["<S-F8>"] = "frame_down",
}) do
  vim.keymap.set("n", lhs, debugger(fn), { desc = "Debug: " .. fn })
end
vim.keymap.set(
  { "n", "x" },
  "<F7>",
  debugger("evaluate"),
  { desc = "Debug: evaluate" }
)
vim.api.nvim_create_user_command("Debug", function(a)
  require("debugger").start_or_continue(a.fargs)
end, { nargs = "*", complete = "file", desc = "Debug program [args]" })
