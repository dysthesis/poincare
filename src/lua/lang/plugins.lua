-- Lazy-load specs for language plugins. Loaded once by `lang.setup()`.
return {
  {
    "ferris-nvim",
    ft = "rust",
    after = function()
      require("ferris").setup()
    end,
  },
  {
    "vim-dadbod",
    commands = "DB",
  },
  -- lean.nvim (pinned to main, which has no `setup()`) reads `vim.g.lean_config`
  -- and enables its own `leanls` server, so the LSP list has no Lean entry.
  -- `lean` and `lake` come from the project's development environment. As with
  -- other servers, `leanls` is enabled only when that toolchain is on PATH.
  {
    "lean-nvim",
    ft = "lean",
    before = function()
      vim.g.lean_config = {
        mappings = true,
        lsp = { enable = vim.fn.executable("lean") == 1 },
      }
    end,
  },
}
