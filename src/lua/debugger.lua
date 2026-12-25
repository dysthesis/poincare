-- Minimal DAP client for codelldb (or any stdio adapter) and dlv (TCP).
-- b:debugger_adapter picks the adapter; see after/ftplugin.
local M = {}

local ns = vim.api.nvim_create_namespace("debugger")
local pc_ns = vim.api.nvim_create_namespace("debugger_pc")

local s -- current session, nil when idle
local console -- console buffer
local append

local function warn(msg)
  vim.notify("debugger: " .. msg, vim.log.levels.WARN)
end

-- Bottom split, focus stays put. Prompt input goes to the adapter's repl:
-- codelldb runs lldb commands there (bt, frame variable, p expr).
local function console_buf()
  if console and vim.api.nvim_buf_is_valid(console) then
    return console
  end
  console = vim.api.nvim_create_buf(true, true)
  vim.api.nvim_buf_set_name(console, "debugger://console")
  vim.bo[console].buftype = "prompt"
  vim.fn.prompt_setprompt(console, "> ")
  vim.fn.prompt_setcallback(console, function(line)
    if s and line ~= "" then
      s.request("evaluate", {
        expression = line,
        context = "repl",
        frameId = s.frame and s.frame.id,
      }, function(err, body)
        if not err and (body.result or "") ~= "" then
          append(body.result)
        end
      end)
    end
  end)
  return console
end

-- Only start opens the window; output appends to a closed console quietly.
local function open_console()
  local buf = console_buf()
  if vim.fn.bufwinid(buf) == -1 then
    local win = vim.api.nvim_get_current_win()
    vim.cmd("botright 10split")
    vim.api.nvim_win_set_buf(0, buf)
    vim.api.nvim_set_current_win(win)
  end
end

function append(text)
  local buf = console_buf()
  local lines = vim.split(text:gsub("\r", ""):gsub("\n$", ""), "\n")
  vim.fn.appendbufline(
    buf,
    math.max(vim.api.nvim_buf_line_count(buf) - 1, 0),
    lines
  )
  local win = vim.fn.bufwinid(buf)
  if win ~= -1 and win ~= vim.api.nvim_get_current_win() then
    vim.api.nvim_win_set_cursor(win, { vim.api.nvim_buf_line_count(buf), 0 })
  end
end

