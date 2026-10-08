-- Telescope integration: a git-aware Markdown file finder.
--
-- File discovery lives in sources/files.lua (tracked + uncommitted files,
-- honouring .gitignore); this module only presents the results with
-- telescope.nvim.
local M = {}

local tags = require("note-manager.tags")
local sources = require("note-manager.sources.files")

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
    pcall(vim.cmd, 'normal! `"zz')
end

---Open the finder.
---@param root string project root (used as telescope cwd)
---@param items table[] items from sources/files.lua
---@param opts table|nil { title, open_in, telescope }
function M.find_files(root, items, opts)
    opts = opts or {}

    local ok, pickers = pcall(require, "telescope.pickers")
    if not ok then
        vim.notify("note_manager: telescope.nvim is required for :NoteFind", vim.log.levels.ERROR)
        return
    end

    local finders = require("telescope.finders")
    local conf = require("telescope.config").values
    local actions = require("telescope.actions")
    local action_state = require("telescope.actions.state")
    local config = require("note-manager.config").get()

    local function relative(path)
        if path:sub(1, #root + 1) == root .. "/" then
            return path:sub(#root + 2)
        end
        return path
    end

    local results = {}
    for _, item in ipairs(items) do
        local rel = item.data.rel or relative(item.data.path)
        if not sources.hidden(rel, item.data.tags) then
            results[#results + 1] = {
                path = item.data.path,
                rel = rel,
                aliases = item.data.aliases or {},
                tags = item.data.tags or {},
                link_aliases = item.data.link_aliases or {},
            }
        end
    end
    if #results == 0 then
        vim.notify("note_manager: no markdown files found", vim.log.levels.WARN)
        return
    end

    local telescope_opts = vim.tbl_deep_extend("force", { cwd = root }, config.telescope or {}, opts.telescope or {})
    local default_mode = opts.open_in or config.open_in or "edit"

    local function select_in(mode)
        return function(prompt_bufnr)
            local entry = action_state.get_selected_entry()
            actions.close(prompt_bufnr)
            if entry and entry.value then
                open(entry.value, mode)
            end
        end
    end

    -- Tag filtering happens in telescope's `filter_function` (which always
    -- receives the entry), and the tag-stripped prompt is handed on for normal
    -- text scoring + match highlighting.
    local base_sorter = conf.file_sorter(telescope_opts)

    -- Disable telescope's `discard` cache: our filtering is derived from the
    -- prompt on every keystroke, and re-scoring is cheap; this avoids any
    -- staleness when tag filters change across prompts.
    base_sorter.discard = false

    local cached_prompt, cached_text, cached_filters
    local function parse_prompt(prompt)
        if prompt ~= cached_prompt then
            cached_prompt = prompt
            cached_text, cached_filters = tags.parse_query(prompt)
        end
        return cached_text, cached_filters
    end

    local base_filter = base_sorter.filter_function
    base_sorter.filter_function = function(self, prompt, entry, cb_add, cb_filter)
        local text, filters = parse_prompt(prompt)
        if not tags.matches(entry and entry.tags or {}, filters) then
            return -1, prompt -- telescope's FILTERED sentinel
        end
        if base_filter then
            local filter_score, new_prompt = base_filter(self, text, entry, cb_add, cb_filter)
            if filter_score == -1 then
                return -1, new_prompt
            end
            return filter_score, new_prompt or text
        end
        return 0, text
    end

    local base_highlighter = base_sorter.highlighter
    if base_highlighter then
        base_sorter.highlighter = function(self, prompt, display)
            local text = parse_prompt(prompt)
            return base_highlighter(self, text, display)
        end
    end

    pickers
        .new(telescope_opts, {
            prompt_title = opts.title or "Markdown Files",
            finder = finders.new_table({
                results = results,
                entry_maker = function(entry)
                    local rel = entry.rel
                    local aliases = entry.aliases or {}
                    local link_aliases = entry.link_aliases or {}

                    -- Searchable text: path first, then frontmatter aliases, then the
                    -- display text of links that point at this note.
                    local extra = {}
                    for _, a in ipairs(aliases) do
                        extra[#extra + 1] = a
                    end
                    for _, a in ipairs(link_aliases) do
                        extra[#extra + 1] = a
                    end
                    local ordinal = rel
                    if #extra > 0 then
                        ordinal = rel .. " " .. table.concat(extra, " ")
                    end

                    local display = rel
                    if config.show_aliases and #aliases > 0 then
                        display = rel .. "   (" .. table.concat(aliases, ", ") .. ")"
                    end

                    return {
                        value = entry.path,
                        path = entry.path,
                        display = display,
                        ordinal = ordinal,
                        aliases = aliases,
                        tags = entry.tags or {},
                    }
                end,
            }),
            sorter = base_sorter,
            previewer = require("note-manager.preview").note_previewer(telescope_opts)
                or conf.file_previewer(telescope_opts),
            attach_mappings = function(prompt_bufnr, map)
                actions.select_default:replace(select_in(default_mode))
                actions.select_horizontal:replace(select_in("split"))
                actions.select_vertical:replace(select_in("vsplit"))

                -- <C-h> / <C-t> scroll the preview (C-h down, C-t up). This also
                -- displaces telescope's default <C-t> "open in tab" mapping.
                local function bind(lhs, action)
                    if map then
                        map("i", lhs, action)
                    else
                        vim.keymap.set("i", lhs, action, {
                            buffer = prompt_bufnr,
                            nowait = true,
                            silent = true,
                        })
                    end
                end
                bind("<C-h>", actions.preview_scrolling_down)
                bind("<C-t>", actions.preview_scrolling_up)

                return true
            end,
        })
        :find()
end

return M
