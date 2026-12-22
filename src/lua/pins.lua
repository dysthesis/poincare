local M = {}

local state_dir = vim.fs.joinpath(vim.fn.stdpath("state"), "pins")

local function within(root, path)
  return root == "/" or path == root or vim.startswith(path, root .. "/")
end

local function save(file, pinned)
  vim.fn.mkdir(state_dir, "p")
  vim.fn.writefile({ vim.json.encode(pinned) }, file)
end

-- The state file is the only store: it is read on every operation, so pins
-- changed by another Neovim instance are seen rather than overwritten.
---@return string root, string file, string[] pinned
local function current()
  local root = vim.fs.root(0, ".git") or vim.fn.getcwd()
  root = vim.fs.normalize(vim.fn.fnamemodify(root, ":p"))
  local file = vim.fs.joinpath(state_dir, vim.fn.sha256(root) .. ".json")

  if vim.fn.filereadable(file) == 0 then
    return root, file, {}
  end

  local ok, value =
    pcall(vim.json.decode, table.concat(vim.fn.readfile(file), "\n"))
  if not ok or type(value) ~= "table" then
    value = {}
  end

  local pinned = {}
  local changed = false
  for _, entry in ipairs(value) do
    local normalized = type(entry) == "string"
        and entry:sub(1, 1) == "/"
        and vim.fs.normalize(entry)
      or nil
    if normalized and within(root, normalized) then
      pinned[#pinned + 1] = normalized
      changed = changed or normalized ~= entry
    else
      changed = true
    end
  end
  if changed then
    -- Migrate old external pins without deleting the state file or local pins.
    save(file, pinned)
  end
  return root, file, pinned
end

function M.toggle()
  local path = vim.api.nvim_buf_get_name(0)
  if path == "" then
    return
  end
  path = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))

  local root, file, pinned = current()
  if not within(root, path) then
    return
  end

  for i, pinned_path in ipairs(pinned) do
    if pinned_path == path then
      table.remove(pinned, i)
      save(file, pinned)
      return
    end
  end

  if #pinned < 10 then
    pinned[#pinned + 1] = path
    save(file, pinned)
  end
end

function M.select(i)
  local _, _, pinned = current()
  local path = pinned[i]

  if path then
    vim.cmd.edit(vim.fn.fnameescape(path))
  end
end

function M.show()
  local _, _, pinned = current()

  if #pinned == 0 then
    vim.notify("No pinned buffers")
    return
  end

  local lines = {}

  for i, path in ipairs(pinned) do
    lines[#lines + 1] = ("%d: %s"):format(i, vim.fn.fnamemodify(path, ":~:."))
  end

  vim.notify(table.concat(lines, "\n"))
end

function M.setup()
  vim.keymap.set("n", "<leader>h", M.toggle)

  for i = 1, 9 do
    vim.keymap.set("n", "<leader>" .. i, function()
      M.select(i)
    end)
  end

  vim.keymap.set("n", "<leader>p", M.show, {
    desc = "Show pinned buffers",
  })

  vim.keymap.set("n", "<leader>0", function()
    M.select(10)
  end)
end

return M
