local M = {}

local resize_step = 3

local tmux_flags = {
  h = "L",
  j = "D",
  k = "U",
  l = "R",
}

-- Each axis names its edge directions, :resize command and
-- the nvim_win_get_position() index that moves along it,
-- and the neighbour that takes a misapplied resize.
local horizontal = {
  first = "h",
  last = "l",
  command = "vertical resize",
  coordinate = 2,
  neighbour = "l",
}
local vertical = {
  first = "k",
  last = "j",
  command = "resize",
  coordinate = 1,
  neighbour = "k",
}

local function tmux(args)
  if not vim.env.TMUX then
    return
  end

  vim.fn.jobstart(vim.list_extend({ "tmux" }, args), { detach = true })
end

local function at_edge(direction)
  return vim.fn.winnr() == vim.fn.winnr(direction)
end

local function position(axis)
  if at_edge(axis.first) then
    return "start"
  end

  if at_edge(axis.last) then
    return "last"
  end

  return "middle"
end

local function move(direction)
  local current = vim.api.nvim_get_current_win()

  vim.cmd("wincmd " .. direction)

  if vim.api.nvim_get_current_win() == current then
    tmux({
      "select-pane",
      "-" .. tmux_flags[direction],
    })
  end
end

local function resize(direction)
  local amount = resize_step * vim.v.count1
  local axis = (direction == "h" or direction == "l") and horizontal or vertical

  local function run(sign)
    vim.cmd(("%s %s%d"):format(axis.command, sign, amount))
  end

  -- No separator exists along this axis inside Neovim.
  if at_edge(axis.first) and at_edge(axis.last) then
    tmux({
      "resize-pane",
      "-" .. tmux_flags[direction],
      tostring(amount),
    })
    return
  end

  local pos = position(axis)

  -- Move the separator towards `direction`: the last window
  -- owns the separator before it, the others the one after.
  local sign = ((direction == axis.last) ~= (pos == "last")) and "+" or "-"

  local before = vim.api.nvim_win_get_position(0)[axis.coordinate]

  run(sign)

  if pos ~= "middle" then
    return
  end

  local after = vim.api.nvim_win_get_position(0)[axis.coordinate]

  -- Neovim has a slightly awkward bottom-edge case when
  -- resizing stacked middle windows.
  if axis == vertical and at_edge("j") then
    local inverse = sign == "+" and "-" or "+"

    run(inverse)

    vim.cmd("wincmd j")
    run(inverse)

    return
  end

  local correction
  if sign == "-" and after > before then
    correction = "+"
  elseif sign == "+" and after < before then
    correction = "-"
  end

  if not correction then
    return
  end

  -- Neovim moved the wrong separator. Undo the change
  -- and apply it through the neighbouring window.
  run(correction)

  vim.cmd("wincmd " .. axis.neighbour)
  run(correction)
  vim.cmd("wincmd p")
end

local function setup_tmux()
  local pane = vim.env.TMUX_PANE

  if not pane then
    return
  end

  -- Leave @pane-is-vim to the outer instance when this
  -- Neovim is nested inside another Neovim.
  local value = vim.fn.system({
    "tmux",
    "show-options",
    "-pqvt",
    pane,
    "@pane-is-vim",
  })

  if tonumber(vim.trim(value)) == 1 then
    return
  end

  local function mark(active)
    tmux({ "set-option", "-pt", pane, "@pane-is-vim", active and "1" or "0" })
  end
  mark(true)

  vim.api.nvim_create_autocmd({ "VimSuspend", "VimLeavePre" }, {
    callback = function()
      mark(false)
    end,
  })

  vim.api.nvim_create_autocmd("VimResume", {
    callback = function()
      mark(true)
    end,
  })
end

function M.setup()
  setup_tmux()

  for _, direction in ipairs({ "h", "j", "k", "l" }) do
    vim.keymap.set("n", "<C-" .. direction .. ">", function()
      move(direction)
    end)

    vim.keymap.set("n", "<M-" .. direction .. ">", function()
      resize(direction)
    end)
  end
end

return M
