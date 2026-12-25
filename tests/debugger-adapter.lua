-- Fake DAP adapter for tests/debugger.lua, run with nvim -l. Writes some
-- frames split across writes and some coalesced into one write.
local source = assert(vim.env.DBG_FAKE_SOURCE, "DBG_FAKE_SOURCE unset")
local seq, bp_line = 0, 1

local function frame(msg)
  seq = seq + 1
  msg.seq = seq
  local body = vim.json.encode(msg)
  return ("Content-Length: %d\r\n\r\n%s"):format(#body, body)
end

local function send(...)
  io.write(...)
  io.flush()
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
  local line = io.read("*l")
  while line and line ~= "\r" do
    len = tonumber(line:match("Content%-Length:%s*(%d+)")) or len
    line = io.read("*l")
  end
  if not len then
    os.exit(0)
  end
  local req = vim.json.decode(io.read(len))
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
