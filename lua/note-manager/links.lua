-- Obsidian-style [[wikilink]] parsing and navigation.
--
-- Supported forms:
--   [[Note]]  [[Note|Display]]  [[Note#Heading]]  [[Note#Heading|Display]]
--   [[Note#^block-id]]  [[#Heading]]  [[#^block-id]]  [[folder/Note]]  [[Note.md]]
--   ![[Note]] (embeds: the leading ! is ignored)
local M = {}

local function stem(path)
    return (path:gsub("%.[^%.]+$", ""))
end

---Parse the inside of a [[...]] pair (without the brackets).
---@param content string
---@return table { file, file_raw, display, heading, block }
local function parse_content(content)
    local body_raw, display = content:match("^(.-)|(.*)$")
    if not body_raw then
        body_raw = content
    end

    local file_raw, rest = body_raw:match("^([^#]*)#(.*)$")
    if not file_raw then
        file_raw = body_raw
    end

    local heading, block
    if rest then
        rest = vim.trim(rest)
        if rest:sub(1, 1) == "^" then
            block = rest:sub(2)
        elseif rest ~= "" then
            heading = rest
        end
    end

    return {
        file = vim.trim(file_raw),
        file_raw = file_raw,
        body_raw = body_raw,
        has_display = display ~= nil,
        display = display,
        heading = heading,
        block = block,
    }
end

---Byte layout used to render a link as its display text.
---@param link table from links_in_line
---@return table { conceal_start, visible_start, visible_end, end_col, text }
function M.visible_geometry(link)
    local conceal_start = link.start_col - (link.is_embed and 1 or 0)
    local body = link.body_raw or link.file_raw or link.file or ""
    local visible_start, visible_end, text

    if link.has_display and link.display ~= nil and link.display ~= "" then
        visible_start = link.content_start + #body + 1 -- skip the "|"
        visible_end = link.end_col - 2 -- before "]]"
        text = link.display
    else
        visible_start = link.content_start
        visible_end = link.content_start + #body
        text = body
    end

    if visible_end < visible_start then
        visible_end = visible_start
    end

    return {
        conceal_start = conceal_start,
        visible_start = visible_start,
        visible_end = visible_end,
        end_col = link.end_col,
        text = text,
    }
end

---All wikilinks on a line, with byte offsets (0-based, end exclusive) for the
---whole span and for the raw target text.
---@param line string
---@return table[]
function M.links_in_line(line)
    local out = {}
    local init = 1
    while true do
        local s, e = line:find("%[%[", init)
        if not s then
            break
        end
        local s2, e2 = line:find("%]%]", e + 1)
        if not s2 then
            break
        end

        local content_start = e + 1 -- 1-based, just after "[["
        local content_end = s2 - 1 -- 1-based, char before "]]"
        local parsed = parse_content(line:sub(content_start, content_end))
        parsed.start_col = s - 1
        parsed.end_col = e2
        parsed.content_start = content_start - 1
        parsed.content_end = content_end
        parsed.is_embed = s >= 2 and line:sub(s - 1, s - 1) == "!"
        parsed.raw = line:sub(s, e2)

        out[#out + 1] = parsed
        init = e2 + 1
    end
    return out
end

---The link under the cursor (or the only link on the line). nil if none.
---@param bufnr integer|nil
---@return table|nil
function M.link_at_cursor(bufnr)
    bufnr = bufnr or vim.api.nvim_get_current_buf()
    local win = vim.api.nvim_get_current_win()
    local pos = vim.api.nvim_win_get_cursor(win)
    local line = vim.api.nvim_buf_get_lines(bufnr, pos[1] - 1, pos[1], false)[1] or ""
    local links = M.links_in_line(line)
    for _, link in ipairs(links) do
        if pos[2] >= link.start_col and pos[2] <= link.end_col then
            link.lnum = pos[1]
            return link
        end
    end
    if #links == 1 then
        links[1].lnum = pos[1]
        return links[1]
    end
    return nil
end

---Find a heading line. `heading` may be nested ("A#B").
---@param lines string[]
---@param heading string
---@return integer|nil 1-based line number
function M.find_heading(lines, heading)
    local parts = {}
    for part in (heading or ""):gmatch("[^#]+") do
        part = vim.trim(part)
        if part ~= "" then
            parts[#parts + 1] = part:lower()
        end
    end
    if #parts == 0 then
        return nil
    end

    local from, found = 1, nil
    for _, want in ipairs(parts) do
        found = nil
        for i = from, #lines do
            local text = lines[i]:match("^#+%s*(.-)%s*#*%s*$")
            if text and text:lower() == want then
                found = i
                from = i + 1
                break
            end
        end
        if not found then
            return nil
        end
    end
    return found
end

---Find the heading (or block) line for a link within `lines`.
---@param lines string[]
---@param link table
---@return integer|nil 1-based line number
function M.target_line(lines, link)
    if link.block and link.block ~= "" then
        local pat = "%^" .. vim.pesc(link.block)
        for i, line in ipairs(lines) do
            if line:find(pat) then
                return i
            end
        end
        return nil
    end
    if link.heading and link.heading ~= "" then
        return M.find_heading(lines, link.heading)
    end
    return nil
end

---Jump to a link's heading/block within `bufnr` (current buffer when 0/nil).
---@param bufnr integer|nil
---@param link table
function M.jump(bufnr, link)
    if not (link and (link.heading or link.block)) then
        return
    end
    bufnr = (bufnr == nil or bufnr == 0) and vim.api.nvim_get_current_buf() or bufnr
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local lnum = M.target_line(lines, link)
    if lnum then
        vim.api.nvim_win_set_cursor(vim.api.nvim_get_current_win(), { lnum, 0 })
        pcall(vim.cmd, "normal! zz")
    end
end

local function vault_relative(path, root)
    if not root or path:sub(1, #root + 1) ~= root .. "/" then
        return nil
    end
    return path:sub(#root + 2)
end

---Rewrite an ambiguous link's target in the buffer to its vault-relative path,
---keeping any `|display` and `#heading` intact.
---@param bufnr integer
---@param link table
---@param path string chosen file
---@param root string
function M.disambiguate(bufnr, link, path, root)
    if not link.content_start then
        return
    end
    local rel = vault_relative(path, root)
    if not rel then
        return
    end
    local lnum = (link.lnum or vim.api.nvim_win_get_cursor(0)[1]) - 1
    local line = vim.api.nvim_buf_get_lines(bufnr, lnum, lnum + 1, false)[1]
    if not line then
        return
    end
    local start = link.content_start
    local finish = start + #(link.file_raw or link.file)
    if finish > #line then
        return
    end
    vim.api.nvim_buf_set_text(bufnr, lnum, start, lnum, finish, { stem(rel) })
end

local function open_file(path, config)
    local p = vim.fn.fnameescape(path)
    local mode = config.open_in or "edit"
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

---Open a resolved file, then jump to any heading/block in the link. Plain
---opens land back at the last position you were browsing (`"` mark).
function M.open(path, link)
    local config = require("note-manager.config").get()
    open_file(path, config)
    if link and (link.heading or link.block) then
        M.jump(0, link)
    else
        pcall(vim.cmd, 'normal! `"zz')
    end
end

local function pick(candidates, root, on_choose)
    local ok, pickers = pcall(require, "telescope.pickers")
    if not ok then
        vim.ui.select(candidates, {
            prompt = "Multiple notes match:",
            format_item = function(path)
                return vault_relative(path, root) or path
            end,
        }, function(choice)
            if choice then
                on_choose(choice)
            end
        end)
        return
    end

    local finders = require("telescope.finders")
    local conf = require("telescope.config").values
    local actions = require("telescope.actions")
    local action_state = require("telescope.actions.state")

    pickers
        .new({ cwd = root }, {
            prompt_title = "Matching notes",
            finder = finders.new_table({
                results = candidates,
                entry_maker = function(path)
                    local rel = vault_relative(path, root) or path
                    return { value = path, path = path, display = rel, ordinal = rel }
                end,
            }),
            sorter = conf.file_sorter({ cwd = root }),
            previewer = conf.file_previewer({ cwd = root }),
            attach_mappings = function(prompt_bufnr)
                actions.select_default:replace(function()
                    local entry = action_state.get_selected_entry()
                    actions.close(prompt_bufnr)
                    if entry and entry.value then
                        on_choose(entry.value)
                    end
                end)
                return true
            end,
        })
        :find()
end

---Placeholder for note creation. Kept separate so creation can be added later.
---@param target string
---@param root string
function M.create_note(target, root)
    return require("note-manager.notes").create({ name = target, root = root })
end

---Build a resolution context (vault index + current dir) for a buffer.
---@param bufnr integer|nil
---@param root string|nil
---@return table { root, index, current_dir, path }
function M.context(bufnr, root)
    local index = require("note-manager.index")
    bufnr = bufnr or vim.api.nvim_get_current_buf()
    local path = vim.api.nvim_buf_get_name(bufnr)

    if not root then
        local git = require("note-manager.git")
        if path ~= "" then
            local dir = vim.fn.fnamemodify(path, ":h")
            root = git.root(dir) or dir
        else
            root = git.root() or vim.fn.getcwd()
        end
    end

    local _, items = require("note-manager.sources.files").get({ root = root })
    local current_dir
    local rel = vault_relative(path, root)
    if rel then
        current_dir = rel:match("^(.*)/[^/]*$") or ""
    end
    return {
        root = root,
        index = index.build(items),
        current_dir = current_dir,
        path = path,
        items = items,
    }
end

---Follow an already-parsed link (from link_at_cursor / links_in_buffer).
---@param link table
---@param opts table|nil { root, bufnr, create_missing }
function M.follow_link(link, opts)
    opts = opts or {}
    local config = require("note-manager.config").get()
    local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()

    -- Heading/block within the current file.
    if link.file == "" then
        M.jump(bufnr, link)
        return
    end

    -- Images are opened, never resolved/created as notes.
    local images = require("note-manager.images")
    if images.is_image(link.file) then
        local resolved = images.find(vim.api.nvim_buf_get_name(bufnr), link.file)
        if resolved then
            images.open(resolved)
        else
            vim.notify(("note_manager: image not found for [[%s]]"):format(link.file), vim.log.levels.WARN)
        end
        return
    end

    local ctx = M.context(bufnr, opts.root)
    local index = require("note-manager.index")
    local candidates = index.resolve(ctx.index, link.file, ctx.current_dir)
    if #candidates == 0 then
        if opts.create_missing or config.create_missing then
            local created = require("note-manager.notes").create({
                name = link.file,
                root = ctx.root,
                open = false,
            })
            if created then
                M.open(created, link)
            end
        else
            vim.notify(("note_manager: no note found for [[%s]]"):format(link.file), vim.log.levels.WARN)
        end
        return
    end

    if #candidates == 1 then
        M.open(candidates[1], link)
        return
    end

    pick(candidates, ctx.root, function(path)
        M.disambiguate(bufnr, link, path, ctx.root)
        M.open(path, link)
    end)
end

---Follow a wikilink: the one under the cursor, or `opts.target` directly.
---@param opts table|nil { target, root, bufnr, create_missing }
function M.follow(opts)
    opts = opts or {}
    local bufnr = opts.bufnr or vim.api.nvim_get_current_buf()

    local link
    if opts.target and opts.target ~= "" then
        link = parse_content(opts.target)
        link.lnum = vim.api.nvim_win_get_cursor(0)[1]
    else
        link = M.link_at_cursor(bufnr)
    end
    if not link then
        vim.notify("note_manager: no [[link]] under the cursor", vim.log.levels.WARN)
        return
    end

    return M.follow_link(link, opts)
end

---A display string for a link: its display text, or the target as written.
---@param link table
---@return string
function M.link_text(link)
    if link.display and link.display ~= "" then
        return link.display
    end
    return link.body_raw or link.file_raw or link.file or link.raw or ""
end

---All wikilinks in a buffer, each with `lnum`/`col`.
---@param bufnr integer|nil
---@return table[]
function M.links_in_buffer(bufnr)
    bufnr = bufnr or vim.api.nvim_get_current_buf()
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    local out = {}
    for i, line in ipairs(lines) do
        if line:find("[[", 1, true) then
            for _, link in ipairs(M.links_in_line(line)) do
                link.lnum = i
                link.col = link.start_col
                out[#out + 1] = link
            end
        end
    end
    return out
end

return M
