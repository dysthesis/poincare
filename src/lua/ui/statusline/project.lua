local M = {}
local literal = require("ui.statusline.text")

function M.component()
  local root = vim.fs.root(0, {
    ".git",
    "flake.nix",
  })

  if not root then
    return ""
  end

  return table.concat({
    "%#StatusLineProjectIcon#",
    "󰉋",
    "%#StatusLineProject#",
    " ",
    literal(vim.fs.basename(root)),
  })
end

return M
