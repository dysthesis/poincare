require("lang.formatters").use({ { "sqruff", "fix", "-" } })
require("lang.linters").use("sqruff")

local function use(path)
  path = vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
  -- Dadbod decodes percent escapes and treats ? and # as URL delimiters.
  path = path:gsub("[?@$=&<>%%#%s]", function(char)
    return ("%%%02X"):format(char:byte())
  end)
  vim.b.db = "sqlite:" .. path
end

vim.api.nvim_buf_create_user_command(0, "SQLiteUse", function(opts)
  use(opts.args)
end, {
  nargs = 1,
  complete = "file",
})

vim.keymap.set("n", "<leader>dq", "<cmd>%DB<cr>", {
  buffer = true,
  desc = "Run SQL query",
})

vim.keymap.set("x", "<leader>dq", ":DB<cr>", {
  buffer = true,
  desc = "Run SQL selection",
})

local undo = require("lib.ftplugin").undo

undo("silent! delcommand -buffer SQLiteUse")
undo("silent! nunmap <buffer> <leader>dq")
undo("silent! xunmap <buffer> <leader>dq")
