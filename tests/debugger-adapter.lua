-- Fake DAP adapter for tests/debugger.lua, run with nvim -l. Writes some
-- frames split across writes and some coalesced into one write. With
-- `dap --client-addr host:port` it acts as dlv: dials back over TCP.
local source = assert(vim.env.DBG_FAKE_SOURCE, "DBG_FAKE_SOURCE unset")
local seq, bp_line, seen = 0, 1, {}
local function read_line()
  return io.read("*l")
end
local function read_bytes(n)
  return io.read(n)
end
local function write(data)
  io.write(data)
  io.flush()
end

local addr = _G.arg[1] == "dap" and _G.arg[2] == "--client-addr" and _G.arg[3]
if addr then
  io.write("dlv stdout\n")
  io.flush()
  local host, port = addr:match("^(.*):(%d+)$")
  local sock, buf, eof = vim.uv.new_tcp(), "", false
  sock:connect(host, tonumber(port), function(err)
    assert(not err, err)
    sock:read_start(function(_, data)
      buf, eof = buf .. (data or ""), not data
    end)
  end)
  local function take(n)
    vim.wait(60000, function()
      return eof or (n and #buf >= n) or (not n and buf:find("\n"))
    end, 5)
    n = n or buf:find("\n")
    if not n or #buf < n then
      return nil
    end
    local out = buf:sub(1, n)
    buf = buf:sub(n + 1)
    return out
  end
  read_line = function()
    local line = take()
    return line and line:sub(1, -2)
  end
  read_bytes = take
  write = function(data)
    sock:write(data)
    vim.wait(20)
  end
end

local function frame(msg)
  seq = seq + 1
  msg.seq = seq
  local body = vim.json.encode(msg)
  return ("Content-Length: %d\r\n\r\n%s"):format(#body, body)
end

local function send(...)
  write(table.concat({ ... }))
end

local function response(req, body)
  return frame({
    type = "response",
    request_seq = req.seq,
    command = req.command,
    success = true,
    body = body or vim.empty_dict(),
  })
end

local function event(name, body)
  return frame({ type = "event", event = name, body = body })
end

while true do
  local len
  local line = read_line()
  while line and line ~= "\r" do
    len = tonumber(line:match("Content%-Length:%s*(%d+)")) or len
    line = read_line()
  end
  if not len then
    os.exit(0)
  end
  local req = vim.json.decode(read_bytes(len))
  local a = req.arguments or {}
  seen[#seen + 1] = req.command
    .. (a.mode and ":" .. a.mode or "")
    .. (a.filters and ":" .. table.concat(a.filters, ":") or "")
  if req.command == "initialize" then
    local msg = response(req) .. event("initialized", vim.empty_dict())
    send(msg:sub(1, 10))
    vim.uv.sleep(30)
    send(msg:sub(11, 40))
    vim.uv.sleep(30)
    send(msg:sub(41))
  elseif req.command == "setBreakpoints" then
    bp_line = req.arguments.breakpoints[1].line
    send(response(req))
  elseif req.command == "configurationDone" then
    send(response(req), event("stopped", { threadId = 1 }))
  elseif req.command == "stackTrace" then
    send(
      event("output", { category = "stdout", output = "hello\n" }),
      response(req, {
        stackFrames = {
          { id = 9, name = "asm", line = 0 },
          { id = 1, name = "main", line = bp_line, source = { path = source } },
          { id = 2, name = "start", line = 3, source = { path = source } },
        },
      })
    )
  elseif req.command == "evaluate" and req.arguments.expression == "seen" then
    send(response(req, { result = table.concat(seen, ",") }))
  elseif req.command == "evaluate" and req.arguments.expression == "exit" then
    os.exit(0)
  elseif req.command == "evaluate" then
    send(
      event(
        "output",
        { category = "stdout", output = req.arguments.expression }
      ),
      response(req, { result = "frame " .. tostring(req.arguments.frameId) })
    )
  else
    send(response(req))
  end
end
