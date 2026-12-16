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
      child.lua("require('treesitter'); require('surround')")
      child.cmd("doautocmd BufEnter")
    end,
    post_once = child.stop,
  },
})

local function set(lines, col)
  child.api.nvim_buf_set_lines(0, 0, -1, false, lines)
  child.api.nvim_win_set_cursor(0, { 1, col or 0 })
end
local function get()
  return child.api.nvim_buf_get_lines(0, 0, -1, false)
end

T["textobjects and surroundings find the next pair on the line"] = function()
  set({ "f (a) [b]" })
  child.type_keys("ci(", "x", "<Esc>", "0", "sd[")
  eq(get(), { "f (x) b" })
end

T["any-quote surrounding is replaced without naming its kind"] = function()
  set({ [[say "hi" now]] }, 5)
  child.type_keys("srq'")
  eq(get(), { "say 'hi' now" })
end

T["textobjects reach a pair opened lines above"] = function()
  set({ "f(", "  a,", "  b", ")" })
  child.api.nvim_win_set_cursor(0, { 3, 2 })
  child.type_keys("di)")
  eq(get(), { "f()" })
end

T["linewise add puts the pair on own lines"] = function()
  set({ "x" })
  child.type_keys("V", "sa}")
  eq(get(), { "{", "\tx", "}" })
end

T["tree-sitter textobjects keep an/in/al/il"] = function()
  for _, lhs in ipairs({ "an", "in", "al", "il" }) do
    eq(
      child
        .lua_get("vim.fn.maparg(...).desc", { lhs, "o", false, true })
        :sub(1, 3),
      "TS "
    )
  end
end

return T
