local wo, g, cmd, opt = vim.wo, vim.g, vim.cmd, vim.o

-- Which theme to use?
g.minimal_transparent = true -- transparent background
cmd.colorscheme("minimal")

local function transparent_pmenu()
  for _, group in ipairs({ "Pmenu", "PmenuKind", "PmenuExtra", "PmenuMatch" }) do
    cmd(("highlight %s guibg=NONE ctermbg=NONE"):format(group))
  end
end

transparent_pmenu()
vim.api.nvim_create_autocmd("ColorScheme", {
  group = vim.api.nvim_create_augroup("transparent_pmenu", { clear = true }),
  callback = transparent_pmenu,
})

opt.conceallevel = 2 -- How much syntax to hide
wo.relativenumber = true
opt.colorcolumn = "80"

opt.statusline = "%{%v:lua.require'ui.statusline'.render()%}"

-- Some useful add-ons
require("ui.splits").setup() -- integrate splits with tmux
require("ui.vc-gutter").setup() -- show dirty changes in gutter
require("ui.blame").setup()
