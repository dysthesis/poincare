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
      child.lua(
        [[
        local src = ...
        vim.opt.runtimepath:prepend(src)
        vim.opt.runtimepath:append(src .. "/after")
        vim.opt.packpath:prepend(assert(vim.env.POINCARE_PACKPATH))
        vim.cmd.packadd("lz.n")
        vim.cmd.packadd("nvim-treesitter-grammar-lua")
        vim.cmd.packadd("nvim-treesitter-grammar-rust")
        -- Not `require("lang").setup()`: that starts real language servers.
        require("lang.formatters").setup()
        require("lang.fold").setup()
        require("lz.n").load(require("lang.plugins"))
      ]],
        { root .. "/src" }
      )
    end,
    post_once = child.stop,
  },
})

local function edit(name)
  local path = child.fn.tempname() .. "/" .. name
  child.fn.mkdir(vim.fs.dirname(path), "p")
  child.fn.writefile({}, path)
  child.cmd("edit " .. child.fn.fnameescape(path))
  return path
end

local function state()
  return child.lua([[
    return {
      formatter = vim.b.lang_formatter,
      linters = vim.b.lang_linters,
      fold = vim.b.lang_fold,
      foldmethod = vim.wo.foldmethod,
      foldcolumn = vim.wo.foldcolumn,
    }
  ]])
end

local function has_buffer_map(mode, lhs)
  return child.lua(
    [[
    local mode, lhs = ...
    return vim.fn.maparg(lhs, mode, false, true).buffer == 1
  ]],
    { mode, lhs }
  )
end

T["a Lua buffer gets its formatter, linters and folds"] = function()
  edit("a.lua")
  local got = state()

  eq(got.linters, { "selene" })
  eq(got.fold, true)
  eq(got.foldmethod, "expr")
  eq(got.foldcolumn, "1")
  if child.fn.executable("stylua") == 1 then
    eq(got.formatter[1], "stylua")
  end
end

T["changing the filetype undoes the buffer configuration"] = function()
  edit("a.lua")
  child.cmd("set filetype=text")

  eq(state(), {
    foldmethod = "manual",
    foldcolumn = "0",
  })
end

T["a buffer loaded in the background gets folds when shown"] = function()
  edit("a.lua")
  local path = child.fn.tempname() .. ".lua"
  child.fn.writefile({ "local x = 1" }, path)
  child.lua(
    [[
    local buf = vim.fn.bufadd(...)
    vim.fn.bufload(buf)
    vim.cmd.enew()
    vim.api.nvim_win_set_buf(0, buf)
  ]],
    { path }
  )

  eq(child.bo.filetype, "lua")
  eq(child.wo.foldcolumn, "1")
  eq(child.wo.foldmethod, "expr")
end

T["a new buffer in a folded window does not inherit folds"] = function()
  edit("a.lua")
  child.cmd("enew")

  eq(child.wo.foldcolumn, "0")
  eq(child.wo.foldmethod, "manual")
end

T["SQL commands and maps are buffer-local"] = function()
  edit("query.sql")

  eq(child.api.nvim_buf_get_commands(0, {}).SQLiteUse ~= nil, true)
  eq(has_buffer_map("n", "<leader>dq"), true)
  eq(has_buffer_map("x", "<leader>dq"), true)

  child.cmd("set filetype=text")
  eq(child.api.nvim_buf_get_commands(0, {}).SQLiteUse, nil)
  eq(child.fn.maparg("<leader>dq", "n"), "")
  eq(child.fn.maparg("<leader>dq", "x"), "")

  edit("b.lua")
  eq(child.api.nvim_buf_get_commands(0, {}).SQLiteUse, nil)
  eq(child.fn.maparg("<leader>dq", "n"), "")
end

T["ferris maps are buffer-local to Rust buffers"] = function()
  edit("main.rs")

  eq(has_buffer_map("n", "gD"), true)
  eq(
    child.lua_get([[vim.fn.maparg("gD", "n", false, true).desc]]),
    "Go to documentation"
  )

  child.cmd("set filetype=text")
  for _, lhs in ipairs({ "gm", "gS", "gM", "gh", "gD" }) do
    eq(child.fn.maparg(lhs, "n"), "")
  end

  edit("b.lua")
  eq(child.fn.maparg("gD", "n"), "")
end

return T
