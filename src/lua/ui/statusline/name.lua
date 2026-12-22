local M = {}
local literal = require("ui.statusline.text")

function M.component()
  local path = vim.api.nvim_buf_get_name(0)

  local name = path == "" and "[No Name]" or vim.fs.basename(path)

  local result = {
    "%#StatusLineName#",
    literal(name),
  }

  if vim.bo.modified then
    table.insert(result, "%#StatusLineModified#")
    table.insert(result, " ●")
  end

  if vim.bo.readonly then
    result[#result + 1] = "%#StatusLineReadonly#"
    result[#result + 1] = " "
  end

  return table.concat(result)
end

return M
