-- During the second omnifunc call Neovim has removed the typed base.
-- CompleteDone sees the inserted word, before snippet expansion.
local function receiver(inserted)
  local col = vim.api.nvim_win_get_cursor(0)[2] - #inserted
  if col <= 0 then
    return nil
  end
  -- Bound the pattern search on long, unbroken lines.
  local prefix =
    vim.api.nvim_get_current_line():sub(math.max(1, col - 127), col)
  return prefix:match("([%w_]+%.)$")
    or prefix:match("([%w_]+::?)$")
    or prefix:match("([%w_]+%->)$")
end

local history_limit = 32

local function remember_choice()
  local completed = vim.v.completed_item
  local data = completed.user_data
  if vim.v.event.reason ~= "accept" or type(data) ~= "table" then
    return
  end
  local item = data.lsp and data.lsp.item
  local key = item and item.client_id and receiver(completed.word)
  if not key then
    return
  end

  local history = vim.b.completion_history or {}
  table.insert(
    history,
    1,
    { receiver = key, label = item.label, client = item.client_id }
  )
  history[history_limit + 1] = nil
  vim.b.completion_history = history
end

local function plain_scalar(value)
  local kind = type(value)
  if kind == "string" then
    return not value:find("\0", 1, true)
  end
  if kind == "number" then
    return value >= -2147483648
      and value <= 2147483647
      and value == math.floor(value)
      and (value ~= 0 or 1 / value > 0)
  end
  return kind == "boolean"
end

-- Bypass Vimscript conversion only for plain objects with scalar fields or
-- unshared lists of scalars. Unique filter words already rule out shared items.
local function copy_matches(matches)
  local copies, seen = {}, {}
  for i, item in ipairs(matches) do
    if getmetatable(item) ~= nil then
      return nil
    end
    local copy = {}
    for field, value in pairs(item) do
      if
        type(field) ~= "string"
        or field == ""
        or field:find("\0", 1, true)
      then
        return nil
      end
      if type(value) == "table" then
        if
          getmetatable(value) ~= nil
          or seen[value]
          or not vim.islist(value)
        then
          return nil
        end
        seen[value] = true
        local list = {}
        for j, element in ipairs(value) do
          if not plain_scalar(element) then
            return nil
          end
          list[j] = element
        end
        copy[field] = list
      elseif plain_scalar(value) then
        copy[field] = value
      else
        return nil
      end
    end
    copies[i] = copy
  end
  return copies
end

local function fuzzy_matches(items, base, key)
  -- Avoid the extra lookup table and Vimscript call on small menus.
  if #items < 256 or type(base) ~= "string" or base:find("%z") then
    return vim.fn.matchfuzzy(items, base, { key = key })
  end

  local words, by_word = {}, {}
  for i, item in ipairs(items) do
    local word = rawget(item, key)
    if by_word[word] then
      return vim.fn.matchfuzzy(items, base, { key = key })
    end
    words[i], by_word[word] = word, item
  end

  local matches = vim.fn.matchfuzzy(words, base)
  for i, word in ipairs(matches) do
    matches[i] = by_word[word]
  end
  -- mini.completion adds highlighting, so survivors need independent payloads.
  return copy_matches(matches) or vim.fn.copy(matches)
end

local function fuzzy_options(items, base)
  if
    base == ""
    or not vim.o.completeopt:find("fuzzy")
    or not vim.islist(items)
  then
    return nil
  end

  -- mini.completion matches filterText or label per item. Only replace its
  -- text callback when a single native matchfuzzy key does the same work.
  local key
  for _, item in ipairs(items) do
    if type(item) ~= "table" then
      return nil
    end
    local field = rawget(item, "filterText") and "filterText" or "label"
    local text = rawget(item, field)
    if (key and key ~= field) or type(text) ~= "string" or text:find("%z") then
      return nil
    end
    key = field
  end
  if not key then
    return nil
  end
  return {
    filtersort = function(candidates, query)
      return fuzzy_matches(candidates, query, key)
    end,
  }
