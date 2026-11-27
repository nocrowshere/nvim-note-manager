-- Configuration defaults and merging.
local M = {}

M.defaults = {
  -- nil = auto-detect the git root, falling back to the current directory.
  root = nil,
  -- File extensions treated as notes.
  extensions = { "md", "markdown" },
  -- Lua patterns matched against the path relative to the root.
  exclude = { "%.git/", "%.obsidian/" },
  -- Also list files matched by .gitignore.
  include_ignored = false,
  -- How <CR> opens a file: "edit" | "split" | "vsplit" | "tab".
  open_in = "edit",
  -- Search YAML frontmatter aliases in addition to file paths.
  search_aliases = true,
  -- Frontmatter keys treated as aliases.
  alias_keys = { "aliases", "alias" },
  -- Allow restricting results with `#tag` terms in the prompt.
  search_tags = true,
  -- Frontmatter keys treated as tags.
  tag_keys = { "tags", "tag" },
  -- Parse arbitrary frontmatter properties (for review scheduling, tasks).
  search_properties = true,
  -- How many lines of each file to read when looking for frontmatter.
  frontmatter_max_lines = 60,
  -- Show a note's aliases next to its path in the results list.
  show_aliases = true,
  -- Also match the display text of [[Target|Display]] links (link aliases).
  search_link_aliases = true,
  -- Notes hidden from :NoteFind and link completion, by top-level folder...
  search_hide_dirs = { "Archive" },
  -- ...or by tag ("relic" = archived / no longer interested).
  search_hide_tags = { "relic" },
  -- Extension appended when creating notes from links (creation is future work).
  link_extension = ".md",
  -- Create a note when following a link to a missing target.
  create_missing = true,
  -- Directory holding note templates (relative to the vault, searched upward).
  template_dir = "Templates",
  -- Default template name (without extension) for new notes.
  template = "Base",
  -- Date format used for {{date}} (templates may specify their own).
  date_format = "DD:MM:YYYY",
  -- Render [[wikilinks]] as their display text (requires 'conceallevel').
  render_links = true,
  -- Highlight group used for the rendered link text.
  link_highlight = "NoteManagerLink",
  -- Render image embeds (![[img.png]] and ![alt](img.png)) through image.nvim.
  render_images = true,
  -- File extensions treated as image embeds.
  image_extensions = { "png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "avif", "tiff" },
  -- Highlight group used for image embeds.
  image_highlight = "NoteManagerImage",
  -- Command (string) or function used to open an image; nil = image.nvim / vim.ui.open.
  image_opener = nil,
  -- Extension used when pasting a clipboard image.
  paste_image_extension = "png",
  -- Folder for pasted images, relative to the vault; nil = the note's folder.
  paste_image_dir = nil,
  -- Override the clipboard reader ({ argv }) used by :NotePasteImage.
  paste_image_command = nil,
  -- Drawings: a rendered image plus an editable source next to it.
  drawing_dir = "Drawings",
  drawing_source_exts = { "excalidraw" },
  drawing_render_ext = "png",
  drawing_opener = nil,                  -- command/function; default excalidraw-edit or vim.ui.open
  drawing_render_command = nil,          -- command/function; default `excalidraw render`
  drawing_auto_render = true,            -- render stale sources when the image is used
  drawing_render_on_focus = true,        -- render/reload the last opened drawing on FocusGained
  -- Single-file Excalidraw SVG drawings (source and render are the same file).
  drawing_svg_exts = { "excalidraw.svg", "svg" },
  drawing_svg_opener = nil,              -- default excalidraw-svg-editor <file> --rtsave
  image_cursor_delay = 250,              -- ms before rendering #cursor embeds
  -- Complete note names/aliases/headings inside [[...]] (built-in + nvim-cmp).
  link_completion = true,
  -- Complete frontmatter tags from the vault (built-in + nvim-cmp).
  tag_completion = true,
  -- Frecency history of recently viewed/edited notes.
  history = true,
  -- Path to the history file; nil = <vault>/.note-manager/history.mpack.
  history_file = nil,
  -- Half-life (days) for the decayed score.
  history_halflife_days = 7,
  -- Score added per view / per save.
  history_view_weight = 1,
  history_edit_weight = 2,
  -- Cap on tracked notes (lowest scores evicted).
  history_max_entries = 1000,
  -- Default size of the :NoteRecent picker.
  recent_limit = 50,
  -- Render fenced `note-manager-recent` blocks as virtual lines.
  dashboards = true,
  -- Fence language of the recent-notes dashboard block.
  recent_block_marker = "note-manager-recent",
  -- Number of entries shown in the dashboard block.
  recent_block_limit = 20,
  -- Breadcrumb of parent #index notes, rendered above the first line.
  breadcrumbs = true,
  -- Tag marking index/hub notes (whose links define the maps).
  index_tag = "index",
  -- A note carrying this tag is never treated as an index, even if tagged index_tag.
  index_exclude_tag = "no-index",
  breadcrumb_label = "In:",
  -- Vault-health dashboard block.
  health_block_marker = "note-manager-health",
  -- A note linking to at least this many others is an auto-hub candidate.
  auto_hub_min_links = 8,
  health_top = 5,
  -- A note untouched for this many days counts as stale.
  stale_days = 90,
  -- Spaced-repetition review queue.
  review = true,
  review_picker_limit = 10,
  review_exclude_tags = { "complete", "index", "reference", "kanban", "todo" },
  -- A note tagged todo is still being worked on; it stays out of review.
  todo_tag = "todo",
  review_intervals = { hard = 1, medium = 3, easy = 7 }, -- days
  review_date_format = "%Y-%m-%d",
  -- Conceal the review keys (due/interval/reps) in the frontmatter.
  hide_review_props = true,
  review_prop_keys = { "due", "interval", "reps" },
  -- Tag added when a note is promoted to an atomic note.
  atomic_tag = "atomic",
  -- Marker tag on reference notes that have not been mined yet.
  reference_marker = "reference/unextracted",
  -- Tag marking reference/source notes (analyses, literature).
  reference_tag = "reference",
  -- Notes at least this many bytes long are split candidates.
  split_min_bytes = 4000,
  -- Kanban boards.
  kanban_tag = "kanban",
  kanban_columns = { "Backlog", "Todo", "Doing", "Waiting", "Done" },
  kanban_heading_level = 2,
  -- Moving a card into this column marks it done; moving out clears it.
  kanban_done_column = "Done",
  -- Hide #p/#e/#h tags in the board view (the file keeps them).
  kanban_hide_tags = true,
  -- Extra options merged into telescope's pickers.new({ ... }).
  telescope = {},
}

local options = vim.deepcopy(M.defaults)

---Merge user options over the defaults. List options are replaced wholesale.
---@param opts table|nil
---@return table
function M.setup(opts)
  opts = opts or {}
  local merged = vim.tbl_deep_extend("force", vim.deepcopy(M.defaults), opts)
  if opts.extensions then
    merged.extensions = vim.deepcopy(opts.extensions)
  end
  if opts.exclude then
    merged.exclude = vim.deepcopy(opts.exclude)
  end
  if opts.image_extensions then
    merged.image_extensions = vim.deepcopy(opts.image_extensions)
  end
  if opts.drawing_source_exts then
    merged.drawing_source_exts = vim.deepcopy(opts.drawing_source_exts)
  end
  if opts.drawing_svg_exts then
    merged.drawing_svg_exts = vim.deepcopy(opts.drawing_svg_exts)
  end
  options = merged
  return options
end

---@return table
function M.get()
  return options
end

return M
