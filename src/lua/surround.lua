-- Textobjects (mini.ai) and surroundings (mini.surround) use one search rule,
-- so `ci(` and `sr(` always find the same pair: the one around the cursor,
-- else the next one, within 50 lines.
local n_lines, search_method = 50, "cover_or_next"

require("lz.n").load({
  {
    "mini.ai",
    event = "BufEnter",
    after = function()
      require("mini.ai").setup({
        n_lines = n_lines,
        search_method = search_method,
        -- treesitter.lua maps `an`/`in` (number) and `al`/`il` (loop).
        mappings = {
          around_next = "",
          inside_next = "",
          around_last = "",
          inside_last = "",
        },
      })
    end,
  },
  {
    "mini.surround",
    event = "BufEnter",
    after = function()
      require("mini.surround").setup({
        n_lines = n_lines,
        search_method = search_method,
        -- Linewise `sa` puts the pair on own lines and indents the body.
        respect_selection_type = true,
      })
    end,
  },
})
