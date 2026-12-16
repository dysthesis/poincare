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
      child.lua("require('treesitter'); require('indentscope')")
      child.cmd("doautocmd BufEnter")
    end,
    post_once = child.stop,
  },
})

local lines = { "if x then", "  a()", "  b()", "end", "z" }

local function set(row)
  child.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  child.api.nvim_win_set_cursor(0, { row, 0 })
end
local function get()
  return child.api.nvim_buf_get_lines(0, 0, -1, false)
end
-- Rows that show the scope symbol, after the draw delay.
local function drawn_rows()
  return child.lua_get([[(function()
    vim.api.nvim_exec_autocmds("CursorMoved", {})
    vim.wait(300)
    local ns = vim.api.nvim_get_namespaces().MiniIndentscope
    local rows = {}
    for _, m in ipairs(vim.api.nvim_buf_get_extmarks(0, ns, 0, -1, {})) do
      rows[#rows + 1] = m[2] + 1
    end
    return rows
  end)()]])
end

T["header line draws the scope of its body"] = function()
  set(1)
  eq(drawn_rows(), { 2, 3 })
end

T["special buffers draw nothing"] = function()
  child.cmd("setlocal buftype=nofile")
  set(2)
  eq(drawn_rows(), {})
end

T["iI and aI select the scope without and with borders"] = function()
  set(2)
  child.type_keys("diI")
  eq(get(), { "if x then", "end", "z" })
  set(2)
  child.type_keys("daI")
  eq(get(), { "z" })
end

T["[i and ]i jump to the scope borders"] = function()
  set(2)
  child.type_keys("]i")
  eq(child.api.nvim_win_get_cursor(0), { 4, 0 })
  child.type_keys("[i")
  eq(child.api.nvim_win_get_cursor(0), { 1, 0 })
end

T["tree-sitter textobjects keep ai/ii"] = function()
  for _, lhs in ipairs({ "ai", "ii" }) do
    eq(
      child
        .lua_get("vim.fn.maparg(...).desc", { lhs, "o", false, true })
        :sub(1, 3),
      "TS "
    )
  end
end

return T
