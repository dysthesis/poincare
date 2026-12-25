-- This module handles global LSP configurations, i.e. configs that apply to
-- any and all servers and languages. For language-specific behaviour, see
-- the server list in `lua/lang/init.lua` and the policies in `after/ftplugin/`.
local M = {}

-- Command handler for lenses carrying { uri, position, locations }.
function M.show_references(command, ctx)
  local locations = command.arguments[3] or {}
  local client = vim.lsp.get_client_by_id(ctx.client_id)
  local encoding = client and client.offset_encoding or "utf-16"
  if #locations == 0 then
    vim.notify("No references")
  elseif #locations == 1 then
    vim.lsp.util.show_document(locations[1], encoding, { focus = true })
  else
    vim.fn.setqflist({}, " ", {
      title = command.title,
      items = vim.lsp.util.locations_to_items(locations, encoding),
    })
    vim.cmd("botright copen")
  end
end

-- Wraps a client-side lens command so <leader>L reruns its last call.
local last
function M.rerunnable(handler)
  return function(command, ctx)
    last = function()
      handler(command, ctx)
    end
    last()
  end
end

vim.keymap.set("n", "<leader>L", function()
  if not last then
    return vim.notify("No code lens has run yet")
  end
  last()
end, { desc = "Rerun last code lens" })

vim.api.nvim_create_autocmd("LspAttach", {
  group = vim.api.nvim_create_augroup("lsp_attach", { clear = true }),
  desc = "LSP actions",
  callback = function(event)
    local bufnr = event.buf
    local client = assert(vim.lsp.get_client_by_id(event.data.client_id))
    vim.lsp.inlay_hint.enable(true, { bufnr = bufnr })
    vim.bo[bufnr].omnifunc = "v:lua.MiniCompletion.completefunc_lsp"

    local map = vim.keymap.set
    local opts = { buffer = bufnr }

    -- Pressing "K" while hovering over a symbol opens the hover menu for that
    -- symbol.
    map("n", "K", vim.lsp.buf.hover, opts)

    map("n", "gd", vim.lsp.buf.definition, opts)
    map(
      { "n", "x" },
      "gq",
      "<cmd>lua vim.lsp.buf.format({async = true})<cr>",
      opts
    )
    map("n", "<leader>cd", vim.lsp.buf.declaration, opts)
    map("n", "<leader>ci", vim.lsp.buf.implementation, opts)
    map("n", "<leader>ct", vim.lsp.buf.type_definition, opts)
    map("n", "<leader>cR", vim.lsp.buf.references, opts)
    map("n", "<leader>ca", vim.lsp.buf.code_action, opts)
    map("n", "<leader>cr", vim.lsp.buf.rename, opts)

    -- Toggle inlay hints such as rust-analyzer's implicit `drop(...)` markers.
    map("n", "<leader>ch", function()
      vim.lsp.inlay_hint.enable(
        not vim.lsp.inlay_hint.is_enabled({ bufnr = bufnr }),
        { bufnr = bufnr }
      )
    end, { buffer = bufnr, desc = "Toggle inlay hints" })

    if client:supports_method("textDocument/codeLens") then
      vim.lsp.codelens.enable(true, { bufnr = bufnr })
      map("n", "<leader>l", vim.lsp.codelens.run, {
        buffer = bufnr,
        desc = "Run code lens",
      })
    end
  end,
})

return M
