---One formatter executable name, or an ordered list of fallbacks. A fallback is
---an executable name or a complete argv list starting with the executable;
---a `$FILENAME` argument is replaced just before execution.
---@alias FormatterSpec string|(string|string[])[]

local M = {}

local TIMEOUT_MS = 1000
local formats_in_progress = {}

local function warn(message)
  vim.notify(message, vim.log.levels.WARN)
end

local function buffer_is_eligible(bufnr)
  if
    not vim.api.nvim_buf_is_valid(bufnr)
    or not vim.api.nvim_buf_is_loaded(bufnr)
  then
    return false
  end

  local bo = vim.bo[bufnr]

  return bo.buftype == "" and bo.modifiable and not bo.binary
end

---Run the formatter and block the save until it exits or times out.
---`vim.wait` keeps processing events meanwhile, so callers must re-check the
---buffer afterwards. `SystemObj:wait()` is not used: it processes only fast
---events and allows a hung formatter 2s after SIGTERM before SIGKILL.
---@return string? output
---@return string? reason
local function run(argv, cwd, input)
  local result
  local started, process = pcall(vim.system, argv, {
    cwd = cwd,
    stdin = input,
  }, function(completed)
    result = completed
  end)
  local reason, detail

  if not started then
    reason, detail = "could not start", process
  else
    local exited, status = vim.wait(TIMEOUT_MS, function()
      return result ~= nil
    end)

    if not exited then
      process:kill(9)
      return nil, status == -2 and "interrupted" or "timed out"
    elseif result.signal ~= 0 then
      reason = ("terminated by signal %d"):format(result.signal)
      detail = result.stderr
    elseif result.code ~= 0 then
      reason, detail = ("exit %d"):format(result.code), result.stderr
    elseif (result.stdout or ""):find("\0", 1, true) then
      return nil, "returned a NUL byte"
    else
      return result.stdout or ""
    end
  end

  local line = detail and detail:match("%S[^\r\n]*")

  return nil, line and ("%s: %s"):format(reason, line:sub(1, 160)) or reason
end

local function format_buffer(bufnr)
  if not buffer_is_eligible(bufnr) then
    return
  end

  local argv = vim.b[bufnr].lang_formatter

  if not argv then
    return
  end

  local changedtick = vim.api.nvim_buf_get_changedtick(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  local filetype = vim.bo[bufnr].filetype
  local cwd = name == "" and vim.fn.getcwd() or vim.fs.dirname(name)
  local filename = name ~= "" and name
    or ("%s/unnamed.%s"):format(cwd, filetype)
  local executable = argv[1]

  for i, arg in ipairs(argv) do
    if arg == "$FILENAME" then
      argv[i] = filename
    end
  end

  -- Buffer lines do not encode a terminal newline. Give formatters exactly one;
  -- 'endofline' remains buffer metadata and is therefore left unchanged.
  local input = table.concat(
    vim.api.nvim_buf_get_lines(bufnr, 0, -1, false),
    "\n"
  ) .. "\n"
  local output, reason = run(argv, cwd, input)

  if output and output:match("^%s*$") and not input:match("^%s*$") then
    output, reason = nil, "returned only whitespace for non-whitespace input"
  end

  if not output then
    warn(("formatter %q failed: %s"):format(executable, reason))
    return
  end

  if
    not buffer_is_eligible(bufnr)
    or vim.api.nvim_buf_get_changedtick(bufnr) ~= changedtick
    or vim.api.nvim_buf_get_name(bufnr) ~= name
    or vim.bo[bufnr].filetype ~= filetype
  then
    warn(
      "formatter orchestration: buffer changed while formatting; discarded output"
    )
    return
  end

  local new_lines = vim.split(output, "\r?\n")

  -- A terminal newline produces one sentinel empty item. Remove exactly that
  -- item; preceding empty items represent real trailing buffer lines.
  if #new_lines > 1 and new_lines[#new_lines] == "" then
    new_lines[#new_lines] = nil
  end

  -- Both sides are terminated, so the diff sees whole lines.
  local hunks = vim.text.diff(input, table.concat(new_lines, "\n") .. "\n", {
    result_type = "indices",
    algorithm = "histogram",
  }) --[[@as integer[][] ]]

  -- Work bottom-up so mutations do not shift the coordinates of earlier hunks.
  -- Run :undojoin in the target buffer's undo context, even when it is not
  -- current.
  vim.api.nvim_buf_call(bufnr, function()
    for i = #hunks, 1, -1 do
      local old_line, old_count, new_line, new_count = unpack(hunks[i])

      -- Diff lines are one-based. For an insertion, old_line names the
      -- preceding line, which is already the zero-based insertion row.
      local start_row = old_line - (old_count > 0 and 1 or 0)

      if i < #hunks then
        -- The first mutation starts an undo entry; subsequent hunks join it.
        vim.cmd.undojoin()
      end

      vim.api.nvim_buf_set_lines(
        bufnr,
        start_row,
        start_row + old_count,
        false,
        vim.list_slice(new_lines, new_line, new_line + new_count - 1)
      )
    end
  end)
end

function M.setup()
  local group = vim.api.nvim_create_augroup("lang_formatters", { clear = true })

  vim.api.nvim_create_autocmd("BufWritePre", {
    group = group,
    callback = function(event)
      -- Events processed while a formatter runs can write the same buffer again.
      if formats_in_progress[event.buf] then
        return
      end

      formats_in_progress[event.buf] = true
      -- A formatting bug must not block the save: report it and let it proceed.
      local ok, err = pcall(format_buffer, event.buf)
      formats_in_progress[event.buf] = nil

      if not ok then
        warn("formatter orchestration: unexpected error: " .. tostring(err))
      end
    end,
  })
end

---Select the first executable formatter for the current buffer. Every entry is
---validated, including fallbacks after the selected one.
---@param spec FormatterSpec
function M.use(spec)
  local selected

  for _, entry in ipairs(require("lib.ftplugin").list(spec, "formatters")) do
    local argv = type(entry) == "string" and { entry } or entry

    assert(
      type(argv) == "table" and vim.islist(argv),
      "formatter must be a string or argv list"
    )
    assert(type(argv[1]) == "string", "formatter argv must start with a name")

    for _, arg in ipairs(argv) do
      assert(type(arg) == "string", "formatter argv must contain only strings")
    end

    if not selected and vim.fn.executable(argv[1]) == 1 then
      selected = argv
    end
  end

  -- The buffer variable stores a copy, so the caller's spec is never mutated.
  require("lib.ftplugin").set("lang_formatter", selected)
end

return M
