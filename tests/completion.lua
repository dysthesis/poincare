local MiniTest = require("mini.test")
local root = vim.fs.dirname(
  vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
)
local child = MiniTest.new_child_neovim()
local eq = MiniTest.expect.equality
local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      child.restart()
      child.lua("vim.opt.runtimepath:prepend(...)", { root .. "/src" })
      child.lua([[vim.opt.packpath:prepend(assert(vim.env.POINCARE_PACKPATH))]])
      child.cmd("packadd lz.n")
      child.lua([[
        require('completion')
        vim.bo.omnifunc = 'v:lua.MiniCompletion.completefunc_lsp'
        vim.lsp.get_clients = function()
          return { { server_capabilities = { completionProvider = {} } } }
        end
        vim.lsp.buf_request_all = function(_, _, _, callback)
          vim.schedule(function() callback({ { result = _G.items } }) end)
          return function() end
        end
      ]])
    end,
    post_once = child.stop,
  },
})

local function first()
  local menu = child.fn.complete_info({ "matches", "selected" })
  return menu.matches[menu.selected + 1].word
end

local function complete(text, items)
  child.lua("_G.items = ...", { items })
  child.type_keys("i", text, "<C-x><C-o>")
  assert(
    vim.wait(500, function()
      return child.fn.pumvisible() == 1
    end),
    "completion menu did not open"
  )
  return first()
end

local members = {
  { label = "read", sortText = "99" },
  { label = "recv", sortText = "01" },
}

T["server priority breaks fuzzy ties but yields to a stronger match"] = function()
  eq(
    complete("socket.r", {
      { label = "read", sortText = "99" },
      { label = "rare", sortText = "01" },
    }),
    "rare"
  )
  child.type_keys("e")
  eq(first(), "read")
  eq(#child.fn.complete_info({ "matches" }).matches, 2)
end

T["only accepted choices on the same receiver outrank server order"] = function()
  eq(complete("socket.", members), "recv")
  child.type_keys("<C-n>", "<C-y>", "<Esc>")
  eq(child.api.nvim_get_current_line(), "socket.read")
  child.api.nvim_set_current_line("")
  eq(complete("file.", members), "recv")
  child.type_keys("<C-e>", "<Esc>")
  child.api.nvim_set_current_line("")
  eq(complete("socket.r", members), "read")
  child.type_keys("<C-n>", "<C-e>", "<Esc>")
  child.api.nvim_set_current_line("")
  eq(complete("socket.", members), "read")
end

T["prefer server selections unless deprecated"] = function()
  eq(
    complete("obj.", {
      { label = "old", tags = { 1 }, preselect = true, sortText = "01" },
      {
        label = "legacy",
        deprecated = true,
        preselect = true,
        sortText = "02",
      },
      { label = "other", sortText = "03" },
      { label = "best", preselect = true, sortText = "04" },
    }),
    "best"
  )
end

T["no sort keys or equal keys preserve response order"] = function()
  eq(complete("obj.", { { label = "z" }, { label = "a" } }), "z")
  child.type_keys("<C-e>", "<Esc>")
  child.api.nvim_set_current_line("")
  eq(
    complete(
      "obj.",
      { { label = "z", sortText = "1" }, { label = "a", sortText = "1" } }
    ),
    "z"
  )
end

T["different clients do not share a sort scale"] = function()
  local labels = child.lua([[
    local rank = MiniCompletion.config.lsp_completion.process_items
    local matches = rank({
      { client_id = 1, label = "first", sortText = "99" },
      { client_id = 2, label = "second", sortText = "01" },
    }, "")
    return vim.tbl_map(function(item) return item.label end, matches)
  ]])
  eq(labels, { "first", "second" })
end

T["deprecation preserves order within each group"] = function()
  local labels = child.lua([[
    local process = MiniCompletion.config.lsp_completion.process_items
    local items = process({
      { label = "z", tags = { 1 } },
      { label = "y" },
      { label = "a", deprecated = true },
      { label = "b" },
    }, "")
    return vim.tbl_map(function(item) return item.label end, items)
  ]])
  eq(labels, { "y", "b", "z", "a" })
end

T["large fuzzy lists retain independent payloads and duplicate words"] = function()
  local result = child.lua([[
    local process = MiniCompletion.config.lsp_completion.process_items
    local items = {}
    for i = 1, 1024 do
      items[i] = { label = 'item' .. i, filterText = 'word' .. i, data = { i } }
    end
    items[1].filterText = 'αβ'
    local matches = process(items, 'α')
    matches[1].data[1] = -1
    items[2].filterText = 'αβ'
    local both = process(items, 'α')
    return { #matches, matches[1].label, items[1].data[1], both[1].data[1], both[2].data[1] }
  ]])
  eq(result, { 1, "item1", 1, 1, 2 })
end

T["nested completion payloads stay independent on fallback"] = function()
  local result = child.lua([[
    local process = MiniCompletion.config.lsp_completion.process_items
    local items = {}
    for i = 1, 1024 do
      items[i] = { label = 'term' .. i, data = { i, false } }
    end
    items[1].data = { nested = { id = 42 } }
    local matches = process(items, 'term')
    matches[1].data.nested.id = 0
    matches[2].data[1] = 0
    return { items[1].data.nested.id, items[2].data[1], matches[2].data[2] }
  ]])
  eq(result, { 42, 2, false })
end

return T
