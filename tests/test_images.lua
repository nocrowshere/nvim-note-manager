local T = _G.NMTEST
local images = require("note-manager.images")
local config = require("note-manager.config")

local function tmpdir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.system({ "git", "-C", dir, "init", "-q" })
  return dir
end

local function write(dir, rel, lines)
  local path = dir .. "/" .. rel
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(lines, path)
end

local function cleanup(dir)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):find(dir, 1, true) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
end

T.test("is_image matches known image extensions", function()
  T.truthy(images.is_image("a.png"))
  T.truthy(images.is_image("dir/photo.JPG"))
  T.truthy(images.is_image("a.webp"))
  T.falsy(images.is_image("a.md"))
  T.falsy(images.is_image("no-extension"))
  T.falsy(images.is_image(""))
  T.falsy(images.is_image(nil))
end)

T.test("resolve handles relative, vault and size-suffixed image paths", function()
  local dir = tmpdir()
  write(dir, "note.md", { "# Note" })
  write(dir, "pic.png", { "x" })
  write(dir, "attachments/deep.png", { "x" })
  local doc = dir .. "/note.md"

  T.eq(images.resolve(doc, "pic.png", nil), dir .. "/pic.png", "relative to the document")
  T.eq(images.resolve(doc, "pic.png|300", nil), dir .. "/pic.png", "size suffix stripped")
  T.eq(images.resolve(doc, "deep.png", nil), dir .. "/attachments/deep.png", "vault basename search")
  T.eq(images.resolve(doc, "attachments/deep.png", nil), dir .. "/attachments/deep.png", "vault subpath")
  T.eq(images.resolve(doc, "/tmp/abs.png", nil), vim.fn.fnamemodify("/tmp/abs.png", ":p"), "absolute")
  T.truthy(images.resolve(doc, "https://example.com/a.png", nil), "remote kept")

  -- note/heading embeds and non-images are skipped
  T.falsy(images.resolve(doc, "Some Note", nil))
  T.falsy(images.resolve(doc, "Some Note|Display", nil))
  T.falsy(images.resolve(doc, "a.md", nil))

  -- data URIs are decoded to a temp file
  local data = "data:image/png;base64," .. vim.base64.encode("hello")
  local data_path = images.resolve(doc, data, nil)
  T.truthy(data_path and vim.fn.filereadable(data_path) == 1, "data uri written")

  cleanup(dir)
end)

T.test("render_images=false disables resolution", function()
  local dir = tmpdir()
  write(dir, "pic.png", { "x" })
  local doc = dir .. "/note.md"
  write(dir, "note.md", { "# Note" })

  config.get().render_images = false
  local off = images.resolve(doc, "pic.png", nil)
  config.get().render_images = true
  T.falsy(off)

  cleanup(dir)
end)

T.test("find returns nil for a missing image", function()
  local dir = tmpdir()
  write(dir, "note.md", { "# Note" })
  T.falsy(images.find(dir .. "/note.md", "missing.png"))
  cleanup(dir)
end)

T.test("following an image target opens it and does not create a note", function()
  local dir = tmpdir()
  write(dir, "pic.png", { "x" })
  write(dir, "doc.md", { "# Doc", "![[pic.png]]" })

  local links = require("note-manager.links")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/doc.md"))
  vim.api.nvim_win_set_cursor(0, { 2, 2 })

  local opened
  local orig = vim.ui.open
  vim.ui.open = function(path)
    opened = path
    return "test-opener"
  end
  local ok = pcall(links.follow, { root = dir })
  vim.ui.open = orig
  T.truthy(ok, "follow did not error")

  T.eq(opened, dir .. "/pic.png", "image opened")
  T.eq(vim.fn.filereadable(dir .. "/pic.png.md"), 0, "no bogus note created")

  cleanup(dir)
end)
