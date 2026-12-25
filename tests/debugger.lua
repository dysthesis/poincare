local MiniTest = require("mini.test")
local root = vim.fs.dirname(
  vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p"))
)
local child = MiniTest.new_child_neovim()
local eq = MiniTest.expect.equality
local dir, source

local function wait(expr)
  child.lua(
    "assert(vim.wait(5000, function() return " .. expr .. " end, 10), ...)",
    { "timeout: " .. expr }
  )
end

local T = MiniTest.new_set({
  hooks = {
    pre_once = function()
      -- debugger.lua spawns codelldb from PATH: shadow it with the fake.
      dir = vim.fn.tempname()
      vim.fn.mkdir(dir, "p")
      source = dir .. "/main.c"
      vim.fn.writefile({ "int main(void) {", "  return 0;", "}" }, source)
      vim.fn.writefile({
        "#!/bin/sh",
        ("exec %s -l %s"):format(
          vim.fn.shellescape(vim.v.progpath),
          vim.fn.shellescape(root .. "/tests/debugger-adapter.lua")
        ),
      }, dir .. "/codelldb")
      vim.fn.setfperm(dir .. "/codelldb", "rwxr-xr-x")
      vim.fn.writefile({
        "#!/bin/sh",
        ('exec %s -l %s "$@"'):format(
          vim.fn.shellescape(vim.v.progpath),
          vim.fn.shellescape(root .. "/tests/debugger-adapter.lua")
        ),
      }, dir .. "/dlv")
      vim.fn.setfperm(dir .. "/dlv", "rwxr-xr-x")
    end,
    pre_case = function()
      child.restart()
      child.lua("vim.opt.runtimepath:prepend(...)", { root .. "/src" })
      child.lua(
        "vim.env.PATH = ... .. ':' .. vim.env.PATH; vim.env.DBG_FAKE_SOURCE = select(2, ...)",
        { dir, source }
      )
      child.lua("dbg = require('debugger')")
      child.cmd("edit " .. vim.fn.fnameescape(source))
    end,
    post_once = function()
      child.stop()
      vim.fn.delete(dir, "rf")
    end,
  },
})

local function signs()
  return child.lua_get([[vim.tbl_map(function(m)
    return m[2] + 1
  end, vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true }))]])
end

T["toggle_breakpoint adds and removes a sign without a session"] = function()
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.lua("dbg.toggle_breakpoint()")
  eq(signs(), { 2 })
  child.lua("dbg.toggle_breakpoint()")
  eq(signs(), {})
  eq(child.lua_get("dbg.session()"), vim.NIL)
end

T["split and coalesced frames reach the breakpoint stop"] = function()
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.lua("dbg.toggle_breakpoint()")
  child.lua("dbg.start({ program = 'prog' })")
  wait("dbg.session() and dbg.session().frame ~= nil")
  eq(child.lua_get("dbg.session().state"), "stopped")
  eq(child.lua_get("dbg.session().frame"), { id = 1, path = source, line = 2 })
  eq(child.api.nvim_buf_get_name(0), source)
  eq(child.api.nvim_win_get_cursor(0), { 2, 0 })
end

T["frame moves follow source frames and evaluate uses the frame"] = function()
  child.lua("dbg.start({ program = 'prog' })")
  wait("dbg.session() and dbg.session().frame ~= nil")
  child.lua("dbg.frame_up()")
  eq(child.lua_get("dbg.session().frame.id"), 2)
  eq(child.api.nvim_win_get_cursor(0), { 3, 0 })
  child.lua("dbg.frame_up()")
  eq(child.lua_get("dbg.session().frame.id"), 2)
  child.api.nvim_win_set_cursor(0, { 2, 2 })
  child.lua("dbg.evaluate()")
  local console = child.fn.bufnr("debugger://console")
  wait(
    "vim.tbl_contains(vim.fn.getbufline("
      .. console
      .. ", 1, '$'), 'return = frame 2')"
  )
  child.lua("dbg.frame_down()")
  eq(child.lua_get("dbg.session().frame.id"), 1)
  eq(child.api.nvim_win_get_cursor(0), { 1, 0 })
end

