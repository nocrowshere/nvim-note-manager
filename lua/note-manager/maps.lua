-- Derive each note's "maps" (parent indexes) from incoming links of `#index`
-- notes, instead of a hand-maintained `up` property.
local M = {}

local TTL = 5000
local vault_cache = {} -- root -> { time, parents = { rel -> { parent_rel, ... } }, index_rels }

---Forget cached maps (call after writing).
function M.invalidate()
  vault_cache = {}
end

local function config()
  return require("note-manager.config").get()
end

---Does this item carry the index opt-out tag (`index_exclude_tag`)?
---@param item table
---@return boolean
function M.index_excluded(item)
  local deny = config().index_exclude_tag
  deny = (deny and deny ~= "") and deny:lower() or nil
  if not deny then
    return false
  end
  for _, t in ipairs(item.data.tags or {}) do
    if t:lower() == deny then
      return true
    end
  end
  return false
end

---Is this item an index/hub note? Tagged `index_tag`, unless it is opted out
---with `index_exclude_tag`.
---@param item table
---@return boolean
function M.is_index(item)
  if M.index_excluded(item) then
    return false
  end
  local want = (config().index_tag or "index"):lower()
  for _, t in ipairs(item.data.tags or {}) do
    if t:lower() == want then
      return true
    end
  end
  return false
end

---Is this item a reference/source note? Any tag starting with `reference_tag`.
---@param item table
---@return boolean
function M.is_reference(item)
  local want = (config().reference_tag or "reference"):lower()
  if want == "" then
    return false
  end
  for _, t in ipairs(item.data.tags or {}) do
    local lt = t:lower()
    if lt == want or lt:sub(1, #want + 1) == want .. "/" then
      return true
    end
  end
  return false
end

local function build(root)
  local sources = require("note-manager.sources.files")
  local index_mod = require("note-manager.index")
  local backlinks = require("note-manager.backlinks")

  local _, items = sources.get({ root = root })
  local idx = index_mod.build(items)
  local parents, seen, index_rels = {}, {}, {}

  local by_rel = {}
  for _, item in ipairs(items) do
    by_rel[item.data.rel] = item
  end

  for _, item in ipairs(items) do
    if M.is_index(item) and not sources.hidden(item.data.rel, item.data.tags) then
      local parent_rel = item.data.rel
      -- A reference collection (`#index` + `#reference`) parents references;
      -- a normal hub parents everything else. References never parent anything.
      local parent_is_ref = M.is_reference(item)
      index_rels[#index_rels + 1] = parent_rel
      local dir = parent_rel:match("^(.*)/[^/]*$") or ""
      for _, link in ipairs(backlinks.scan_links(item.data.path)) do
        if link.f and link.f ~= "" then
          for _, target in ipairs(index_mod.resolve(idx, link.f, dir)) do
            local rel = target:sub(#root + 2)
            if rel ~= parent_rel then
              local target_item = by_rel[rel]
              local target_is_ref = target_item and M.is_reference(target_item) or false
              local allowed = parent_is_ref and target_is_ref or (not parent_is_ref and not target_is_ref)
              if allowed then
                seen[rel] = seen[rel] or {}
                if not seen[rel][parent_rel] then
                  seen[rel][parent_rel] = true
                  parents[rel] = parents[rel] or {}
                  parents[rel][#parents[rel] + 1] = parent_rel
                end
              end
            end
          end
        end
      end
    end
  end

  for _, list in pairs(parents) do
    table.sort(list)
  end

  local cache = { time = vim.uv.now(), parents = parents, index_rels = index_rels }
  vault_cache[root] = cache
  return cache
end

local function cache_for(root)
  local c = vault_cache[root]
  if c and (vim.uv.now() - c.time) < TTL then
    return c
  end
  return build(root)
end

---Root for a buffer (vault root, else its directory).
---@param bufnr integer|nil
---@return string
function M.root_for(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(bufnr)
  local dir = path ~= "" and vim.fn.fnamemodify(path, ":h") or vim.fn.getcwd()
  return require("note-manager.git").root(dir) or dir
end

---Parent indexes (vault-relative) of a note.
---@param root string
---@param rel string
---@return string[]
function M.parents(root, rel)
  if not rel then
    return {}
  end
  return cache_for(root).parents[rel] or {}
end

---Parent indexes of the note in `bufnr`.
---@param bufnr integer|nil
---@return string[]
function M.parents_for_bufnr(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    return {}
  end
  local root = M.root_for(bufnr)
  local prefix = root .. "/"
  if path:sub(1, #prefix) ~= prefix then
    return {}
  end
  return M.parents(root, path:sub(#prefix + 1))
end

local function open(path, mode)
  local p = vim.fn.fnameescape(path)
  if mode == "split" then
    vim.cmd("split " .. p)
  elseif mode == "vsplit" then
    vim.cmd("vsplit " .. p)
  elseif mode == "tab" then
    vim.cmd("tabedit " .. p)
  else
    vim.cmd("edit " .. p)
  end
end

---Pick from the parent indexes of the current note.
---@param opts table|nil { telescope }
function M.pick(opts)
  opts = opts or {}
  local bufnr = vim.api.nvim_get_current_buf()
  local parents = M.parents_for_bufnr(bufnr)
  if #parents == 0 then
    vim.notify("note_manager: this note is not in any index", vim.log.levels.INFO)
    return
  end

  local ok, pickers = pcall(require, "telescope.pickers")
  if not ok then
    vim.notify("note_manager: telescope.nvim is required for :NoteMaps", vim.log.levels.ERROR)
    return
  end
  local root = M.root_for(bufnr)
  local config = require("note-manager.config").get()
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")

  local entries = {}
  for _, rel in ipairs(parents) do
    entries[#entries + 1] = { rel = rel, path = root .. "/" .. rel }
  end

  local telescope_opts = opts.telescope or {}
  local sorter = (conf.generic_sorter or conf.file_sorter)(telescope_opts)
  local mode = config.open_in or "edit"

  pickers.new(telescope_opts, {
    prompt_title = "Maps",
    finder = finders.new_table({
      results = entries,
      entry_maker = function(e)
        return {
          value = e,
          entry = e,
          ordinal = e.rel,
          display = e.rel,
          path = e.path,
          lnum = 1,
        }
      end,
    }),
    sorter = sorter,
    previewer = require("note-manager.preview").note_previewer(telescope_opts)
      or conf.file_previewer(telescope_opts),
    attach_mappings = function(prompt_bufnr)
      actions.select_default:replace(function()
        local sel = action_state.get_selected_entry()
        actions.close(prompt_bufnr)
        if sel and sel.entry then
          open(sel.entry.path, mode)
        end
      end)
      return true
    end,
  }):find()
end

return M
