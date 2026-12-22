-- Pair only where the closing half cannot be wrong; elsewhere the key inserts
-- as typed. Openers pair only before whitespace, line end, a closer or one of
-- `;:.,=` (VS Code's `autoCloseBefore`), so `(` typed before `foo` stays `(`.
-- Quotes also need a left neighbour that is not a word character or the same
-- quote, so a closing quote, `don't` and a third "`" stay literal.
local before = ".*[%s%)%]%}>;:,%.=]$"
local open = { neigh_pattern = "^[^\\]" .. before }
local function quote(q)
  return { neigh_pattern = "^[^%w\\" .. q .. "]" .. before }
end

-- Those checks read the line. Without an InsertCharPre autocmd, Neovim batches
-- typeahead (macros, fast input), so a mapping can see the line without the
-- characters typed just before it, and a replay would differ from live input.
vim.api.nvim_create_autocmd("InsertCharPre", {
  group = vim.api.nvim_create_augroup("autopair_unbatch", { clear = true }),
  desc = "Keep typeahead unbatched for autopair neighbour checks",
  callback = function() end,
})

require("lz.n").load({
  "mini.pairs",
  event = { "InsertEnter", "CmdlineEnter" },
  after = function()
    require("mini.pairs").setup({
      modes = { command = true, terminal = true },
      mappings = {
        ["("] = open,
        ["["] = open,
        ["{"] = open,
        ['"'] = quote('"'),
        ["`"] = quote("`"),
        -- Rust lifetimes and labels look like an opening quote.
        ["'"] = false,
      },
    })
  end,
})
