require("lang.formatters").use({ "rustfmt" })
require("lang.linters").use("clippy")
require("lang.fold").enable()

local maps = {
  { "gm", "view_memory_layout", "View Memory Layout" },
  { "gS", "expand_macro", "Expand Macro" },
  { "gM", "view_mir", "Expand MIR" },
  { "gh", "view_hir", "Expand HIR" },
  { "gD", "open_documentation", "Go to documentation" },
}

for _, map in ipairs(maps) do
  local lhs, method, desc = unpack(map)

  vim.keymap.set("n", lhs, function()
    require("ferris.methods." .. method)()
  end, { buffer = true, desc = desc })
  require("lib.ftplugin").undo("silent! nunmap <buffer> " .. lhs)
end
