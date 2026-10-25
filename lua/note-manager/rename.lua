-- Rename a note and update every [[wikilink]] that references it.
--
-- Wikilinks that resolve to the old note are rewritten to the new name
-- (name-style links get the new basename, path-style links the new path),
-- preserving `#heading`, `#^block` and `|display`. Alias-based links are left
-- alone because the alias still resolves.
local links = require("note-manager.links")
local index = require("note-manager.index")

local M = {}

local function stem(path)
  return (path:gsub("%.[^%.]+$", ""))
end

local function basename(path)
  return path:match("([^/]+)$") or path
end

local function dirname(rel)
  return rel:match("^(.*)/[^/]*$") or ""
end

---Relink references to `old_path` inside a single file.
---@return boolean changed
local function relink_file(path, dir, old_path, old_aliases, new_stem, new_rel_stem, idx)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then
    return false
  end

  local changed = false
  for i, line in ipairs(lines) do
    if line:find("[[", 1, true) then
      local replacements = {}
      for _, link in ipairs(links.links_in_line(line)) do
        if link.file ~= "" then
          local is_alias = false
          for _, alias in ipairs(old_aliases) do
            if alias:lower() == link.file:lower() then
              is_alias = true
              break
            end
          end
          if not is_alias then
            local matched = false
            for _, candidate in ipairs(index.resolve(idx, link.file, dir)) do
              if candidate == old_path then
                matched = true
                break
              end
            end
            if matched then
              local text = link.file:find("/", 1, true) and new_rel_stem or new_stem
              replacements[#replacements + 1] = {
                s = link.content_start + 1, -- 1-based inclusive
                e = link.content_start + #(link.file_raw or link.file),
                text = text,
              }
            end
          end
        end
      end

      if #replacements > 0 then
        table.sort(replacements, function(a, b)
          return a.s > b.s
        end)
        for _, r in ipairs(replacements) do
          line = line:sub(1, r.s - 1) .. r.text .. line:sub(r.e + 1)
        end
        lines[i] = line
        changed = true
      end
    end
  end

  if changed then
    vim.fn.writefile(lines, path)
  end
  return changed
end

M._relink_file = relink_file

local function reload_buffer(path)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if
      vim.api.nvim_buf_is_valid(buf)
      and vim.api.nvim_buf_get_name(buf) == path
      and not vim.bo[buf].modified
    then
      vim.api.nvim_buf_call(buf, function()
        pcall(vim.cmd, "silent! edit!")
      end)
    end
  end
end

---Rename a note and relink references to it.
---@param opts table { path?, new_name, root? }
---@return boolean ok
function M.rename(opts)
  opts = opts or {}
  local config = require("note-manager.config").get()
  local git = require("note-manager.git")

  local old_path = opts.path
  if not old_path or old_path == "" then
    old_path = vim.api.nvim_buf_get_name(0)
  end
  if old_path == "" then
    vim.notify("note_manager: no file to rename", vim.log.levels.WARN)
    return false
  end

  local root = opts.root
  if not root then
    local dir = vim.fn.fnamemodify(old_path, ":h")
    root = git.root(dir) or dir
  end
  if old_path:sub(1, #root + 1) ~= root .. "/" then
    vim.notify("note_manager: file is not inside the vault", vim.log.levels.WARN)
    return false
  end

  local old_rel = old_path:sub(#root + 2)
  local old_base = basename(old_rel)
  local old_dir = dirname(old_rel)

  local new_name = vim.trim(opts.new_name or "")
  if new_name == "" then
    return false
  end

  -- Ensure a known extension.
  local ext = new_name:match("%.([^.]+)$")
  local known_ext = false
  for _, e in ipairs(config.extensions or { "md" }) do
    if ext and ext:lower() == e:lower() then
      known_ext = true
    end
  end
  if not known_ext then
    new_name = new_name .. (config.link_extension or ".md")
  end
  new_name = new_name:gsub("^%./", "")

  local new_rel = new_name:find("/", 1, true) and new_name
    or (old_dir ~= "" and (old_dir .. "/" .. new_name) or new_name)
  local new_path = root .. "/" .. new_rel
  local new_stem = stem(basename(new_rel))
  local new_rel_stem = stem(new_rel)

  if new_rel == old_rel then
    vim.notify("note_manager: name is unchanged", vim.log.levels.WARN)
    return false
  end
  if vim.fn.filereadable(new_path) == 1 or vim.fn.isdirectory(new_path) == 1 then
    vim.notify(("note_manager: %s already exists"):format(new_rel), vim.log.levels.ERROR)
    return false
  end

  -- Snapshot the vault (also gives us the note's aliases) before moving.
  local _, items = require("note-manager.sources.files").get({ root = root })
  local old_aliases = {}
  for _, item in ipairs(items) do
    if item.data.path == old_path then
      old_aliases = item.data.aliases or {}
      break
    end
  end
  local idx = index.build(items)

  -- Persist any unsaved changes in the note's buffer before moving it.
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if
      vim.api.nvim_buf_is_valid(buf)
      and vim.api.nvim_buf_get_name(buf) == old_path
      and vim.bo[buf].modified
    then
      vim.api.nvim_buf_call(buf, function()
        pcall(vim.cmd, "silent write")
      end)
    end
  end

  -- Move the file (git mv when possible, to keep history).
  vim.fn.mkdir(vim.fn.fnamemodify(new_path, ":h"), "p")
  local moved = false
  if git.root(root) then
    local res = vim.system({ "git", "mv", old_rel, new_rel }, { cwd = root, text = true }):wait()
    moved = res.code == 0
  end
  if not moved then
    if not vim.uv.fs_rename(old_path, new_path) then
      vim.notify("note_manager: could not rename the file", vim.log.levels.ERROR)
      return false
    end
  end

  -- Point any open buffer at the new path.
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_get_name(buf) == old_path then
      vim.api.nvim_buf_set_name(buf, new_path)
    end
  end

  -- Keep the note's frecency history under its new path.
  require("note-manager.history").rename(root, old_rel, new_rel)

  -- Relink every note (including self-links in the renamed note).
  local changed_files = 0
  for _, item in ipairs(items) do
    local is_self = item.data.path == old_path
    local src_path = is_self and new_path or item.data.path
    local src_rel = is_self and new_rel or item.data.rel
    local dir = dirname(src_rel)
    if relink_file(src_path, dir, old_path, old_aliases, new_stem, new_rel_stem, idx) then
      changed_files = changed_files + 1
      reload_buffer(src_path)
    end
  end

  vim.cmd("edit " .. vim.fn.fnameescape(new_path))
  require("note-manager.complete").invalidate()
  require("note-manager.tasks").invalidate()
  vim.notify(("note_manager: renamed to %s (%d relinked)"):format(new_rel, changed_files))
  return true
end

return M