local function breakpoints(buf)
  local lines = {}
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, ns, 0, -1, {})) do
    lines[#lines + 1] = { line = m[2] + 1 }
  end
  return lines
end

local function sync(buf)
  if s and s.ready then
    s.request("setBreakpoints", {
      source = { path = vim.api.nvim_buf_get_name(buf) },
      breakpoints = breakpoints(buf),
    })
  end
end

local function show(frame)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    vim.api.nvim_buf_clear_namespace(b, pc_ns, 0, -1)
  end
  if not frame then
    return
  end
  if vim.fn.filereadable(frame.path) ~= 1 then
    return warn("cannot read " .. frame.path)
  end
  if vim.api.nvim_get_current_buf() == console then
    vim.cmd.wincmd("p")
  end
  vim.cmd("normal! m'")
  vim.cmd.edit(vim.fn.fnameescape(frame.path))
  vim.api.nvim_win_set_cursor(0, { frame.line, 0 })
  vim.api.nvim_buf_set_extmark(0, pc_ns, frame.line - 1, 0, {
    sign_text = "=>",
    sign_hl_group = "DiagnosticInfo",
    line_hl_group = "CursorLine",
  })
end

local function close()
  if not s then
    return
  end
  local sess = s
  s = nil
  show(nil)
  if not sess.proc:is_closing() then
    sess.proc:kill("sigterm")
  end
  for _, h in pairs({ sess.server, sess.sock }) do
    if not h:is_closing() then
      h:close()
    end
  end
  for _, cb in pairs(sess.callbacks) do
    cb("session closed", {})
  end
end

local handlers = {}

function handlers.initialized()
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(b) and #breakpoints(b) > 0 then
      sync(b)
    end
  end
  -- Without this filter codelldb lets a Rust panic exit the program.
  if s.adapter == "codelldb" then
    s.request("setExceptionBreakpoints", { filters = { "rust_panic" } })
  end
  s.request("configurationDone")
end

-- Panics and library code stop in frames without source: show the first
-- frame that has one. frame_up/frame_down walk the rest.
function handlers.stopped(body)
  s.thread = body.threadId or s.thread
  local sess = s
  sess.state, sess.frame, sess.frames, sess.index = "stopped", nil, {}, 1
  sess.request(
    "stackTrace",
    { threadId = sess.thread, levels = 20 },
    function(err, res)
      if err then
        return
      end
      for _, f in ipairs(res.stackFrames or {}) do
        if f.source and f.source.path then
          local frame = { id = f.id, path = f.source.path, line = f.line }
          table.insert(sess.frames, frame)
        end
      end
      sess.frame = sess.frames[1]
      show(sess.frame)
    end
  )
end

function handlers.continued()
  s.state = "running"
  show(nil)
end

function handlers.output(body)
  if body.category ~= "telemetry" then
    append(body.output)
  end
end

function handlers.terminated()
  s.request("disconnect", { terminateDebuggee = true }, close)
end

local function dispatch(msg)
  if msg.type == "response" then
    local cb = s.callbacks[msg.request_seq]
    s.callbacks[msg.request_seq] = nil
    if not msg.success then
      warn(msg.command .. ": " .. tostring(msg.message))
    end
    if cb then
      cb(not msg.success and (msg.message or "failed") or nil, msg.body or {})
    end
  elseif msg.type == "event" and handlers[msg.event] then
    handlers[msg.event](msg.body or {})
  end
end

local function reader(sess)
  local buf = ""
  return function(_, data)
    if not data then
      return
    end
    buf = buf .. data
    while true do
      local h = buf:find("\r\n\r\n", 1, true)
      local len = h
        and tonumber(buf:sub(1, h):match("Content%-Length:%s*(%d+)"))
      if not len or #buf < h + 3 + len then
        return
      end
      local body = buf:sub(h + 4, h + 3 + len)
      buf = buf:sub(h + 4 + len)
      vim.schedule(function()
        if s == sess then
          dispatch(vim.json.decode(body, { luanil = { object = true } }))
        end
      end)
    end
  end
end

-- dlv dap has no stdio transport: listen first, let dlv dial back, queue
-- writes until then. Its own stdout carries the debuggee's output.
local function listen(sess)
  local server = vim.uv.new_tcp()
  server:bind("127.0.0.1", 0)
  server:listen(1, function(err)
    if err or sess.sock then
      return
    end
    sess.sock = vim.uv.new_tcp()
    server:accept(sess.sock)
    sess.sock:read_start(sess.read)
    sess.sock:write(sess.queue)
    sess.queue = nil
  end)
  sess.server, sess.queue = server, {}
  local addr = "127.0.0.1:" .. server:getsockname().port
  return { "dlv", "dap", "--client-addr", addr }
end

---@param config { program: string, cwd?: string, args?: string[],
---  adapter?: string }
function M.start(config)
  if s then
    return warn("session already running")
  end
  config = vim.tbl_extend("keep", config, {
    adapter = vim.b.debugger_adapter or "codelldb",
  })
  local dlv = config.adapter == "dlv"
  local sess =
    { seq = 0, callbacks = {}, state = "starting", adapter = config.adapter }
  sess.read = reader(sess)
  local cmd = dlv and listen(sess) or { config.adapter }
  local ok, proc = pcall(vim.system, cmd, {
    stdin = not dlv,
    stdout = dlv and function(_, data)
      if data then
        vim.schedule(function()
          append(data)
        end)
      end
    end or sess.read,
  }, function()
    vim.schedule(function()
      if s == sess then
        close()
      end
    end)
  end)
  if not ok then
    if sess.server then
      sess.server:close()
    end
    return warn(proc)
  end
  sess.proc = proc
  function sess.request(command, args, cb)
    if s ~= sess then
      return cb and cb("session closed", {})
    end
    sess.seq = sess.seq + 1
    sess.callbacks[sess.seq] = cb
    local body = vim.json.encode({
      seq = sess.seq,
      type = "request",
      command = command,
      arguments = args or vim.empty_dict(),
    })
    local data = ("Content-Length: %d\r\n\r\n%s"):format(#body, body)
    if sess.queue then
      table.insert(sess.queue, data)
    else
      (sess.sock or proc):write(data)
    end
  end
  s = sess
  M.last = config
  vim.api.nvim_buf_set_lines(console_buf(), 0, -1, false, {})
  open_console()
  sess.request("initialize", {
    clientID = "neovim",
    adapterID = config.adapter,
    pathFormat = "path",
    linesStartAt1 = true,
    columnsStartAt1 = true,
  }, function(err)
    if err then
      return close()
    end
    sess.ready = true
    sess.request("launch", {
      mode = dlv and "exec" or nil,
      program = vim.fs.abspath(config.program),
      cwd = config.cwd or vim.fn.getcwd(),
      args = config.args or {},
    })
  end)
end

function M.toggle_breakpoint()
  local buf = vim.api.nvim_get_current_buf()
  local row = vim.api.nvim_win_get_cursor(0)[1] - 1
  local marks = vim.api.nvim_buf_get_extmarks(
    buf,
    ns,
    { row, 0 },
    { row, -1 },
    {}
  )
  if #marks > 0 then
    vim.api.nvim_buf_del_extmark(buf, ns, marks[1][1])
  else
    vim.api.nvim_buf_set_extmark(
      buf,
      ns,
      row,
      0,
      { sign_text = "B", sign_hl_group = "DiagnosticError" }
    )
  end
  sync(buf)
end

local function step(command)
  return function()
    if s and s.state == "stopped" then
      s.state = "running"
      s.request(command, { threadId = s.thread })
    end
  end
end

M.continue = step("continue")
M.step_over = step("next")
M.step_into = step("stepIn")
M.step_out = step("stepOut")

-- Positive moves toward callers.
local function move(delta)
  return function()
    local f = s and s.state == "stopped" and s.frames[s.index + delta]
    if f then
      s.index, s.frame = s.index + delta, f
      show(f)
    end
  end
end

M.frame_up = move(1)
M.frame_down = move(-1)

-- <cexpr> under the cursor, or the visual selection.
function M.evaluate()
  if not (s and s.frame) then
    return
  end
  local expr = vim.fn.expand("<cexpr>")
  if vim.fn.mode():find("^[vV\22]") then
    local sel = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), {
      type = vim.fn.mode(),
    })
    expr = table.concat(sel, "\n")
    vim.api.nvim_feedkeys(vim.keycode("<Esc>"), "n", false)
  end
  s.request("evaluate", {
    expression = expr,
    context = "watch",
    frameId = s.frame.id,
  }, function(err, body)
    append(expr .. " = " .. (err or body.result or ""))
  end)
end

function M.terminate()
  if s then
    s.request("disconnect", { terminateDebuggee = true }, close)
  end
end

-- F5 and :Debug [program [args]]: with no program, continue or rerun the
-- last one.
function M.start_or_continue(fargs)
  if fargs and #fargs > 0 then
    local args = vim.list_slice(fargs, 2)
    M.start({ program = vim.fn.expand(fargs[1]), args = args })
  elseif s then
    M.continue()
  elseif M.last then
    M.start(M.last)
  else
    vim.api.nvim_input(":Debug ")
  end
end

function M.session()
  return s
end

return M
