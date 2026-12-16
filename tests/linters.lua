-- Contract of `lang.linters`: which buffers are linted, with which linters,
-- and when. Process handling and parsing belong to nvim-lint and are not
-- tested here; the fake linters below only record that they ran.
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
        vim.opt.runtimepath:prepend(...)
        vim.opt.packpath:prepend(assert(vim.env.POINCARE_PACKPATH))
        vim.cmd.packadd("lz.n")
        require("lang.linters").setup()
        require("lz.n").trigger_load("nvim-lint")

        _G.runs = {}
        _G.notifications = {}
        vim.notify = function(message)
          table.insert(_G.notifications, message)
        end

        -- Each fake records the buffer it linted and reports one diagnostic.
        local function fake(name, cmd)
          require("lint").linters[name] = {
            name = name,
            cmd = cmd,
            args = { "-c", "printf " .. name },
            stdin = false,
            append_fname = false,
            ignore_exitcode = true,
            parser = function(output, bufnr)
              table.insert(_G.runs, { name = name, buf = bufnr })
              return {
                { lnum = 0, col = 0, message = output, severity = 1 },
              }
            end,
          }
        end

        fake("first", "sh")
        -- A function cmd is evaluated on every start attempt, even when
        -- nvim-lint later cancels the run, so it counts starts.
        _G.starts = 0
        fake("second", function()
          _G.starts = _G.starts + 1
          return "sh"
        end)
        fake("missing", "poincare-no-such-linter")
      ]],
        { root .. "/src" }
      )
    end,
    post_once = child.stop,
  },
})

-- Let scheduled requests and the fake processes finish.
local function settle()
  child.lua([[vim.wait(300, function() return false end, 10)]])
end

-- A named, loaded `text` buffer with the given linters selected by `use`.
-- Buffers without a filetype are never linted. Setting the filetype is itself
-- a lint trigger, so that first lint finishes and is forgotten here.
local function buffer(spec)
  local buf = child.lua(
    [[
    local spec, path = ...
    local buf = vim.api.nvim_create_buf(true, false)
    vim.api.nvim_buf_set_name(buf, path)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "text" })
    -- Select linters after the filetype, as an ftplugin does: a filetype
    -- change runs b:undo_ftplugin, which clears the selection.
    vim.bo[buf].filetype = "text"
    if spec ~= vim.NIL then
      vim.api.nvim_buf_call(buf, function()
        require("lang.linters").use(spec)
      end)
    end
    return buf
  ]],
    { spec == nil and vim.NIL or spec, child.fn.tempname() .. ".txt" }
  )

  settle()
  child.lua("_G.runs = {}; _G.starts = 0")
  return buf
end

local function written(buf)
  child.api.nvim_exec_autocmds("BufWritePost", { buffer = buf })
end

local function runs()
  return child.lua_get("_G.runs")
end

T["use() stores a list of linter names"] = function()
  local one = buffer("first")
  local two = buffer({ "first", "second" })

  eq(child.lua_get("vim.b[...].lang_linters", { one }), { "first" })
  eq(child.lua_get("vim.b[...].lang_linters", { two }), { "first", "second" })
end

T["use() rejects specs that are not names"] = function()
  local rejected = child.lua([[
    local rejected = {}
    for name, spec in pairs({
      map = { linter = "first" },
      sparse = { [1] = "first", [3] = "second" },
      number = { "first", 42 },
      scalar = 42,
    }) do
      if not pcall(require("lang.linters").use, spec) then
        table.insert(rejected, name)
      end
    end
    table.sort(rejected)
    return rejected
  ]])

  eq(rejected, { "map", "number", "scalar", "sparse" })
end

T["a write lints the buffer with its selected linters"] = function()
  local buf = buffer({ "first", "second" })

  written(buf)
  settle()

  local got = runs()
  table.sort(got, function(a, b)
    return a.name < b.name
  end)
  eq(got, { { name = "first", buf = buf }, { name = "second", buf = buf } })

  local namespace = child.lua_get([[require("lint").get_namespace("first")]])
  eq(
    child.lua_get(
      "vim.diagnostic.get(...)[1].message",
      { buf, { namespace = namespace } }
    ),
    "first"
  )
end

T["a buffer without selected linters is not linted"] = function()
  -- linters_by_ft is not consulted: only `use` selects linters.
  child.lua([[require("lint").linters_by_ft.text = { "first" }]])
  local buf = buffer(nil)

  written(buf)
  settle()

  eq(runs(), {})
end

T["missing executables are skipped silently"] = function()
  local buf = buffer({ "missing", "first" })

  child.v.errmsg = ""
  written(buf)
  settle()

  eq(runs(), { { name = "first", buf = buf } })
  eq(child.lua_get("_G.notifications"), {})
  eq(child.v.errmsg, "")
end

T["requests in one event-loop turn are coalesced"] = function()
  local buf = buffer("second")

  -- The cost of one request; nvim-lint hides extra runs by cancelling them,
  -- so compare start attempts rather than results.
  written(buf)
  settle()
  local single = child.lua_get("_G.starts")
  assert(single > 0, "a single write did not start the linter")

  child.lua(
    [[
    local buf = ...
    -- Not BufReadPost or FileType: here they would re-detect the filetype,
    -- whose b:undo_ftplugin clears the selection with no ftplugin to restore it.
    for _ = 1, 3 do
      vim.api.nvim_exec_autocmds("BufWritePost", { buffer = buf })
    end
  ]],
    { buf }
  )
  settle()

  eq(child.lua_get("_G.starts"), 2 * single)
  eq(#runs(), 2)
end

T["the run uses the linters selected when it starts"] = function()
  local buf = buffer("first")

  child.lua(
    [[
    local buf = ...
    vim.api.nvim_exec_autocmds("BufWritePost", { buffer = buf })
    vim.api.nvim_buf_call(buf, function()
      require("lang.linters").use("second")
    end)
  ]],
    { buf }
  )
  settle()

  eq(runs(), { { name = "second", buf = buf } })
end

T["a background buffer is linted, not the current one"] = function()
  local target = buffer("first")
  local current = buffer("second")

  child.api.nvim_set_current_buf(current)
  written(target)
  settle()

  eq(runs(), { { name = "first", buf = target } })
end

T["a buffer unloaded before the run is skipped"] = function()
  local buf = buffer("first")

  child.v.errmsg = ""
  child.lua(
    [[
    local buf = ...
    vim.api.nvim_exec_autocmds("BufWritePost", { buffer = buf })
    vim.api.nvim_buf_delete(buf, { unload = true, force = true })
  ]],
    { buf }
  )
  settle()

  eq(runs(), {})
  eq(child.v.errmsg, "")
end

return T
