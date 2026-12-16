---A complete formatter command. The first item is the executable name.
---`$FILENAME` is replaced just before execution.
---@alias FormatterArgv string[]

---A formatter executable name, or a complete argv command.
---@alias FormatterCommand string|FormatterArgv

---One formatter executable name, or an ordered list of fallbacks.
---@alias FormatterSpec string|FormatterCommand[]

local FILENAME_PLACEHOLDER = "$FILENAME"
local DIAGNOSTIC_MAX_LENGTH = 160

local TIMEOUT_MS = 1000
local formatters_by_ft = {}
local formats_in_progress = {}

local group = vim.api.nvim_create_augroup("lang_formatters", { clear = true })

local function notify_formatter_failure(command, reason)
  vim.notify(
    ("formatter %q failed: %s"):format(command, reason),
    vim.log.levels.WARN
  )
end

local function notify_orchestration_warning(reason)
  vim.notify("formatter orchestration: " .. reason, vim.log.levels.WARN)
end

local function first_diagnostic(text)
  local line = text and text:match("%S[^\r\n]*")

  return line and line:sub(1, DIAGNOSTIC_MAX_LENGTH)
end

local function process_failure(reason, detail)
  local line = first_diagnostic(detail)

  return line and ("%s: %s"):format(reason, line) or reason
end

local function expand_formatter_command(argv, filename)
  local cmd = {}

  for i, arg in ipairs(argv) do
    cmd[i] = arg == FILENAME_PLACEHOLDER and filename or arg
  end

  return cmd
end

local function interpret_process_result(result)
  if result.signal ~= 0 then
    return nil,
      process_failure(
        ("terminated by signal %d"):format(result.signal),
        result.stderr
      )
  end

  if result.code ~= 0 then
    return nil, process_failure(("exit %d"):format(result.code), result.stderr)
  end

  local output = result.stdout or ""

  if output:find("\0", 1, true) then
    return nil, "returned a NUL byte"
  end

  return output
end

---Run the formatter and block the save until it exits or times out.
---`vim.wait` keeps processing events meanwhile, so callers must re-check the
---buffer afterwards. `SystemObj:wait()` is not used: it processes only fast
---events and allows a hung formatter 2s after SIGTERM before SIGKILL.
local function run_formatter(snapshot)
  local cmd = expand_formatter_command(snapshot.formatter, snapshot.filename)
  local result
  local started, process = pcall(vim.system, cmd, {
    cwd = snapshot.cwd,
    stdin = snapshot.formatter_input,
  }, function(completed)
    result = completed
  end)

  if not started then
    return nil, process_failure("could not start", process)
  end

  local exited, status = vim.wait(TIMEOUT_MS, function()
    return result ~= nil
  end)

  if not exited then
    process:kill(9)
    return nil, status == -2 and "interrupted" or "timed out"
  end

  return interpret_process_result(result)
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

local function buffer_lines_to_formatter_input(lines)
  -- Buffer lines do not encode a terminal newline. Give formatters exactly one;
  -- 'endofline' remains buffer metadata and is therefore left unchanged.
  return table.concat(lines, "\n") .. "\n"
end

local function formatter_output_to_buffer_lines(text)
  local lines = vim.split(text, "\r?\n")

  -- A terminal newline produces one sentinel empty item. Remove exactly that
  -- item; preceding empty items represent real trailing buffer lines.
  if #lines > 1 and lines[#lines] == "" then
    lines[#lines] = nil
  end

  return lines
end

local function capture_buffer_snapshot(bufnr)
  if not buffer_is_eligible(bufnr) then
    return
  end

  local bo = vim.bo[bufnr]
  local formatter = formatters_by_ft[bo.filetype]

  if not formatter then
    return
  end

  local name = vim.api.nvim_buf_get_name(bufnr)
  local cwd = name == "" and vim.fn.getcwd() or vim.fs.dirname(name)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)

  return {
    bufnr = bufnr,
    changedtick = vim.api.nvim_buf_get_changedtick(bufnr),
    name = name,
    filetype = bo.filetype,
    formatter = formatter,
    cwd = cwd,
    filename = name ~= "" and name
      or ("%s/unnamed.%s"):format(cwd, bo.filetype),
    lines = lines,
    formatter_input = buffer_lines_to_formatter_input(lines),
  }
end

