-- M.based on https://jacobnscott.com/posts/nvim-statusline/
local M = {}

local vc = require("ui.statusline.vc")
local severity = vim.diagnostic.severity

-- Statusline directives are authored here; buffer data is literal.
local function literal(value)
  return (value:gsub("%%", "%%%%"))
end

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

local mode_labels = {
  ["n"] = "NOR",
  ["no"] = "OP-PENDING",
  ["nov"] = "OP-PENDING",
  ["noV"] = "OP-PENDING",
  ["no\22"] = "OP-PENDING",
  ["niI"] = "NOR",
  ["niR"] = "NOR",
  ["niV"] = "NOR",
  ["nt"] = "NOR",
  ["ntT"] = "NOR",
  ["v"] = "VIS",
  ["vs"] = "VIS",
  ["V"] = "V-LINE",
  ["Vs"] = "V-LINE",
  ["\22"] = "V-BLOCK",
  ["\22s"] = "V-BLOCK",
  ["s"] = "SELECT",
  ["S"] = "S-LINE",
  ["\19"] = "S-BLOCK",
  ["i"] = "INS",
  ["ic"] = "INS",
  ["ix"] = "INS",
  ["R"] = "REP",
  ["Rc"] = "REP",
  ["Rx"] = "REP",
  ["Rv"] = "V-REP",
  ["Rvc"] = "V-REP",
  ["Rvx"] = "V-REP",
  ["c"] = "CMD",
  ["cv"] = "EX",
  ["ce"] = "EX",
  ["r"] = "REP",
  ["rm"] = "MORE",
  ["r?"] = "CONF",
  ["!"] = "SH",
  ["t"] = "TER",
}

local function mode()
  return "%#StatusLineMode#" .. (mode_labels[vim.fn.mode()] or "")
end

local function name()
  local path = vim.api.nvim_buf_get_name(0)
  local result = {
    "%#StatusLineName#",
    literal(path == "" and "[No Name]" or vim.fs.basename(path)),
  }

  if vim.bo.modified then
    result[#result + 1] = "%#StatusLineModified# ●"
  end

  if vim.bo.readonly then
    result[#result + 1] = "%#StatusLineReadonly# "
  end

  return table.concat(result)
end

local severity_groups = {
  [severity.ERROR] = "Error",
  [severity.WARN] = "Warn",
  [severity.INFO] = "Info",
  [severity.HINT] = "Hint",
}

local diagnostic_icons = {
  [severity.ERROR] = "",
  [severity.WARN] = "",
  [severity.INFO] = "",
  [severity.HINT] = "󰌵",
}

-- Attached LSP client names, then non-zero diagnostic counts by severity.
function M.diagnostic()
  local result = {}

  local names = {}
  for _, client in ipairs(vim.lsp.get_clients({ bufnr = 0 })) do
    names[#names + 1] = client.name
  end
  if #names > 0 then
    table.sort(names)
    result[1] = "%#StatusLineLsp# " .. literal(table.concat(names, ","))
  end

  local counts = vim.diagnostic.count(0)
  for level = severity.ERROR, severity.HINT do
    local count = counts[level] or 0
    if count > 0 then
      result[#result + 1] = ("%%#StatusLine%s#%s %d"):format(
        severity_groups[level],
        diagnostic_icons[level],
        count
      )
    end
  end

  return table.concat(result, " ")
end

local ft_icons = {
  lua = "",
  nix = "󱄅",
  rust = "",
  go = "",
  python = "",
  javascript = "",
  typescript = "",
  markdown = "",
  json = "",
  yaml = "",
  toml = "",
  sh = "",
  bash = "",
  zsh = "",
  c = "",
  cpp = "",
  zig = "",
  typst = "",
}

local function ft()
  local filetype = vim.bo.filetype

  if filetype == "" then
    return ""
  end

  return table.concat({
    "%#StatusLineFtIcon#",
    ft_icons[filetype] or "",
    "%#StatusLineFt# ",
    literal(filetype),
  })
end

local function pos()
  local row = vim.fn.line(".")
  local total = vim.fn.line("$")
  local percent = total <= 1 and 100
    or math.floor(((row - 1) / (total - 1)) * 100)

  return ("%%#StatusLinePosIcon#󰍉%%#StatusLinePos# %d:%d  %d%%%%"):format(
    row,
    vim.fn.virtcol("."),
    percent
  )
end

function M.vc()
  local status = vc.status()

  if not status then
    return ""
  end

  return "%#StatusLineVcIcon# %#StatusLineVc# "
    .. literal(status.label)
    .. (status.dirty and "%#StatusLineVcDirty# ±" or "")
end

local function project()
  local root = vim.fs.root(0, { ".git", "flake.nix" })

  if not root then
    return ""
  end

  return "%#StatusLineProjectIcon#󰉋%#StatusLineProject# "
    .. literal(vim.fs.basename(root))
end

function M.render()
  if tonumber(vim.g.actual_curwin) ~= vim.fn.win_getid() then
    return "[INACTIVE]"
  end

  return table.concat({ mode(), name(), M.vc() }, " ")
    .. "%="
    .. table.concat({ M.diagnostic(), ft(), pos(), project() }, " ")
end

return M
