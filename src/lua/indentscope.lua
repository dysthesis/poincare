-- Show the indent scope around the cursor, and give it textobjects and motions.
require("lz.n").load({
  "mini.indentscope",
  event = "BufEnter",
  after = function()
    local MiniIndentscope = require("mini.indentscope")
    MiniIndentscope.setup({
      draw = {
        animation = MiniIndentscope.gen_animation.none(),
        -- Draw only in file buffers: not in the picker, help or terminals.
        predicate = function(scope)
          return vim.bo.buftype == "" and not scope.body.is_incomplete
        end,
      },
      -- treesitter.lua maps `ai`/`ii` (conditional).
      mappings = {
        object_scope = "iI",
        object_scope_with_border = "aI",
      },
      -- On a header line such as `if x then`, use the scope of its body.
      options = { try_as_border = true },
      -- The same glyph as the tab guide in 'listchars'.
      symbol = "▏",
    })
  end,
})
