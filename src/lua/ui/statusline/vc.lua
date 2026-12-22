local M = {}
local literal = require("ui.statusline.text")

-- Ordered: an enclosing .jj anywhere up the tree wins over a nearer .git.
local backends = {
  {
    marker = ".jj",

    command = function(root)
      return {
        "jj",
        "--repository",
        root,
        "--no-pager",
        "log",
        "--no-graph",
        "-r",
        "@",
        "-T",
        table.concat({
          "try(bookmarks.first().name(), change_id.shortest(8))",
          ' ++ "\\t" ++ ',
          'if(empty, "clean", "dirty")',
          ' ++ "\\n"',
        }),
      }
    end,

    parse = function(output)
      local label, status = output:match("^([^\t]+)\t([^\n]+)")

      if not label then
        return nil
      end

      return {
        label = label,
        dirty = status == "dirty",
      }
    end,
  },

  {
    marker = ".git",

    command = function(root)
      return {
        "git",
        "-C",
        root,
        "status",
        "--porcelain=v2",
        "--branch",
      }
    end,

    parse = function(output)
      local branch
      local oid
      local dirty = false

      for line in output:gmatch("[^\n]+") do
        if vim.startswith(line, "# branch.head ") then
          branch = line:sub(#"# branch.head " + 1)
        elseif vim.startswith(line, "# branch.oid ") then
          oid = line:sub(#"# branch.oid " + 1)
        elseif not vim.startswith(line, "#") then
          dirty = true
        end
      end

      if branch == "(detached)" then
        branch = oid and oid ~= "(initial)" and oid:sub(1, 7) or "HEAD"
      end

      if not branch then
        return nil
      end

      return {
        label = branch,
        dirty = dirty,
      }
    end,
  },
}

-- Per repository: { backend, root, pending, stale, status }, where status is
-- nil before the first query and false when the last query gave no status.
local repos = {}
-- Per buffer: its repository record, or false outside any repository.
local buffer_repos = {}

local function redraw()
  vim.schedule(vim.cmd.redrawstatus)
end

local function repo_of(buf)
  if buffer_repos[buf] == nil then
    buffer_repos[buf] = false

    for _, backend in ipairs(backends) do
      local root = vim.fs.root(buf, backend.marker)

      if root then
        local key = backend.marker .. ":" .. root
        repos[key] = repos[key] or { backend = backend, root = root }
        buffer_repos[buf] = repos[key]
        break
      end
    end
  end

  return buffer_repos[buf] or nil
end

local function query(repo)
  if repo.pending then
    repo.stale = true
    return
  end

  repo.pending = true
  repo.stale = false

  local started = pcall(
    vim.system,
    repo.backend.command(repo.root),
    { text = true },
    function(result)
      vim.schedule(function()
        repo.pending = false
        if repo.stale then
          query(repo)
          return
        end

        repo.status = result.code == 0
            and repo.backend.parse(result.stdout or "")
          or false
        redraw()
      end)
    end
  )
  if not started then
    repo.pending = false
    repo.status = false
    redraw()
  end
end

function M.refresh(buf)
  buf = buf or vim.api.nvim_get_current_buf()

  buffer_repos[buf] = nil

  local repo = repo_of(buf)

  if repo then
    query(repo)
  end
end

function M.component()
  local repo = repo_of(vim.api.nvim_get_current_buf())

  if not repo then
    return ""
  end

  if repo.status == nil and not repo.pending then
    query(repo)
  end

  local status = repo.status
  if not status then
    return ""
  end

  local result = {
    "%#StatusLineVcIcon#",
    " ",
    "%#StatusLineVc#",
    " ",
    literal(status.label),
  }

  if status.dirty then
    result[#result + 1] = "%#StatusLineVcDirty#"
    result[#result + 1] = " ±"
  end

  return table.concat(result)
end

local group = vim.api.nvim_create_augroup("statusline_vc", {
  clear = true,
})

vim.api.nvim_create_autocmd({
  "BufEnter",
  "BufWritePost",
  "FocusGained",
  "BufFilePost",
  "DirChanged",
}, {
  group = group,
  callback = function(event)
    M.refresh(event.buf)
  end,
})

return M
