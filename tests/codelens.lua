local MiniTest = require("mini.test")
local root = vim.fs.dirname(
  vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
)
local child = MiniTest.new_child_neovim()
local eq = MiniTest.expect.equality
local dir

local T = MiniTest.new_set({
  hooks = {
    pre_once = function()
      dir = vim.fn.tempname()
      vim.fn.mkdir(dir, "p")
      vim.fn.writefile({ "a", "b", "c", "d" }, dir .. "/a.rs")
    end,
    pre_case = function()
      child.restart()
      child.lua("vim.opt.runtimepath:prepend(...)", { root .. "/src" })
      child.lua("ra = dofile(...)", { root .. "/src/lsp/rust_analyzer.lua" })
      child.lua("uri = vim.uri_from_fname(...)", { dir .. "/a.rs" })
    end,
    post_once = function()
      child.stop()
      vim.fn.delete(dir, "rf")
    end,
  },
})

local function show(lines)
  child.lua(
    [[
    local locations = {}
    for _, l in ipairs(...) do
      local pos = { line = l - 1, character = 0 }
      locations[#locations + 1] =
        { uri = uri, range = { start = pos, ["end"] = pos } }
    end
    ra.commands["rust-analyzer.showReferences"](
      { title = "refs", arguments = { uri, {}, locations } },
      { client_id = 0 }
    )
  ]],
    { lines }
  )
end

T["show_references jumps to a single location"] = function()
  show({ 3 })
  eq(child.lua_get("vim.api.nvim_buf_get_name(0)"), dir .. "/a.rs")
  eq(child.lua_get("vim.api.nvim_win_get_cursor(0)[1]"), 3)
  eq(child.lua_get("#vim.fn.getqflist()"), 0)
end

T["show_references lists several locations in quickfix"] = function()
  show({ 2, 4 })
  eq(
    child.lua_get(
      "vim.tbl_map(function(i) return i.lnum end, vim.fn.getqflist())"
    ),
    { 2, 4 }
  )
  eq(child.lua_get("vim.fn.getwinvar(0, '&buftype')"), "quickfix")
end

T["runSingle runs cargo with executable args in a reused terminal"] = function()
  child.lua([[
    calls = {}
    vim.fn.jobstart = function(cmd, opts)
      calls[#calls + 1] = { cmd = cmd, cwd = opts.cwd, env = opts.env }
      return 0
    end
    run = function()
      ra.commands["rust-analyzer.runSingle"]({ arguments = { {
        label = "test t",
        kind = "cargo",
        args = {
          cargoArgs = { "test", "--package", "fx" },
          executableArgs = { "t", "--exact" },
          cwd = "/w",
          environment = { RUST_BACKTRACE = "short" },
        },
      } } })
    end
  ]])
  local wins = child.lua_get("#vim.api.nvim_list_wins()")
  child.lua("run(); run()")
  eq(child.lua_get("calls[1]"), {
    cmd = { "cargo", "test", "--package", "fx", "--", "t", "--exact" },
    cwd = "/w",
    env = { RUST_BACKTRACE = "short" },
  })
  eq(child.lua_get("#calls"), 2)
  eq(child.lua_get("#vim.api.nvim_list_wins()"), wins + 1)
  eq(child.lua_get("vim.bo.buftype"), "")
end

T["debugSingle builds the test and debugs the last executable"] = function()
  child.lua([[
    package.loaded.debugger = { start = function(c) started = c end }
    vim.system = function(cmd, opts, on_exit)
      built = { cmd = cmd, cwd = opts.cwd }
      on_exit({ code = 0, stdout = table.concat({
        '{"reason":"compiler-artifact","executable":null}',
        '{"reason":"compiler-artifact","executable":"/w/target/fx-1"}',
        '{"reason":"build-finished","success":true}',
      }, "\n") })
    end
    ra.commands["rust-analyzer.debugSingle"]({ arguments = { {
      label = "test t",
      kind = "cargo",
      args = {
        cargoArgs = { "test", "--package", "fx" },
        executableArgs = { "t", "--exact" },
        cwd = "/w",
        environment = {},
      },
    } } })
  ]])
  eq(child.lua_get("built"), {
    cmd = {
      "cargo",
      "test",
      "--no-run",
      "--message-format=json",
      "--package",
      "fx",
    },
    cwd = "/w",
  })
  child.lua("vim.wait(1000, function() return started end)")
  eq(
    child.lua_get("started"),
    { program = "/w/target/fx-1", args = { "t", "--exact" }, cwd = "/w" }
  )
end

T["<leader>L reruns the last lens and notifies before any"] = function()
  child.lua([[
    vim.notify = function(m) notified = m end
    calls = 0
    vim.fn.jobstart = function() calls = calls + 1 end
  ]])
  child.type_keys("\\L")
  eq(child.lua_get("notified"), "No code lens has run yet")
  child.lua([[
    ra.commands["rust-analyzer.runSingle"]({ arguments = { {
      args = { cargoArgs = { "run" }, cwd = "/w" },
    } } })
  ]])
  child.cmd("wincmd j")
  child.type_keys("\\L")
  eq(child.lua_get("calls"), 2)
end

T["debugSingle reports compiler errors from JSON stdout"] = function()
  child.lua([[
    package.loaded.debugger = { start = function() started = true end }
    vim.notify = function(m, l) notified = { m, l } end
    vim.system = function(_, _, on_exit)
      on_exit({ code = 101, stderr = "error: could not compile", stdout =
        table.concat({
          vim.json.encode({ reason = "compiler-message",
            message = { level = "warning", rendered = "warning: w\n" } }),
          vim.json.encode({ reason = "compiler-message",
            message = { level = "error", rendered = "error[E0308]: x\n" } }),
          '{"reason":"build-finished","success":false}',
        }, "\n") })
    end
    ra.commands["rust-analyzer.debugSingle"]({ arguments = { {
      label = "run fx",
      args = { cargoArgs = { "run" }, cwd = "/w" },
    } } })
  ]])
  child.lua("vim.wait(1000, function() return notified[2] end)")
  eq(child.lua_get("notified"), { "error[E0308]: x\n", vim.log.levels.ERROR })
  eq(child.lua_get("started"), vim.NIL)
end

return T
