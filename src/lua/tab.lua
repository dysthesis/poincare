-- Do-what-I-mean behaviour for <TAB>
local M = {}

-- Insert / Select mode; priority is:
--   1. Completion menu
--   2. Active snippet (as the built-in |default-mappings|)
--   3. Literal key
local function insert_key(key, menu_key, direction)
  return function()
    if vim.fn.pumvisible() == 1 then
      return menu_key
    end
    -- vim.snippet may be absent; the literal key must still work.
    if vim.snippet and vim.snippet.active({ direction = direction }) then
      return ("<Cmd>lua vim.snippet.jump(%d)<CR>"):format(direction)
    end
    return key
  end
end

-- Normal mode; priority is:
--   1. Fold containing the cursor
--   2. Native <Tab> behaviour: jump-list forwards (<C-i>)
local function normal_tab()
  if vim.wo.foldenable and vim.fn.foldlevel(".") > 0 then
    return "za"
  end
  return "<C-i>"
end

function M.setup()
  vim.keymap.set({ "i", "s" }, "<Tab>", insert_key("<Tab>", "<C-n>", 1), {
    expr = true,
    silent = true,
    desc = "DWIM Tab",
  })

  vim.keymap.set({ "i", "s" }, "<S-Tab>", insert_key("<S-Tab>", "<C-p>", -1), {
    expr = true,
    silent = true,
    desc = "DWIM Shift-Tab",
  })

  vim.keymap.set("n", "<Tab>", normal_tab, {
    expr = true,
    silent = true,
    desc = "DWIM Tab",
  })

  -- Opposite of <C-i>: move backwards through the jump list.
  vim.keymap.set("n", "<S-Tab>", "<C-o>", {
    silent = true,
    desc = "Jump backwards",
  })
end

return M
