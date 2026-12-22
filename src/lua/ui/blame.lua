--- Current-line blame for the pinned Neovim 0.13 nightly.
--- Uses unsaved buffer contents and active-window, right-aligned virtual text.
--- Git-backed JJ workspaces show change IDs; plain Git shows commit IDs.
--- GitBlame styles the entire annotation; :GitBlame forces a refresh.
local M = {}

local ns = vim.api.nvim_create_namespace("git_blame")
-- The only blame that may still render, and the process it is waiting on.
local request, process

-- Everything that invalidates a blame: window, buffer, line, name and text.
local function snapshot()
  local buf = vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(buf)
  if path == "" or vim.bo[buf].buftype ~= "" then
    return
  end
  local win = vim.api.nvim_get_current_win()
  return {
    buf = buf,
    win = win,
    row = vim.api.nvim_win_get_cursor(win)[1],
    tick = vim.api.nvim_buf_get_changedtick(buf),
    path = path,
  }
end

local function is_current(current)
  return request ~= nil
    and current == request
    and vim.deep_equal(current, snapshot())
end

local function clear()
  local previous = request
  request = nil
  if process and not process:is_closing() then
    process:kill(15)
  end
  process = nil
  if previous and vim.api.nvim_buf_is_valid(previous.buf) then
    vim.api.nvim_buf_clear_namespace(previous.buf, ns, 0, -1)
  end
end

local function render(current, text)
  -- A buffer can be visible in several splits; only decorate this one.
  vim.api.nvim__ns_set(ns, { wins = { current.win } })
  vim.api.nvim_buf_set_extmark(current.buf, ns, current.row - 1, 0, {
    virt_text = { { text, "GitBlame" } },
    virt_text_pos = "eol_right_align",
    hl_mode = "combine",
    priority = 1,
  })
end

-- Starts the process of `current`, which must be current; `on_stdout` runs
-- only while it is still current and the process succeeded.
local function run(current, cmd, opts, on_stdout)
  opts.text = true
  local started, started_process = pcall(vim.system, cmd, opts, function(result)
    vim.schedule(function()
      if result.code == 0 and is_current(current) then
        on_stdout(result.stdout or "")
      end
    end)
  end)
  if started then
    process = started_process
  end
end

local function lookup(current, output)
  local hash = output:match("^(%x+) ")
  if not hash then
    return
  end
  if hash:match("^0+$") then
    render(current, "  Not committed yet")
    return
  end

  local author = output:match("\nauthor ([^\n]+)")
  local timestamp = tonumber(output:match("\nauthor%-time (%-?%d+)"))
  local summary = output:match("\nsummary ([^\n]*)")
  if not (author and timestamp and summary) then
    return
  end
  -- Commit metadata can contain tabs and other control characters.
  local function show(id)
    render(
      current,
      string.format(
        "  %s · %s · %s — %s",
        author:gsub("%c", " "),
        os.date("%Y-%m-%d", timestamp),
        id,
        (summary:gsub("%c", " "))
      )
    )
  end

  local root = vim.fs.root(current.buf, { { ".jj", ".git" } })
  if not root or vim.fn.isdirectory(root .. "/.jj") == 0 then
    show(hash:sub(1, 8))
    return
  end
  run(current, {
    "jj",
    "--ignore-working-copy",
    "--no-pager",
    "--color=never",
    "log",
    "--no-graph",
    "-r",
    hash,
    "-T",
    "change_id.shortest(8)",
  }, { cwd = root }, function(stdout)
    local id = vim.trim(stdout)
    if id ~= "" then
      show(id)
    end
  end)
end

function M.blame_line()
  clear()
  local current = snapshot()
  if not current then
    return
  end
  request = current
  local buf = current.buf

  -- Superseded timers fire harmlessly: is_current rejects them.
  vim.defer_fn(function()
    if not is_current(current) then
      return
    end
    local newline = vim.bo[buf].fileformat == "dos" and "\r\n" or "\n"
    local contents =
      table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), newline)
    -- An empty buffer and one blank line both join to ""; bytes tell apart.
    if contents == "" and vim.fn.wordcount().bytes == 0 then
      return
    end
    if vim.bo[buf].endofline then
      contents = contents .. newline
    end

    -- Blame the buffer snapshot, not the possibly older file on disk.
    run(
      current,
      {
        "git",
        "blame",
        "--porcelain",
        "--contents",
        "-",
        "-L",
        current.row .. ",+1",
        "--",
        vim.fs.basename(current.path),
      },
      { cwd = vim.fs.dirname(current.path), stdin = contents },
      function(stdout)
        lookup(current, stdout)
      end
    )
  end, 150)
end

local function highlights()
  vim.api.nvim_set_hl(0, "GitBlame", {
    default = true,
    fg = "#737373",
    ctermfg = 243,
  })
end

function M.setup()
  clear()
  highlights()
  local group = vim.api.nvim_create_augroup("GitBlame", {
    clear = true,
  })

  vim.api.nvim_create_autocmd({
    "CursorMoved",
    "CursorMovedI",
    "BufEnter",
    "WinEnter",
    "BufReadPost",
    "BufWritePost",
    "BufFilePost",
    "TextChanged",
    "TextChangedI",
    "TextChangedP",
    "FocusGained",
  }, {
    group = group,
    callback = function(args)
      if args.buf ~= vim.api.nvim_get_current_buf() then
        return
      end
      if
        (args.event == "CursorMoved" or args.event == "CursorMovedI")
        and is_current(request)
      then
        return
      end
      M.blame_line()
    end,
  })

  vim.api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = { "buftype", "endofline", "fileformat" },
    callback = M.blame_line,
  })

  vim.api.nvim_create_autocmd({
    "BufLeave",
    "WinLeave",
    "BufUnload",
    "BufWipeout",
  }, {
    group = group,
    callback = function(args)
      if request and request.buf == args.buf then
        clear()
      end
    end,
  })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = clear,
  })
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = highlights,
  })

  vim.api.nvim_create_user_command("GitBlame", M.blame_line, {
    desc = "Refresh Git blame for the current buffer line",
  })

  vim.schedule(M.blame_line)
end

return M