end

local function process_items(items, base)
  local matches = require("mini.completion").default_process_items(
    items,
    base,
    fuzzy_options(items, base)
  )
  if #matches < 2 then
    return matches
  end

  local key = receiver("")
  local recent = {}
  for i, entry in ipairs(vim.b.completion_history or {}) do
    if entry.receiver == key then
      local labels = recent[entry.client] or {}
      labels[entry.label] = labels[entry.label] or i
      recent[entry.client] = labels
    end
  end

  -- Native fuzzy scores still win as the user types. Supply the initial
  -- order and break ties without freezing the menu with 'nosort'.
  local deprecated_tag = vim.lsp.protocol.CompletionTag.Deprecated
  -- With only boolean deprecation ranks, index order breaks every tie.
  -- Repeated tables need the full ranking with their last occurrence's index.
  local ranks = {}
  local plain = true
  local deprecated_items
  for _, item in ipairs(matches) do
    if
      item.sortText ~= nil
      or item.preselect
      or recent[item.client_id]
      or ranks[item] ~= nil
      or (item.deprecated and item.deprecated ~= true)
    then
      plain = false
      break
    end
    local deprecated = item.deprecated
      or (item.tags and vim.tbl_contains(item.tags, deprecated_tag))
    ranks[item] = deprecated or false
    if deprecated then
      deprecated_items = deprecated_items or {}
      deprecated_items[#deprecated_items + 1] = item
    end
  end
  if plain then
    -- Only compact after ruling out fallback, which needs the original order.
    if deprecated_items then
      local next_index = 1
      for _, item in ipairs(matches) do
        if not ranks[item] then
          matches[next_index] = item
          next_index = next_index + 1
        end
      end
      for _, item in ipairs(deprecated_items) do
        matches[next_index] = item
        next_index = next_index + 1
      end
    end
    return matches
  end

  local single_client, has_sort = true, false
  for i, item in ipairs(matches) do
    single_client = single_client and item.client_id == matches[1].client_id
    has_sort = has_sort or item.sortText ~= nil
    local deprecated = item.deprecated
      or (item.tags and vim.tbl_contains(item.tags, deprecated_tag))
    local labels = recent[item.client_id]
    ranks[item] = {
      deprecated = deprecated or false,
      preferred = item.preselect or false,
      recency = labels and labels[item.label] or math.huge,
      sort = item.sortText or item.label,
      index = i,
    }
  end

  -- Different servers' sort keys are not comparable.
  table.sort(matches, function(a, b)
    local x, y = ranks[a], ranks[b]
    if x.deprecated ~= y.deprecated then
      return not x.deprecated
    end
    if x.preferred ~= y.preferred then
      return x.preferred
    end
    if x.recency ~= y.recency then
      return x.recency < y.recency
    end
    if single_client and has_sort and x.sort ~= y.sort then
      return x.sort < y.sort
    end
    return x.index < y.index
  end)
  return matches
end

require("lz.n").load({
  "mini.completion",
  lazy = false,

  after = function()
    vim.o.pumborder = "rounded"
    vim.opt.completeopt = {
      "menu",
      "popup",
      "menuone",
      "noinsert",
      "fuzzy",
    }

    local function border_highlight()
      vim.api.nvim_set_hl(0, "PmenuBorder", {
        link = "FloatBorder",
      })
    end
    border_highlight()
    vim.api.nvim_create_autocmd("ColorScheme", {
      group = vim.api.nvim_create_augroup("pmenu_border", { clear = true }),
      callback = border_highlight,
    })

    vim.api.nvim_create_autocmd("CompleteDone", { callback = remember_choice })
    require("mini.completion").setup({
      delay = {
        completion = 30,
        info = 100,
        signature = 50,
      },

      lsp_completion = {
        source_func = "omnifunc",
        auto_setup = false,
        process_items = process_items,
      },

      window = {
        info = { border = "single" },
        signature = { border = "single" },
      },
    })
  end,
})
