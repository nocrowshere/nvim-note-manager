# note_manager

An Obsidian replacement for Neovim, built one feature at a time.

**v0.1** provides a git-aware, fuzzy Markdown file finder powered by
[telescope.nvim](https://github.com/nvim-telescope/telescope.nvim).

## Features

- Fuzzy-find every Markdown file in the current **git project**, through
  telescope's familiar UI (insert-mode prompt, preview, sorting, mappings).
- Includes **uncommitted work**: tracked-and-modified files and brand-new
  untracked files, while still honouring `.gitignore`.
- Match notes by their YAML frontmatter **aliases** as well as by path.
- Restrict results with `#tag` terms, including subtags like `music/analysis`.
- Follow Obsidian-style `[[wikilinks]]` with `:NoteOpenLink` (and render them
  as their display text).
- Render image embeds (`![[img.png]]`, `![alt](img.png)`) inline with image.nvim.
- Link Excalidraw drawings, with inline auto-render and one command to open the
  editable source.
- Paste a clipboard image as a new attachment with `:NotePasteImage`.
- Find backlinks and unlinked mentions with `:NoteBacklinks`.
- Rename a note and relink every `[[wikilink]]` to it with `:NoteRename`.
- Create new notes from a template with `:NoteNew`.
- Complete `[[links]]` (names, aliases, headings) as you type.
- Complete frontmatter `tags:` from the tags already used in the vault.
- Turn a visual selection into a `[[wikilink]]` with `:NoteLink`.
- Extract a heading section or selection into its own note with `:NoteExtract`.
- Unfold a linked note back in with `:NoteUnfold` (the inverse of extraction).
- Rank recently viewed/edited notes by frecency (`:NoteRecent`), and embed a
  live recent list in a note.
- Breadcrumbs of the `#index` notes a note belongs to, plus a vault-health
  dashboard block.
- `#todo` notes and a consolidated `:NoteTasks` queue for reviews, inline
  checkboxes, open kanban cards, references, and vault maintenance.
- Kanban boards as plain Markdown, with a floating column grid for moving,
  adding, editing and completing cards.
- Cache vault data (aliases, tags, links) in the vault, git-invalidated.
- Open results in the current window, a split, a vsplit, or a tab.

## Requirements

- Neovim **0.10+** (developed and tested against **0.12.4**).
- [telescope.nvim](https://github.com/nvim-telescope/telescope.nvim) and its
  dependency [plenary.nvim](https://github.com/nvim-lua/plenary.nvim).
- `git` on `$PATH` (file discovery). Outside a git repository the plugin falls
  back to a recursive `*.md` scan.
- *Optional:* [image.nvim](https://github.com/3rd/image.nvim) plus ImageMagick
  for inline image rendering (kitty graphics or sixel).
- *Optional:* `wl-clipboard`, `xclip` or `pngpaste` for `:NotePasteImage`.

## Installation

The plugin is a standard Neovim runtime directory. Symlink just the Lua module
into your config, e.g.:

```sh
ln -s /path/to/nvim-note-manager/lua/note-manager \
      ~/.config/nvim/lua/note-manager
```

Touching `~/.config/nvim` is up to you — the plugin itself never writes there.
Make sure telescope.nvim is installed and set up as usual.

Alternatively, put the whole repository root on `runtimepath`; then
`plugin/note-manager.lua` loads at startup and `:NoteFind` exists without
requiring the module first.

## Setup

Call it from your config entry point, `lua/<your>/init.lua`:

```lua
-- Requiring registers :NoteFind.
require("note-manager").setup({
  -- optional overrides, see Configuration
})

vim.keymap.set("n", "<leader>nf", "<cmd>NoteFind<cr>", { desc = "Find notes" })
```

`setup()` is optional (it only applies your configuration). The bare
`require("note-manager")` is what registers the `:NoteFind` command
in a module-only install.

## Usage

Run `:NoteFind` (optionally `:NoteFind ~/vault` to search a specific directory
instead of the current project). Run `:NoteOpenLink` to follow the `[[wikilink]]`
under the cursor, or `:NoteLinks` to pick a link from the current file with
telescope
(previewing the linked note at its heading). Run `:NoteBacklinks` to list (and
jump to) notes that link to or mention the current note. Run `:NoteRename` to
rename the current note (it prompts for the new name) and update every
`[[wikilink]]` that points to it. Run `:NoteNew` to create a note from the
template. Run `:NoteLink` on a visual selection to wrap it as `[[selection]]`.
Run `:NoteExtract` to move a heading section (normal mode) or the visual
selection into its own note.
Run `:NoteMetadata` on a note to print the frontmatter aliases/tags the plugin
parsed (handy when a `#tag` search surprises you).

### Keymaps

The picker **is** telescope, so all of telescope's normal prompt keymaps apply.
A few select actions are wired to the plugin's `open_in` behaviour:

| Key | Action |
| --- | --- |
| `<CR>` | Open the selected file (mode from `open_in`) |
| `<C-x>` | Open in a horizontal split |
| `<C-v>` | Open in a vertical split |
| `<C-h>` | Scroll the preview down |
| `<C-t>` | Scroll the preview up |
| `<Esc>` | Close the picker |

Use telescope's own keys for multi-select, and so on.

## How file discovery works

`git ls-files -z --cached --others --exclude-standard` is used, which returns:

- `--cached` — files tracked by git (including files with uncommitted
  modifications),
- `--others --exclude-standard` — new untracked files that are not ignored.

The result is filtered by extension and by the `exclude` patterns, then handed
to telescope. If the directory is not a git repository, a recursive `*.md`
scan is used instead.

## Aliases (metadata)

Notes with YAML frontmatter aliases can be found by those aliases too:

```markdown
---
aliases:
  - Zettelkasten
  - Card Index
---
```

Searching `card` matches this note, and the results list shows
`zettel-note.md   (Zettelkasten, Card Index)`. Both `aliases` and `alias` keys
are recognised, in block, inline (`[a, b]`), and scalar forms.

Only the frontmatter (first `frontmatter_max_lines` lines, default 60) is read,
so whole files are never scanned for search.

The **display text of links** is searchable too: a note linked as
`[[CPE Bach Sonata Analysis|Form]]` shows up when you search `Form`
(`search_link_aliases`).

## Tags

Restrict the search to notes carrying a frontmatter `tags` entry by typing
`#tag` as a space-separated term:

```
#music/analysis      notes tagged music/analysis (or a subtag)
#music #todo         notes with both tags (ANDed)
#music analysis      a tag filter combined with a text search
```

`#tag` terms are treated as filters, not text, so they aren't fuzzy-matched
against paths. Matching is case-insensitive and **prefix-based**, so `#mus`
matches `music` and `music/analysis` (and `#music` would also match a tag like
`musical`). Multiple `#tags` are ANDed. Only the frontmatter `tags` key is read
(no inline body tags).

### Archiving

Notes you're done with can be hidden from `:NoteFind` and `[[` completion
without leaving the vault: either move them into a folder listed in
`search_hide_dirs` (default `Archive`), or tag them with a tag listed in
`search_hide_tags` (default `relic`). They stay on disk and `[[links]]` to them
still resolve — they're just kept out of the way.

## Links

Obsidian-style `[[wikilinks]]` in your notes are resolved and opened with
`:NoteOpenLink` (put the cursor on the link). Supported forms:

```
[[Note]]                  [[Note|Display]]
[[Note#Heading]]          [[Note#Heading|Display]]
[[Note#^block-id]]        [[#Heading]]        (same file)
[[folder/Note]]           [[Note.md]]         ![[Note]] (embeds)
```

Resolution is case-insensitive and tries, in order: the exact vault path, the
target relative to the current note's folder, a unique basename anywhere in the
vault, then a frontmatter alias.

If several notes share the name, a telescope picker opens and the link is
**rewritten in place** to the chosen path (e.g. `[[Note]]` → `[[sub/Note]]`),
keeping any `|display` and `#heading`. `:NoteOpenLink <name|alias>` resolves a
target directly, without a link under the cursor. Following a link to a missing
note reports a warning for now (note creation is planned).

Suggested mapping:

```lua
vim.keymap.set("n", "<leader>nl", "<cmd>NoteOpenLink<cr>", { desc = "Open link" })
vim.keymap.set("n", "<leader>nL", "<cmd>NoteLinks<cr>", { desc = "Pick a link" })
vim.keymap.set("n", "<leader>nB", "<cmd>NoteBacklinks<cr>", { desc = "Backlinks" })
```

### Backlinks

`:NoteBacklinks` lists notes that reference the current note — both real
`[[links]]` (resolved by name, path or alias) and plain-text **mentions** of the
note's name/aliases. Real links are listed first, and each file appears once
(with a `(+N more)` count when it references the note on several lines). Each
row shows `source:line  [link|mention]  <context>`; the preview shows the source
note at that line, and Enter opens it there. Occurrences inside code (fences and
inline spans) are ignored, and file scans are cached (keyed by mtime/size).

## Cache

Vault-wide data — frontmatter **aliases/tags** and **links** — is cached in
`<vault>/.note-manager/cache.mpack`, and `.note-manager/` is added to the
vault's `.gitignore`. Entries are invalidated with git (the index blob hash for
tracked files, plus `git status` for worktree/untracked changes), so only files
that actually changed are re-read and re-parsed; non-git vaults fall back to
mtime/size. Unlinked-mention lookups are narrowed with ripgrep (falling back to
`git grep`), so backlinks don't scan the whole vault.

Clear it with `:NoteCacheClear` (it rebuilds on next use).

### Rename

`:NoteRename [new-name]` renames the current note (prompting if no name is
given; a `name` stays in the same folder, a `path/name` moves it) and rewrites
every `[[wikilink]]` that resolves to it. Name-style links get the new basename,
path-style links the new path, and `#heading`/`#^block`/`|display` are
preserved. Alias-based links are left alone (the alias still resolves). Tracked
files are moved with `git mv` to keep history.

### New notes

`:NoteNew [name]` creates a note in the current note's folder (a `path/name`
creates subfolders), rendered from the template (`template_dir`/`template`,
default `Templates/Base.md`). Only the **title** and **date of creation** are
filled: `{{title}}`, `{{date}}`, `{{date:FMT}}`, and the Templater forms
`tp.file.creation_date("FMT")` and `tR += \`${title}\`` — other template JS is
ignored. Following a missing `[[link]]` creates the note too (see
`create_missing`).

### Completion

Typing inside `[[…]]` completes note names and frontmatter **aliases** (and the
target note's **headings** after `#`), drawn from the vault index. It uses
Neovim's built-in completion, so it pops up automatically as you type and
`<C-x><C-o>` works too. nvim-cmp users get the same data from the
`note_manager` source:

```lua
-- Once, at startup:
require("cmp").register_source("note_manager",
  require("note-manager.cmp").new())

-- In your cmp setup, add it to the sources:
cmp.setup({ sources = { { name = "note_manager" }, ... } })
```

If cmp is present but doesn't use the `note_manager` source, the built-in popup
is used instead (so completion works either way).

`]]` is left to you (nvim-autopairs already closes `[[`). Disable with
`link_completion = false`.

Frontmatter **tags** are completed as well: while editing a `tags:` block list
(`- tag`), a flow list (`[tag, …]`) or a scalar value, candidates are every tag
already used across the vault. The surrounding `-`/`[`/`,` is left in place.
Disable with `tag_completion = false`.

### Linking a selection

`:NoteLink` wraps the visual selection as `[[selection]]` (whitespace trimmed /
collapsed, so a multi-line selection still yields a single-line link); with no
selection it links the word under the cursor. Suggested mapping:

```lua
vim.keymap.set("x", "<leader>nl", "<cmd>NoteLink<cr>", { desc = "Link selection" })
```

### Extracting

`:NoteExtract` pulls content into a new note:

- **Heading** (normal mode, cursor in a section): creates
  `<Parent File Name> - <Heading>.md` with the section body, removes that body
  from the original, and replaces the heading with a same-level link, e.g.
  `## [[Parent - Harmony|Harmony]]`. Headings inside the moved body are
  re-levelled so they sit under the new note's title (an extracted `## Heading`
  turns its `### Child` into `## Child`). You stay in the original file.
- **Selection** (visual mode): prompts for a name, moves the selection there and
  replaces it with `[[Name]]`. You stay in the original file.

Extracted notes are rendered from the template, with the body inserted at the
`{{content}}` marker — so add that marker to `Templates/Base.md` (between the
title and `## See also`):

```
# <title>

{{content}}

## See also
```

### Unfolding

`:NoteUnfold` is the inverse: with the cursor on a `[[link]]` it pulls the
linked note back into the current file as a heading.

- The heading takes the link's level (an extraction-style
  `## [[Parent - Harmony|Harmony]]` becomes `## Harmony`); an inline link
  becomes a subsection of its enclosing heading.
- If the note follows the template shape, only its `{{content}}` region is
  inserted — frontmatter, the `# title` and `## See also`/`## Reference` are
  dropped; otherwise the whole body (minus frontmatter) is used.
- Headings are re-levelled so they nest under the new heading.
- The source note is deleted (moved back in), so unfolding undoes an
  extraction. You stay in the original file.

## Rendering

Inside vault notes, `[[wikilinks]]` are concealed so only the display text
shows, styled with the `NoteManagerLink` highlight (underline + link colour).
Ordinary markdown links (`[text](url)`) and bare `https://…` URLs are also
underlined/coloured (their URLs stay visible):

```
## [[CPE Bach Sonata Analysis - Form|Form]]   →   ## Form
```

This uses extmarks, so it needs conceal enabled in your config (the plugin does
**not** change it):

```lua
vim.opt.conceallevel = 2
vim.opt.concealcursor = "n"   -- reveal the raw link while inserting
```

Rendering only applies to notes inside the vault/git project, skipping fenced
code. Standard-link detection is treesitter-powered (falling back to a regex
when no markdown parser is available), so links inside code spans/fences are
skipped; bare `https://…` URLs use a small regex. Telescope previews
(`:NoteFind`, `:NoteLinks`, `:NoteBacklinks`) render links the same way.
Override the colour by setting `NoteManagerLink`, or disable with
`render_links = false`.

## Images

Image embeds are drawn inline with [image.nvim](https://github.com/3rd/image.nvim)
(kitty graphics). Both Obsidian embeds and standard Markdown images work:

```
![[diagram.png]]     ![[diagram.png|300]]     ![alt](diagram.png)
```

Give image.nvim note_manager's resolver so `![[…]]` resolves the Obsidian way
(next to the note, then anywhere in the vault):

```lua
{
  "3rd/image.nvim",
  build = false,
  opts = {
    processor = "magick_cli",   -- requires ImageMagick on $PATH
    integrations = {
      markdown = {
        resolve_image_path = function(doc, img, fallback)
          return require("note-manager").image_resolve(doc, img, fallback)
        end,
      },
    },
  },
}
```

- Only image extensions are resolved; note embeds like `![[Some Note]]` keep the
  normal link rendering.
- An Obsidian `|size` suffix (`![[img.png|300]]`) is stripped and ignored
  (use image.nvim's `max_*` options for global sizing).
- Following an image link (`:NoteOpenLink`, or your `<CR>`) opens it — rendered
  by image.nvim when configured, otherwise via `vim.ui.open` — and never creates
  a note.
- The embed is concealed to its file name with the `NoteManagerImage` highlight;
  disable with `render_images = false`.

### Pasting

`:NotePasteImage` writes the image on your clipboard into the vault and inserts
its embed at the cursor. It prompts for a name (or take one as the argument);
`assets/pic` creates `assets/pic.png` and inserts `![[assets/pic.png]]`, and a
typed extension (`shot.jpg`) is kept.

It reads the clipboard with `wl-paste` (Wayland), `xclip` (X11) or `pngpaste`
(macOS), using the first available. By default images go next to the note;
`paste_image_dir` stores them in a vault folder instead, and
`paste_image_command` overrides the reader.

## Drawings (Excalidraw SVG)

The recommended setup is a single SVG file that is both the editable source
and the rendered image. Both `.excalidraw.svg` (the editor's native name) and
plain `.svg` are recognized. It uses the AUR package
[`excalidraw-svg-editor`](https://aur.archlinux.org/packages/excalidraw-svg-editor):

```sh
yay -S excalidraw-svg-editor
# or paru -S excalidraw-svg-editor
```

```lua
require("note-manager").setup({
  drawing_svg_exts = { "excalidraw.svg", "svg" },
  drawing_svg_opener = { "excalidraw-svg-editor", "$source", "--rtsave" },
})
```

Write:

```markdown
![[pravo-horo.svg]]   -- inline render (image.nvim + ImageMagick)
[[pravo-horo.svg]]    -- plain link
```

`:NoteDrawingOpen` / `<leader>ow` runs:

```sh
excalidraw-svg-editor Drawings/pravo-horo.svg --rtsave
```

- Bare names create `Drawings/<name>`; path links use that path.
- `.excalidraw.svg` and `.svg` links use the same editor path.
- The app opens directly on the file; `--rtsave` writes changes in real time.
- No npm, no file dialog, no separate PNG/render step.
- The SVG embeds the Excalidraw scene, so it round-trips.
- SVG rendering needs image.nvim's ImageMagick backend.

### Cursor-only previews

Append `#cursor` to any image embed to render it only while the cursor is on
that line. Unmarked embeds keep the normal always-rendered behaviour:

```markdown
![[pravo-horo.svg]]          -- normal
![[pravo-horo.svg#cursor]]   -- render only on this line
```

This needs the image.nvim hook after image.nvim's own setup:

```lua
config = function(_, opts)
  require("image").setup(opts)
  require("note-manager.image_cursor").setup()
end,
```

The preview is rendered inline by image.nvim; `#cursor` works for PNG/JPEG
images too, not only SVG drawings. It waits for the cursor to rest for
`image_cursor_delay` milliseconds (default 250) before rendering:

```lua
require("note-manager").setup({
  image_cursor_delay = 250,
})
```

Alternative: separate `.excalidraw` source + `.png` render. That uses
`@excalidraw/cli` for rendering and `excalidraw-edit` or the desktop app for
editing:

```lua
require("note-manager").setup({
  drawing_opener = { "excalidraw-edit", "$source" },
  drawing_render_command = { "excalidraw", "render", "$source", "--out", "$render" },
})
```

```sh
npm install -g @excalidraw/cli excalidraw-edit
```

**Excalidraw has no pages.** One `.excalidraw`/`.excalidraw.svg`/`.svg` is one
infinite canvas. Frames are sections, not page selections. Use separate files
for pages:

```markdown
![[attack-1.svg]]
![[attack-2.svg]]
```

For example, in markdown buffers:

```lua
vim.keymap.set("n", "<leader>ow", ":NoteDrawingOpen<CR>",
  { desc = "Open drawing source.", buffer = 0 })
```

## Recent notes

note_manager keeps a **frecency** score per note: every **view** and every
**save** raises it, and it decays with a half-life (7 days by default), so the
notes you use most and most recently rise to the top.

- `:NoteRecent [n]` opens a picker ranked by score (shows score · age · path).
- `:NoteHistoryClear` wipes the history.

Embed a live list in any note with a fenced block — the fences are hidden and
the list is drawn as **virtual lines** (display-only; the note stays portable).
Each row shows the note, its score, and its age; add a number to cap the list:

````
```note-manager-recent 5
```
````

History lives in `<vault>/.note-manager/history.mpack` (local only, gitignored),
and survives renames (`:NoteRename` moves the entry).

## Breadcrumbs & vault health

Each note shows a breadcrumb of the **index** notes that link to it — notes
tagged `#index` — rendered as a virtual line just inside the frontmatter (after
the opening `---`), or at the bottom of the file when there's no frontmatter.
There's no `up` property to maintain; structure is derived from the index links
you already write:

```
↑ In: Analysing Classical Form · Music Papers Index
```

`:NoteMaps` opens a picker of those parent indexes. Notes that aren't in any
index show nothing. A note tagged `no-index` (config `index_exclude_tag`) is
never treated as an index and is never suggested as an auto-hub, even if it
also has `#index`.

A dashboard note can embed a live **tasks and vault-health** block (same
virtual-line treatment as the recent list):

````
```note-manager-health
```
````

The top section counts things to do: reviews due, `#todo` notes, open cards on
the current or linked kanban board(s), inline `- [ ]` tasks, unextracted
references, split candidates and hub candidates. The lower section reports
orphans, notes with no outbound links, broken link targets, untagged and stale
notes, plus **auto-hub candidates** — notes that link to many other notes (image
embeds don't count) and would make good `#index` hubs. `:NoteTasks` turns the
counts into pickers.

## Review (spaced repetition)

Every note is a review candidate (any note is "fleeting"), except those tagged
`#complete`, `#index`, `#reference`, `#kanban`, or `#todo` (config
`review_exclude_tags`). A note with no `due` counts as due now.

- `:NoteReview` opens a picker of up to 10 due notes (oldest first).
- `:NoteRate hard|medium|easy` schedules the current note: sets `due`
  (`today + interval`), `interval`, `reps` in the frontmatter (1 / 3 / 7 days by
  default).
- `:NoteRate complete` adds the `#complete` tag (reject; leaves the queue) and
  clears `#todo`.
- `:NoteTodo` toggles `#todo`: a note still being worked on stays out of review
  until you remove the tag. Adding `#todo` also clears `#complete`.

The scheduling keys (`due`, `interval`, `reps`) are concealed in the editor
(config `hide_review_props`), so the frontmatter stays tidy.

To retire a note for good, `:NoteRemove` deletes the file and purges it from the
cache/history (`:NoteRemove!` skips the confirmation).

**Reference notes** (analyses, literature) are excluded from the queue — tag
them `#reference`, and `#reference/unextracted` while they still need mining.
Find them with `:NoteFind #reference/unextracted`, pull ideas out with
`:NoteExtract`, then drop the marker (`:NoteUntag reference/unextracted`, or
`:NoteRetag reference/unextracted reference`). `:NoteTag` / `:NoteUntag` /
`:NoteRetag` edit the current note's tags and refresh the caches.

**Atomic notes** — `:NoteAtomic [title]` promotes the current note: it renames
it to a claim (you're prompted, defaulting to the current name) and tags it
`#atomic`. Use `:NoteExtract` to split a note into atomic pieces.

## Kanban

Boards are plain Markdown notes tagged `#kanban`; the floating board is a view
over the file, so hand edits and external tools keep working.

```markdown
---
tags: [kanban]
---
# Game Kanban

> Part of [[Game]]

## Backlog

## Todo
- [ ] Ship the demo #ph
    - [ ] fix the crash
- [ ] Write the dialogue #e
- [ ] Triage the crash reports #p

## Doing

## Waiting

## Done
- [x] Set up the project
```

- `##` headings are columns. Any names work — add `## Bugs`, `## Polish`, etc.
- `- [ ]` / `- [x]` are cards; indented checkboxes are subtasks.
- `#e` = easy (good when tired), `#h` = hard/long; neither = normal.
- `#p` = priority. Priority cards always sit at the top of their column; the
  next board edit writes that order.
- Tags combine: `#pe`, `#ph`, `#hp`, `#ep` (priority + effort, either order),
  or use them separately (`#p #e`).
- The board view hides the `#p`/`#e`/`#h` tags; the task text carries the
  meaning instead: easy = blue, hard = amber, priority = bold, priority-only =
  bold red. Combined priority/effort tags get the effort colour plus bold.
  The markdown keeps the tags, and `e`/`o` show them. Set
  `kanban_hide_tags = false` to show the tags in the board. Override
  `NoteKanbanTextEasy`, `NoteKanbanTextHard`, `NoteKanbanTextPriority`, and
  `NoteKanbanTextBold` to adjust the colours.
- A card linking a child board (`[[Child Board]]`) shows roll-up progress.
- The back-link and everything before the first column heading are preserved
  when the board is rewritten.

### Commands

- `:NoteKanban` — open the board for the current note: a linked `#kanban` note,
  else the nearest `Kanban.md`, else a picker of boards.
- `:NoteKanbanNew [name]` — create `<Note> Kanban.md` next to the note (or
  `<name>.md`), link both ways, and open it. The `[[Board]]` link goes at the
  cursor, or as a bullet under a `## Tasks` / `## Kanban` heading.
- `:NoteKanbanChild [name]` — with the cursor on a card, create a child board
  (default `<card> Kanban.md`) next to the parent and replace the card with a
  link to it.

For example, in markdown buffers:

```lua
vim.keymap.set("n", "<leader>ok", ":NoteKanban<CR>",
  { desc = "Open kanban board.", buffer = 0 })
```

### Board keys

| Key | Action |
| --- | --- |
| `j` / `k` | previous / next column |
| `h` / `t` | next / previous card |
| `J` / `K` | move card left / right |
| `H` / `T` | move card down / up |
| `n` | toggle done |
| `a` / `e` / `d` | add / edit / delete card |
| `c` | create a child board from the card |
| `s` | card subtasks (popup) |
| `o` | open the board file at the card |
| `x` | tired mode (dim hard cards, highlight `#e`) |
| `R` | reload from disk |
| `q` / `<Esc>` | close |
| `?` | help |

`s` on a card opens its inline subtasks in a small popup: `j`/`k` or `h`/`t`
move, `n` toggles, `a` adds, `e` edits, `d` deletes, and `q` closes. Changes
save immediately and the card's `done/total` updates. `o` still opens the
markdown for full editing.

Moving a card into the `Done` column marks it done; moving out clears it.
Every board action saves immediately. Boards are excluded from review
(`review_exclude_tags` includes `kanban`). For work categories, keep state
columns and tag cards `#bug` / `#polish`, or use category columns — both work.

## Tasks & reminders

`#todo` is a note-level “still being worked on” status. It removes the note from
review and puts it in the task queue; remove the tag when the note is finished.
`:NoteTodo` toggles it. `:NoteRate complete` clears it and adds `#complete`.

`:NoteTasks` opens the actionable queue. It has a category menu with counts, and
accepts a category argument to jump straight there:

```vim
:NoteTasks
:NoteTasks todo
:NoteTasks kanban
:NoteTasks broken
```

Categories:

- Reviews due (`:NoteReview`)
- Todo notes
- Kanban open cards — **only the current board, or the board linked from the
  current note**. It never aggregates every board. If a note links several
  boards, you choose among those linked boards.
- Inline `- [ ]` tasks in ordinary notes (code fences and kanban board files are
  skipped)
- Unextracted references
- Split candidates
- Hub candidates
- Broken links
- Orphans, unplaced, untagged, no-outbound, stale

The `note-manager-health` block shows the same counts (see
[Breadcrumbs & vault health](#breadcrumbs--vault-health)); selecting an item in
`:NoteTasks` opens the note, the task line, or the kanban board at the card.

## Configuration

```lua
require("note-manager").setup({
  root = nil,                              -- nil = auto-detect git root
  extensions = { "md", "markdown" },
  exclude = { "%.git/", "%.obsidian/" },   -- Lua patterns vs relative path
  include_ignored = false,                 -- also list .gitignore'd files
  open_in = "edit",                        -- "edit" | "split" | "vsplit" | "tab"

  search_aliases = true,                   -- match frontmatter aliases too
  alias_keys = { "aliases", "alias" },     -- frontmatter keys treated as aliases
  search_tags = true,                      -- allow `#tag` restrictions
  tag_keys = { "tags", "tag" },            -- frontmatter keys treated as tags
  tag_completion = true,                   -- complete frontmatter tags from the vault
  frontmatter_max_lines = 60,              -- lines read when scanning frontmatter
  show_aliases = true,                     -- show aliases next to the path
  search_link_aliases = true,              -- also match [[Target|Display]] display text
  search_hide_dirs = { "Archive" },        -- folders hidden from :NoteFind/completion
  search_hide_tags = { "relic" },          -- tags hidden from :NoteFind/completion
  link_extension = ".md",                  -- extension for created notes
  create_missing = true,                   -- create a note when following a missing link
  template_dir = "Templates",              -- templates folder (searched upward from the note)
  template = "Base",                       -- default template name
  date_format = "DD:MM:YYYY",              -- date format for {{date}}
  render_links = true,                     -- conceal [[links]] to their display text
  link_highlight = "NoteManagerLink",      -- highlight group for rendered links
  render_images = true,                    -- render image embeds via image.nvim
  image_extensions = { "png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "avif", "tiff" },
  image_highlight = "NoteManagerImage",    -- highlight group for image embeds
  image_opener = nil,                      -- command/function to open images
  paste_image_extension = "png",           -- extension for pasted clipboard images
  paste_image_dir = nil,                   -- vault folder for pasted images (nil = beside the note)
  paste_image_command = nil,               -- override the clipboard reader, e.g. { "wl-paste", "--type", "image/png" }
  drawing_dir = "Drawings",                -- drawing sources/renders, per drawing
  drawing_source_exts = { "excalidraw" },  -- editable source extensions
  drawing_render_ext = "png",              -- rendered image extension
  drawing_opener = nil,                    -- command/function; default excalidraw-edit or vim.ui.open
  drawing_render_command = nil,            -- command/function; default `excalidraw render`
  drawing_auto_render = true,              -- render stale sources when the image is used
  drawing_render_on_focus = true,          -- reload after returning from the editor
  drawing_svg_exts = { "excalidraw.svg", "svg" }, -- single-file drawings
  drawing_svg_opener = nil,                -- default excalidraw-svg-editor ... --rtsave
  image_cursor_delay = 250,                -- ms before rendering #cursor embeds
  link_completion = true,                  -- complete names/aliases/headings in [[...]]
  history = true,                          -- frecency history of viewed/edited notes
  history_halflife_days = 7,               -- score half-life
  history_view_weight = 1,                 -- score added per view
  history_edit_weight = 2,                 -- score added per save
  recent_limit = 50,                       -- default :NoteRecent size
  dashboards = true,                       -- render `note-manager-recent` blocks
  recent_block_marker = "note-manager-recent",
  recent_block_limit = 20,                 -- entries shown in the block
  breadcrumbs = true,                      -- parent #index breadcrumb above line 1
  index_tag = "index",                     -- tag marking index/hub notes
  index_exclude_tag = "no-index",          -- tag that opts a note out of being an index
  breadcrumb_label = "In:",                -- breadcrumb prefix
  health_block_marker = "note-manager-health",
  auto_hub_min_links = 8,                  -- auto-hub candidate threshold
  health_top = 5,                          -- auto-hub candidates shown
  stale_days = 90,                         -- "stale" = untouched this many days
  review = true,                           -- spaced-repetition review queue
  review_picker_limit = 10,                -- notes shown in :NoteReview
  review_exclude_tags = { "complete", "index", "reference", "kanban", "todo" },
  todo_tag = "todo",                       -- in-progress notes stay out of review
  review_intervals = { hard = 1, medium = 3, easy = 7 },  -- days
  hide_review_props = true,                -- conceal due/interval/reps
  atomic_tag = "atomic",                   -- tag added by :NoteAtomic
  reference_marker = "reference/unextracted",  -- unextracted reference tag
  split_min_bytes = 4000,                  -- notes this big are split candidates
  kanban_tag = "kanban",                   -- tag marking a kanban board
  kanban_columns = { "Backlog", "Todo", "Doing", "Waiting", "Done" },
  kanban_heading_level = 2,                -- heading level used for columns
  kanban_done_column = "Done",             -- moving here marks a card done
  kanban_hide_tags = true,                 -- hide #p/#e/#h in the board view

  -- Extra options merged into telescope's pickers.new({ ... }).
  telescope = {
    -- layout_strategy = "horizontal",
    -- sorting_strategy = "ascending",
  },
})
```

### API

- `require("note-manager").setup(opts)` — configure the plugin.
- `require("note-manager").find_files(opts)` — open the finder.
  `opts` may contain `root` (search a directory instead of the project),
  `title`, `open_in`, and `telescope`.
- `require("note-manager").open_link(opts)` — follow a `[[wikilink]]`.
  `opts` may contain `target` (resolve a name/alias directly) and `root`.
- `require("note-manager").new_note(opts)` — create a note from the
  template. `opts` may contain `name`, `template`, and `root`.
- `require("note-manager").rename(opts)` — rename a note and relink.
  `opts` may contain `new_name`, `path`, and `root`.
- `require("note-manager").backlinks(opts)` — pick backlinks.
- `require("note-manager").image_resolve(doc, img, fallback)` — the
  `resolve_image_path` for image.nvim's markdown integration.
- `require("note-manager").paste_image(opts)` — paste a clipboard
  image and insert its embed. `opts` may contain `name`, `dir`, and `command`.
- `require("note-manager").kanban(opts)` — open the current note's
  board (or the board picker).
- `require("note-manager").kanban_new(opts)` — create and open a
  board; `opts.name` overrides the default `<Note> Kanban`.
- `require("note-manager").kanban_child(opts)` — create a child board
  from the cursor card (or the current card in the open board); `opts.name`
  overrides the default `<card> Kanban`.
- `require("note-manager").todo(opts)` — toggle the todo tag on a
  note.
- `require("note-manager").tasks(opts)` — open the task queue;
  `opts.kind` selects a category directly (e.g. `"todo"`, `"kanban"`,
  `"broken"`).
- `require("note-manager").drawing_open(opts)` — open/create the
  drawing source under the cursor or `opts.name`.
- `require("note-manager").drawing_render(opts)` — force-render the
  drawing under the cursor.
- `require("note-manager").debug_metadata(path)` — show parsed
  frontmatter aliases/tags.

## Tests

Headless, dependency-free:

```sh
tests/run.sh
```

Covers git discovery (tracked / modified / untracked / ignored / extension /
exclude) and the telescope integration (stubbed, so telescope need not be
installed).

## Roadmap

- `[[wikilinks]]` with completion and navigation
- Backlinks and tags
- Daily notes
- Graph view
