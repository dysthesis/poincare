local M = {}

---Append an Ex command to the current buffer's `b:undo_ftplugin`.
---Neovim runs it before loading the ftplugins for a new filetype.
---Commands are joined with a bare `|`: a space before it would become part
---of the left-hand side of a preceding `:unmap` (see `:h map-bar`).
---@param cmd string
function M.undo(cmd)
  local existing = vim.b.undo_ftplugin

  if existing == nil or existing == "" then
    vim.b.undo_ftplugin = cmd
  else
    vim.b.undo_ftplugin = existing .. "|" .. cmd
  end
end

return M
