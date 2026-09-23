local T = _G.NMTEST
local linkify = require("note-manager.linkify")

T.test("builds a wikilink from text", function()
  T.eq(linkify.link_for("  CPE Bach  "), "[[CPE Bach]]")
  T.eq(linkify.link_for("multi\nline   text"), "[[multi line text]]")
  T.eq(linkify.link_for("Embed", { embed = true }), "![[Embed]]")
  T.falsy(linkify.link_for("   "))
  T.falsy(linkify.link_for(""))
end)

T.test("replaces a range with a link", function()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "hello world" })
  linkify.replace_text(buf, 0, 0, 0, 5, linkify.link_for("hello"))
  T.eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false)[1], "[[hello]] world")

  -- multi-line selection
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one", "two" })
  linkify.replace_text(buf, 0, 0, 1, 3, linkify.link_for("one\ntwo"))
  T.eq(vim.api.nvim_buf_get_lines(buf, 0, -1, false), { "[[one two]]" })

  vim.api.nvim_buf_delete(buf, { force = true })
end)
