local M = {}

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

  for _, name in ipairs({
    "lua-language-server",
    "rust_analyzer",
    "gopls",
    "vale_ls",
    "nil",
    "fish_lsp",
    "tinymist",
  }) do
    -- vim.lsp.enable accepts a missing server, then logs an error per buffer.
    -- rust_analyzer resolves its root and runs code lenses through cargo.
    if
      vim.fn.executable(vim.lsp.config[name].cmd[1]) == 1
      and (name ~= "rust_analyzer" or vim.fn.executable("cargo") == 1)
    then
      vim.lsp.enable(name)
    end
  end
end

return M
