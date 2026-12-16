local M = {}

function M.first(spec, available)
  if type(spec) == "string" then
    spec = { spec }
  end

  for _, candidate in ipairs(spec) do
    if available(candidate) then
      return candidate
    end
  end
end

return M
