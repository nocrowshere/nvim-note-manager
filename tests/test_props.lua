local T = _G.NMTEST
local props = require("note-manager.props")

local function cleanup(dir)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):find(dir, 1, true) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
end

T.test("conceals the review keys in the frontmatter", function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({
    "---",
    "tags: [x]",
    "due: 2026-01-01",
    "interval: 3",
    "reps: 1",
    "---",
    "# A",
  }, dir .. "/A.md")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/A.md"))
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].filetype = "markdown"

  props.render(buf)
  local marks = vim.api.nvim_buf_get_extmarks(buf, props.namespace(), 0, -1, {})
  T.eq(#marks, 3, "due/interval/reps concealed")

  cleanup(dir)
end)
