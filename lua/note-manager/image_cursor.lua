-- Cursor-only image embeds.
--
-- image.nvim's only_render_image_at_cursor is per-integration, not per image.
-- This integration handles `![[image.svg#cursor]]` separately so normal
-- `![[image.svg]]` embeds keep their current always-rendered behaviour.

local M = {}

local setup_done = false
local clear_augroup
local armed = false
local armed_row
local armed_buffer
local armed_window
local generation = 0
local triggering = false

local function config()
  return require("note-manager.config").get()
end

local function links()
  return require("note-manager.links")
end

local function images()
  return require("note-manager.images")
end

local function marked(link)
  return link.is_embed
    and link.file ~= ""
    and link.heading == "cursor"
    and images().is_image(link.file)
end

local function collect_marked(buffer)
  local out = {}
  local lines = vim.api.nvim_buf_get_lines(buffer, 0, -1, false)
  for row, line in ipairs(lines) do
    for _, link in ipairs(links().links_in_line(line)) do
      if marked(link) then
        local start_col = link.start_col - (link.is_embed and 1 or 0)
        out[#out + 1] = {
          range = {
            start_row = row - 1,
            start_col = start_col,
            end_row = row - 1,
            end_col = link.end_col,
          },
          url = link.file .. "#cursor",
        }
      end
    end
  end
  return out
end

local function query_buffer_images(buffer)
  if not armed then
    return {}
  end
  return collect_marked(buffer)
end

local function resolve_marked(document_path, image_path, fallback)
  local target = image_path:gsub("#cursor$", "")
  return images().resolve(document_path, target, fallback)
end

local function resolve_image_path(document_path, image_path, fallback)
  if not armed then
    return nil
  end
  return resolve_marked(document_path, image_path, fallback)
end

---@param buffer integer|nil
---@return table[]
function M.matches(buffer)
  return collect_marked(buffer or vim.api.nvim_get_current_buf())
end

---@param document_path string
---@param image_path string
---@param fallback fun(document: string, image: string): string|nil
---@return string|nil
function M.resolve(document_path, image_path, fallback)
  return resolve_marked(document_path, image_path, fallback)
end

local function clear_off_cursor()
  local ok, image = pcall(require, "image")
  if not ok or type(image.get_images) ~= "function" then
    return
  end
  local win = vim.api.nvim_get_current_win()
  if not vim.api.nvim_win_is_valid(win) then
    return
  end
  local buffer = vim.api.nvim_win_get_buf(win)
  local row = vim.api.nvim_win_get_cursor(win)[1] - 1
  for _, img in ipairs(image.get_images({
    window = win,
    buffer = buffer,
    namespace = "note_manager_cursor",
  })) do
    local y = img.geometry and img.geometry.y
    if y ~= nil and y ~= row then
      img:clear()
    end
  end
end

local function cursor_on_marker()
  local win = vim.api.nvim_get_current_win()
  if not vim.api.nvim_win_is_valid(win) then
    return false
  end
  local buffer = vim.api.nvim_win_get_buf(win)
  local filetype = vim.bo[buffer].filetype
  if filetype ~= "markdown" and filetype ~= "vimwiki" then
    return false
  end
  local row = vim.api.nvim_win_get_cursor(win)[1] - 1
  local line = vim.api.nvim_buf_get_lines(buffer, row, row + 1, false)[1] or ""
  for _, link in ipairs(links().links_in_line(line)) do
    if marked(link) then
      return true, buffer, row, win
    end
  end
  return false, buffer, row, win
end

local function disarm()
  armed = false
  armed_row = nil
  armed_buffer = nil
  armed_window = nil
  generation = generation + 1
end

local function schedule_check()
  local on_marker, buffer, row, win = cursor_on_marker()
  if not on_marker then
    disarm()
    return
  end
  if armed and armed_row == row and armed_buffer == buffer and armed_window == win then
    return
  end

  disarm()
  local current_generation = generation
  local delay = tonumber(config().image_cursor_delay) or 250
  if delay < 0 then
    delay = 0
  end

  vim.defer_fn(function()
    if current_generation ~= generation then
      return
    end
    if not vim.api.nvim_win_is_valid(win) or vim.api.nvim_get_current_win() ~= win then
      return
    end
    if not vim.api.nvim_buf_is_valid(buffer) or vim.api.nvim_win_get_buf(win) ~= buffer then
      return
    end
    if vim.api.nvim_win_get_cursor(win)[1] - 1 ~= row then
      return
    end
    local still_marked = cursor_on_marker()
    if not still_marked then
      disarm()
      return
    end

    armed = true
    armed_row = row
    armed_buffer = buffer
    armed_window = win
    triggering = true
    pcall(vim.api.nvim_exec_autocmds, "CursorMoved", { buffer = buffer })
    triggering = false
  end, delay)
end

---Set up the cursor-only image integration. Call after image.nvim's setup().
---@return boolean
function M.setup()
  if setup_done then
    return true
  end
  local ok, document = pcall(require, "image.utils.document")
  if not ok or type(document.create_document_integration) ~= "function" then
    return false
  end
  local ok_image, image = pcall(require, "image")
  if not ok_image then
    return false
  end

  local options = {
    clear_in_insert_mode = false,
    download_remote_images = false,
    floating_windows = false,
    filetypes = { "markdown", "vimwiki" },
    only_render_image_at_cursor = true,
    only_render_image_at_cursor_mode = "inline",
    resolve_image_path = resolve_image_path,
  }
  local integration = document.create_document_integration({
    name = "note_manager_cursor",
    disable_cache = true,
    default_options = options,
    query_buffer_images = query_buffer_images,
  })
  integration.setup(image, options, {
    enabled = true,
    options = { max_height_window_percentage = 50 },
  })

  clear_augroup = vim.api.nvim_create_augroup("NoteManagerImageCursor", { clear = true })
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "BufEnter", "WinEnter", "TabEnter" }, {
    group = clear_augroup,
    callback = function()
      if not triggering then
        schedule_check()
      end
    end,
  })
  vim.api.nvim_create_autocmd(
    { "CursorMoved", "CursorMovedI", "WinScrolled", "BufEnter", "WinEnter", "TabEnter" },
    {
      group = clear_augroup,
      callback = function()
        vim.schedule(clear_off_cursor)
      end,
    }
  )
  vim.schedule(schedule_check)

  setup_done = true
  return true
end

return M
