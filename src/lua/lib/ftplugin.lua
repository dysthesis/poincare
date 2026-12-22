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

---Set a buffer variable that a filetype change unsets.
---@param name string
---@param value any
function M.set(name, value)
  vim.b[name] = value
  M.undo("unlet! b:" .. name)
end

---Normalise a policy spec that is one item or a list of items.
---@generic T
---@param spec T|T[]
---@param what string plural noun for the error message
---@return T[]
function M.list(spec, what)
  if type(spec) == "string" then
    return { spec }
  end

  assert(
    type(spec) == "table" and vim.islist(spec),
    what .. " must be a string or list"
  )

  return spec
end

return M
