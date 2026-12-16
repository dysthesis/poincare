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
      child.lua("require('lz.n').load(require('lang.plugins'))")
    end,
    post_once = child.stop,
  },
})

-- Put a placeholder `lean` executable on PATH, or hide every `lean`.
local function lean_on_path(present)
  local bin = child.fn.tempname()
  child.fn.mkdir(bin, "p")
  if present then
    child.fn.writefile({ "#!/bin/sh", "exit 1" }, bin .. "/lean")
    child.fn.setfperm(bin .. "/lean", "rwx------")
  end
  child.lua(
    [[
    local bin, present = ...
    local dirs = vim.tbl_filter(function(dir)
      return vim.fn.executable(dir .. "/lean") == 0
    end, vim.split(vim.env.PATH, ":", { plain = true }))
    vim.env.PATH = (present and bin .. ":" or "") .. table.concat(dirs, ":")
  ]],
    { bin, present }
  )
end

T["a Lean buffer loads lean.nvim lazily"] = function()
  lean_on_path(false)
  eq(child.lua_get("package.loaded.lean ~= nil"), false)
  eq(child.fn.exists(":LeanInfoviewToggle"), 0)

  child.bo.filetype = "lean"

  eq(child.fn.exists(":LeanInfoviewToggle"), 2)
  local map = child.fn.maparg("<LocalLeader>i", "n", false, true)
  eq({ map.buffer, map.rhs }, { 1, "<Plug>(LeanInfoviewToggle)" })
end

T["leanls stays disabled and silent without a Lean toolchain"] = function()
  lean_on_path(false)
  child.bo.filetype = "lean"
  -- Let any root resolution or server start run before checking.
  vim.uv.sleep(200)

  eq(child.lua_get("vim.lsp.is_enabled('leanls')"), false)
  eq(child.lua_get("#vim.lsp.get_clients()"), 0)
  eq(child.lua_get("vim.v.errmsg"), "")
end

-- No Lean buffer is opened, so the placeholder `lean` is never started.
T["leanls is enabled when a Lean toolchain is on PATH"] = function()
  lean_on_path(true)
  child.lua("require('lz.n').trigger_load('lean-nvim')")

  eq(child.lua_get("vim.lsp.is_enabled('leanls')"), true)
end

T["Lean abbreviations insert Unicode"] = function()
  lean_on_path(false)
  child.bo.filetype = "lean"
  -- Separate keys: lean.nvim finishes an expansion on a later event-loop turn.
  child.type_keys(10, "i", unpack(vim.split([[\to x \and y]], "")))
  child.type_keys("<Esc>")
  eq(child.api.nvim_buf_get_lines(0, 0, -1, false), { "→ x ∧ y" })
end

return T
