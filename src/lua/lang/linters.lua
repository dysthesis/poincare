local M = {}

-- Checked per run, not in use(): linter definitions (and so their
-- executables) live in nvim-lint, which loads lazily after FileType.
local function available(linter)
  local cmd = linter.cmd

  if type(cmd) == "function" then
    cmd = cmd()
  end

  return type(cmd) == "string" and vim.fn.executable(cmd) == 1
end

-- FileType and lazy-load read replay can describe the same buffer activation.
local pending = {}

local function request(bufnr)
  if pending[bufnr] then
    return
  end

  pending[bufnr] = true
  vim.schedule(function()
    pending[bufnr] = nil
    -- The linters selected when the run starts, not when it was requested.
    local names = vim.api.nvim_buf_is_loaded(bufnr)
      and vim.b[bufnr].lang_linters
    if not names then
      return
    end

    vim.api.nvim_buf_call(bufnr, function()
      require("lint").try_lint(names, {
        filter = available,
        ignore_errors = true,
      })
    end)
  end)
end

local registered = false

function M.setup()
  if registered then
    return
  end

  require("lz.n").load({
    "nvim-lint",

    event = {
      "BufReadPost",
      "BufWritePost",
    },
    after = function()
      vim.api.nvim_create_autocmd({
        "BufReadPost",
        "BufWritePost",
        "FileType",
      }, {
        group = vim.api.nvim_create_augroup("lang_linters", {
          clear = true,
        }),

        callback = function(event)
          if vim.bo[event.buf].filetype ~= "" then
            request(event.buf)
          end
        end,
      })

      -- The lazy-load event may already be in progress. If filetype detection
      -- has not run yet, the FileType autocmd above handles this first buffer.
      local current = vim.api.nvim_get_current_buf()
      if vim.bo[current].filetype ~= "" then
        request(current)
      end
    end,
  })
  registered = true
end

---@param spec string|string[]
function M.use(spec)
  local ftplugin = require("lib.ftplugin")
  local names = ftplugin.list(spec, "linters")

  for _, name in ipairs(names) do
    assert(type(name) == "string", "linter must be a name")
  end

  ftplugin.set("lang_linters", names)
end

return M
