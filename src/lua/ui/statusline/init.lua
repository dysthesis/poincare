-- M.based on https://jacobnscott.com/posts/nvim-statusline/
local M = {}

local mode = require("ui.statusline.mode")
local name_component = require("ui.statusline.name")
local ft = require("ui.statusline.ft")
local pos = require("ui.statusline.pos")
local diagnostics = require("ui.statusline.diagnostic")
local project = require("ui.statusline.project")
local vc = require("ui.statusline.vc")

M.left_components = {
  mode,
  name_component,
  vc,
}

M.right_components = {

  diagnostics,
  ft,
  pos,
  project,
}

-- Each group takes StatusLine's background and its source group's foreground.
M.hl_sources = {
  Mode = { "LineNr", bold = true },
  Name = { "Normal" },
  Modified = { "DiagnosticWarn" },
  VcIcon = { "Conceal" },
  Vc = { "Conceal" },
  VcDirty = { "DiagnosticInfo" },
  Lsp = { "Conceal" },
  Error = { "DiagnosticError" },
  Warn = { "DiagnosticWarn" },
  Info = { "DiagnosticInfo" },
  Hint = { "DiagnosticHint" },
  FtIcon = { "LineNr" },
  Ft = { "Normal" },
  PosIcon = { "LineNr" },
  Pos = { "Normal" },
  ProjectIcon = { "LineNr" },
  Project = { "Normal" },
}

local function resolved(group)
  return vim.api.nvim_get_hl(0, { name = group, link = false, create = false })
end

function M.set_hl_groups()
  local bg = resolved("StatusLine").bg
  for name, source in pairs(M.hl_sources) do
    vim.api.nvim_set_hl(0, "StatusLine" .. name, {
      fg = resolved(source[1]).fg,
      bg = bg,
      bold = source.bold,
    })
  end
  vim.api.nvim_set_hl(0, "StatusLineReadonly", { link = "StatusLine" })
end

M.set_hl_groups()

vim.api.nvim_create_autocmd("ColorScheme", {
  group = vim.api.nvim_create_augroup("my_statusline", { clear = true }),
  desc = "Re-apply statusline highlights on colorscheme change",
  callback = M.set_hl_groups,
})

M.sep = " "

function M.push_section(modeline, section)
  for idx, component in ipairs(section) do
    if idx ~= 1 then
      table.insert(modeline, M.sep)
    end

    table.insert(modeline, component.component())
  end
end

function M.render()
  local active = vim.fn.win_getid()
  local status = tonumber(vim.g.actual_curwin)

  if status ~= active then
    return "[INACTIVE]"
  end

  local modeline = {}

  M.push_section(modeline, M.left_components)
  table.insert(modeline, "%=")
  M.push_section(modeline, M.right_components)

  return table.concat(modeline)
end

return M
