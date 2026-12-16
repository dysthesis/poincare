-- lean.nvim (pinned to main, which has no `setup()`) reads `vim.g.lean_config`
-- and enables its own `leanls` server, so this spec sets no `lsp`. `lean` and
-- `lake` come from the project's development environment. As with other
-- servers, `leanls` is enabled only when that toolchain is on PATH.
return {
  setup = function()
    require("lz.n").load({
      "lean-nvim",
      ft = "lean",
      before = function()
        vim.g.lean_config = {
          mappings = true,
          lsp = { enable = vim.fn.executable("lean") == 1 },
        }
      end,
    })
  end,
}
