local this = debug.getinfo(1, "S").source:sub(2)
local testdir = vim.fn.fnamemodify(this, ":h")
local root = vim.fn.fnamemodify(testdir, ":h")

vim.cmd("set runtimepath^=" .. vim.fn.fnameescape(root))

_G.NMTEST = dofile(testdir .. "/framework.lua")

dofile(testdir .. "/test_git.lua")
dofile(testdir .. "/test_cache.lua")
dofile(testdir .. "/test_metadata.lua")
dofile(testdir .. "/test_tags.lua")
dofile(testdir .. "/test_links.lua")
dofile(testdir .. "/test_backlinks.lua")
dofile(testdir .. "/test_rename.lua")
dofile(testdir .. "/test_notes.lua")
dofile(testdir .. "/test_complete.lua")
dofile(testdir .. "/test_link_aliases.lua")
dofile(testdir .. "/test_linkify.lua")
dofile(testdir .. "/test_extract.lua")
dofile(testdir .. "/test_unfold.lua")
dofile(testdir .. "/test_images.lua")
dofile(testdir .. "/test_paste.lua")
dofile(testdir .. "/test_history.lua")
dofile(testdir .. "/test_dashboard.lua")
dofile(testdir .. "/test_maps.lua")
dofile(testdir .. "/test_health.lua")
dofile(testdir .. "/test_breadcrumb.lua")
dofile(testdir .. "/test_frontmatter.lua")
dofile(testdir .. "/test_review.lua")
dofile(testdir .. "/test_props.lua")
dofile(testdir .. "/test_remove.lua")
dofile(testdir .. "/test_atomic.lua")
dofile(testdir .. "/test_kanban.lua")
dofile(testdir .. "/test_tasks.lua")
dofile(testdir .. "/test_drawings.lua")
dofile(testdir .. "/test_image_cursor.lua")
dofile(testdir .. "/test_telescope.lua")

local ok = _G.NMTEST.run()

-- Remove the scratch repo created by the git tests.
vim.fn.delete(root .. "/.tmp-tests", "rf")

if ok then
  vim.cmd("qa!")
else
  vim.cmd("cquit 1")
end
