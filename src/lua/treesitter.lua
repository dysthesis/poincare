-- Enable treesitter highlighting everywhere except LaTeX (upstream queries
-- are still experimental there).
vim.api.nvim_create_autocmd("FileType", {
  callback = function(event)
    if event.match ~= "latex" then
      pcall(vim.treesitter.start, event.buf, event.match)
    end
  end,
})

require("lz.n").load({
  "nvim-treesitter-textobjects",
  event = "BufEnter",
  after = function()
    require("nvim-treesitter-textobjects").setup({
      select = {
        lookahead = true,
        selection_modes = {
          ["@block.outer"] = "<c-v>",
          ["@frame.outer"] = "<c-v>",
          ["@statement.outer"] = "V",
          ["@assignment.outer"] = "V",
          ["@comment.outer"] = "V",
          ["@comment.inner"] = "v",
          ["@conditional.inner"] = "v",
        },
      },
      move = {
        set_jumps = true,
      },
    })

    local select = require("nvim-treesitter-textobjects.select")
    local move = require("nvim-treesitter-textobjects.move")
    local swap = require("nvim-treesitter-textobjects.swap")
    local map = vim.keymap.set

    for _, spec in ipairs({
      { "af", "@function.outer", "TS select function outer" },
      { "if", "@function.inner", "TS select function inner" },
      { "ac", "@class.outer", "TS select class outer" },
      { "ic", "@class.inner", "TS select class inner" },
      { "aC", "@call.outer", "TS select call outer" },
      { "iC", "@call.inner", "TS select call inner" },
      { "a#", "@comment.outer", "TS select comment outer" },
      { "i#", "@comment.inner", "TS select comment inner" },
      { "ai", "@conditional.outer", "TS select conditional outer" },
      { "ii", "@conditional.outer", "TS select conditional outer" },
      { "al", "@loop.outer", "TS select loop outer" },
      { "il", "@loop.inner", "TS select loop inner" },
      { "aP", "@parameter.outer", "TS select parameter outer" },
      { "iP", "@parameter.inner", "TS select parameter inner" },
      { "aa", "@assignment.outer", "TS select assignment outer" },
      { "ia", "@assignment.inner", "TS select assignment inner" },
      { "aL", "@assignment.lhs", "TS select assignment lhs" },
      { "iL", "@assignment.lhs", "TS select assignment lhs" },
      { "aR", "@assignment.rhs", "TS select assignment rhs" },
      { "iR", "@assignment.rhs", "TS select assignment rhs" },
      { "aA", "@attribute.outer", "TS select attribute outer" },
      { "iA", "@attribute.inner", "TS select attribute inner" },
      { "ab", "@block.outer", "TS select block outer" },
      { "ib", "@block.inner", "TS select block inner" },
      { "aF", "@frame.outer", "TS select frame outer" },
      { "iF", "@frame.inner", "TS select frame inner" },
      { "an", "@number.outer", "TS select number" },
      { "in", "@number.inner", "TS select number" },
      { "aX", "@regex.outer", "TS select regex outer" },
      { "iX", "@regex.inner", "TS select regex inner" },
      { "ar", "@return.outer", "TS select return outer" },
      { "ir", "@return.inner", "TS select return inner" },
      { "as", "@statement.outer", "TS select statement" },
      { "ns", "@scopename.inner", "TS select scope name" },
    }) do
      local lhs, capture, desc = unpack(spec)
      map({ "x", "o" }, lhs, function()
        select.select_textobject(capture, "textobjects")
      end, { desc = desc })
    end

    map("n", "<leader>a", function()
      swap.swap_next("@parameter.inner", "textobjects")
    end, { desc = "TS swap parameter with next" })
    map("n", "<leader>A", function()
      swap.swap_previous("@parameter.inner", "textobjects")
    end, { desc = "TS swap parameter with previous" })

    for _, spec in ipairs({
      { "]m", "goto_next_start", "@function.outer", "TS next function start" },
      {
        "]P",
        "goto_next_start",
        "@parameter.outer",
        "TS next parameter start",
      },
      { "]M", "goto_next_end", "@function.outer", "TS next function end" },
      { "]p", "goto_next_end", "@parameter.outer", "TS next parameter end" },
      {
        "[m",
        "goto_previous_start",
        "@function.outer",
        "TS prev function start",
      },
      {
        "[P",
        "goto_previous_start",
        "@parameter.outer",
        "TS prev parameter start",
      },
      { "[M", "goto_previous_end", "@function.outer", "TS prev function end" },
      {
        "[p",
        "goto_previous_end",
        "@parameter.outer",
        "TS prev parameter end",
      },
    }) do
      local lhs, method, capture, desc = unpack(spec)
      map({ "n", "x", "o" }, lhs, function()
        move[method](capture, "textobjects")
      end, { desc = desc })
    end
  end,
})