local function buffer_matches_snapshot(snapshot)
  if not buffer_is_eligible(snapshot.bufnr) then
    return false
  end

  local bo = vim.bo[snapshot.bufnr]

  return vim.api.nvim_buf_get_changedtick(snapshot.bufnr)
      == snapshot.changedtick
    and vim.api.nvim_buf_get_name(snapshot.bufnr) == snapshot.name
    and bo.filetype == snapshot.filetype
end

local function would_erase_non_whitespace(input, output)
  return output:match("^%s*$") ~= nil and input:match("^%s*$") == nil
end

local function apply_formatted_lines(snapshot, new_lines)
  if vim.deep_equal(snapshot.lines, new_lines) then
    return
  end

  -- The snapshot already contains the terminated old side of the diff.
  local hunks = vim.text.diff(
    snapshot.formatter_input,
    buffer_lines_to_formatter_input(new_lines),
    {
      result_type = "indices",
      algorithm = "histogram",
    }
  )

  if hunks == nil then
    return
  end
  local bufnr = snapshot.bufnr

  -- Work bottom-up so mutations do not shift the coordinates of earlier hunks.
  -- Run :undojoin in the target buffer's undo context, even when it is not
  -- current.
  vim.api.nvim_buf_call(bufnr, function()
    for i = #hunks, 1, -1 do
      local old_line, old_count, new_line, new_count = unpack(hunks[i])

      -- Diff lines are one-based. For an insertion, old_line names the
      -- preceding line, which is already the zero-based insertion row.
      local start_row = old_line - (old_count > 0 and 1 or 0)
      local end_row = start_row + old_count
      local replacement = new_count == 0 and {}
        or vim.list_slice(new_lines, new_line, new_line + new_count - 1)

      if i < #hunks then
        -- The first mutation starts an undo entry; subsequent hunks join it.
        vim.cmd.undojoin()
      end

      vim.api.nvim_buf_set_lines(bufnr, start_row, end_row, false, replacement)
    end
  end)
end

local function format_buffer(bufnr)
  local snapshot = capture_buffer_snapshot(bufnr)

  if not snapshot then
    return
  end

  local output, reason = run_formatter(snapshot)

  if
    output and would_erase_non_whitespace(snapshot.formatter_input, output)
  then
    output, reason = nil, "returned only whitespace for non-whitespace input"
  end

  if not output then
    notify_formatter_failure(snapshot.formatter[1], reason)
    return
  end

  if not buffer_matches_snapshot(snapshot) then
    notify_orchestration_warning(
      "buffer changed while formatting; discarded output"
    )
    return
  end

  apply_formatted_lines(snapshot, formatter_output_to_buffer_lines(output))
end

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
      notify_orchestration_warning("unexpected error: " .. tostring(err))
    end
  end,
})

---@param entry FormatterCommand
---@return FormatterArgv
local function compile_entry(entry)
  local argv = {}

  if type(entry) == "string" then
    argv[1] = entry
  else
    assert(
      type(entry) == "table" and vim.islist(entry),
      "formatter must be a string or argv list"
    )
    assert(type(entry[1]) == "string", "formatter argv must start with a name")

    for _, arg in ipairs(entry) do
      assert(type(arg) == "string", "formatter argv must contain only strings")
      argv[#argv + 1] = arg
    end
  end

  return argv
end

---@param spec FormatterSpec
---@return FormatterArgv? selected
---@return string[] tried
local function compile(spec)
  if type(spec) == "string" then
    spec = { spec }
  else
    assert(
      type(spec) == "table" and vim.islist(spec),
      "formatters must be a string or list"
    )
  end

  local selected
  local tried = {}

  for _, entry in ipairs(spec) do
    local argv = compile_entry(entry)
    tried[#tried + 1] = argv[1]

    if not selected and vim.fn.executable(argv[1]) == 1 then
      selected = argv
    end
  end

  return selected, tried
end

local fallback = require("lib.fallback")

---Register ordered formatter fallbacks for a language.
---@param lang { filetypes: string[] }
---@param spec FormatterSpec
return function(lang, spec)
  assert(
    type(lang) == "table"
      and type(lang.filetypes) == "table"
      and vim.islist(lang.filetypes),
    "lang.filetypes must be a list"
  )

  for _, filetype in ipairs(lang.filetypes) do
    assert(type(filetype) == "string", "filetype must be a string")
  end

  local formatter, tried = compile(spec)

  -- if not formatter and #tried > 0 then
  --   fallback.warn("formatter", lang, tried)
  -- end

  for _, filetype in ipairs(lang.filetypes) do
    formatters_by_ft[filetype] = formatter
  end
end
