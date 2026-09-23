-- Invert cached links into `target_path -> { display aliases }`, so the display
-- text of `[[Target|Display]]` links becomes searchable for the target note.
local M = {}

---@param files table[] { rel, path }
---@param data table cache data (data.files[rel].links)
---@param idx table built index (see index.build)
---@return table<string, string[]> path -> sorted display aliases
function M.build(files, data, idx)
  local index = require("note-manager.index")
  local sets = {}

  for _, f in ipairs(files) do
    local entry = data.files[f.rel]
    local dir = f.rel:match("^(.*)/[^/]*$") or ""
    for _, link in ipairs(entry and entry.links or {}) do
      local display = link.d
      if display and display ~= "" then
        for _, candidate in ipairs(index.resolve(idx, link.f, dir)) do
          local set = sets[candidate]
          if not set then
            set = {}
            sets[candidate] = set
          end
          local key = display:lower()
          if set[key] == nil then
            set[key] = display
          end
        end
      end
    end
  end

  local out = {}
  for path, set in pairs(sets) do
    local list = {}
    for _, value in pairs(set) do
      list[#list + 1] = value
    end
    table.sort(list, function(a, b)
      return a:lower() < b:lower()
    end)
    out[path] = list
  end
  return out
end

return M