T["closed console stays closed when output arrives"] = function()
  child.lua("dbg.start({ program = 'prog' })")
  wait("dbg.session() and dbg.session().frame ~= nil")
  local console = child.fn.bufnr("debugger://console")
  eq(child.fn.bufwinid(console) ~= -1, true)
  child.lua("vim.api.nvim_win_close(vim.fn.bufwinid(...), true)", { console })
  child.lua("dbg.session().request('evaluate', { expression = 'later' })")
  wait("vim.fn.getbufline(" .. console .. ", 1, '$')[2] == 'later'")
  eq(child.fn.bufwinid(console), -1)
end

T["adapter exit ends the session and fails pending requests"] = function()
  child.lua("dbg.start({ program = 'prog' })")
  wait("dbg.session() and dbg.session().frame ~= nil")
  child.lua([[dbg.session().request('evaluate', { expression = 'exit' },
    function(err) _G.err = err end)]])
  wait("dbg.session() == nil and _G.err ~= nil")
  eq(child.lua_get("_G.err"), "session closed")
  wait("#vim.api.nvim_get_proc_children(vim.fn.getpid()) == 0")
end

T["unreadable frame path does not replace the buffer"] = function()
  local gone = dir .. "/gone.c"
  child.lua("vim.env.DBG_FAKE_SOURCE = ...", { gone })
  child.lua("dbg.start({ program = 'prog' })")
  wait("dbg.session() and dbg.session().frame ~= nil")
  eq(child.lua_get("dbg.session().frame.path"), gone)
  eq(child.api.nvim_buf_get_name(0), source)
  eq(child.fn.bufexists(gone), 0)
end

local function seen()
  child.lua([[dbg.session().request('evaluate', { expression = 'seen' },
    function(_, body) _G.seen = body.result end)]])
  wait("_G.seen ~= nil")
  return child.lua_get("_G.seen")
end

T["codelldb gets the rust_panic filter and no launch mode"] = function()
  child.lua("dbg.start({ program = 'prog' })")
  wait("dbg.session() and dbg.session().frame ~= nil")
  local got = seen()
  eq(got:find("setExceptionBreakpoints:rust_panic", 1, true) ~= nil, true)
  eq(got:find("launch,", 1, true) ~= nil, true)
  eq(child.lua_get("dbg.last.adapter"), "codelldb")
end

T["b:debugger_adapter dlv talks DAP over TCP and reruns"] = function()
  child.api.nvim_win_set_cursor(0, { 2, 0 })
  child.lua("dbg.toggle_breakpoint()")
  child.lua("vim.b.debugger_adapter = 'dlv'")
  child.lua("dbg.start({ program = 'prog' })")
  wait("dbg.session() and dbg.session().frame ~= nil")
  eq(child.lua_get("dbg.session().frame"), { id = 1, path = source, line = 2 })
  local got = seen()
  eq(got:find("launch:exec", 1, true) ~= nil, true)
  eq(got:find("setExceptionBreakpoints", 1, true), nil)
  -- dlv's own stdout reaches the console.
  local console = child.fn.bufnr("debugger://console")
  wait(
    "vim.tbl_contains(vim.fn.getbufline("
      .. console
      .. ", 1, '$'), 'dlv stdout')"
  )

  child.lua("dbg.terminate()")
  wait("dbg.session() == nil")
  wait("#vim.api.nvim_get_proc_children(vim.fn.getpid()) == 0")
  -- Rerun from another buffer keeps the remembered adapter.
  child.cmd("enew")
  child.lua("_G.seen = nil; dbg.start_or_continue()")
  wait("dbg.session() and dbg.session().frame ~= nil")
  eq(child.lua_get("dbg.session().adapter"), "dlv")
  eq(seen():find("launch:exec", 1, true) ~= nil, true)
end

T["dlv session closes listener and socket on adapter exit"] = function()
  child.lua("vim.b.debugger_adapter = 'dlv'")
  child.lua("dbg.start({ program = 'prog' })")
  wait("dbg.session() and dbg.session().frame ~= nil")
  child.lua("_G.sess = dbg.session()")
  child.lua("dbg.session().request('evaluate', { expression = 'exit' })")
  wait("dbg.session() == nil")
  eq(child.lua_get("_G.sess.server:is_closing()"), true)
  eq(child.lua_get("_G.sess.sock:is_closing()"), true)
end

return T
