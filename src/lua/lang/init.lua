local M = {}

local function available(name)
  local config = vim.lsp.config[name]

  if not config then
    return false
  end

  local cmd = config.cmd

  if type(cmd) == "function" then
    return true
  end

  if type(cmd) ~= "table" or type(cmd[1]) ~= "string" then
    return false
  end

  return vim.fn.executable(cmd[1]) == 1
end

function M.setup()
  local diagnostic_text = {
    spacing = 2,
    source = "if_many",
    virt_text_pos = "eol",
  }

  vim.diagnostic.config({
    virtual_text = diagnostic_text,
  })

  local diagnostics_active = true
  vim.keymap.set("n", "<leader>D", function()
    diagnostics_active = not diagnostics_active
    if diagnostics_active then
      vim.diagnostic.show()
    else
      vim.diagnostic.hide()
    end
  end)

  require("lang.formatters").setup()
  require("lang.linters").setup()
  require("lang.fold").setup()
  require("lz.n").load(require("lang.plugins"))

  local fallback = require("lib.fallback")
  for _, spec in ipairs({
    "lua-language-server",
    "rust_analyzer",
    "gopls",
    "vale_ls",
    { "nil", "nixd" },
    "fish_lsp",
    "sqls",
    "tinymist",
  }) do
    local name = fallback.first(spec, available)
    if name then
      vim.lsp.enable(name)
    end
  end
end

return M
