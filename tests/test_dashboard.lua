local T = _G.NMTEST
local dashboard = require("note-manager.dashboard")
local history = require("note-manager.history")

local function cleanup(dir)
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_valid(b) and vim.api.nvim_buf_get_name(b):find(dir, 1, true) then
      pcall(vim.api.nvim_buf_delete, b, { force = true })
    end
  end
  vim.fn.delete(dir, "rf")
end

T.test("renders a note-manager-recent block as virtual lines", function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ "# Dash", "```note-manager-recent", "```", "after" }, dir .. "/Dash.md")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Dash.md"))
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].filetype = "markdown"

  -- Reset after the BufEnter autocmd may have recorded a view for this note.
  history.clear(dir)
  history.record(dir, "A.md", "view", os.time())

  dashboard.render(buf)

  local marks = vim.api.nvim_buf_get_extmarks(buf, dashboard.namespace(), 0, -1, { details = true })
  local virt, concealed = nil, 0
  for _, m in ipairs(marks) do
    if m[4] and m[4].virt_lines then
      virt = m[4].virt_lines
    end
    if m[4] and m[4].conceal ~= nil then
      concealed = concealed + 1
    end
  end

  T.truthy(virt, "virtual lines rendered")
  T.eq(#virt, 1, "one entry")
  local text, score = "", nil
  for _, chunk in ipairs(virt[1]) do
    text = text .. chunk[1]
    if chunk[2] == "Number" then
      score = chunk[1]
    end
  end
  T.truthy(text:find("A", 1, true), "entry name shown")
  T.truthy(score, "score shown")
  T.truthy(tonumber(score) and tonumber(score) > 0, "score is a positive number")
  T.truthy(concealed >= 2, "fences concealed")

  cleanup(dir)
end)

T.test("note-manager-recent honours a limit in the fence", function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ "# Dash", "```note-manager-recent 2", "```" }, dir .. "/Dash.md")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Dash.md"))
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].filetype = "markdown"

  history.clear(dir)
  local t = os.time()
  history.record(dir, "A.md", "view", t)
  history.record(dir, "B.md", "view", t + 1)
  history.record(dir, "C.md", "view", t + 2)

  dashboard.render(buf)

  local virt
  for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, dashboard.namespace(), 0, -1, { details = true })) do
    if m[4] and m[4].virt_lines then
      virt = m[4].virt_lines
    end
  end
  T.truthy(virt, "virtual lines rendered")
  T.eq(#virt, 2, "limit 2 respected")

  cleanup(dir)
end)

T.test("no marker means no rendering", function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ "# Plain", "text" }, dir .. "/Plain.md")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Plain.md"))
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].filetype = "markdown"

  dashboard.render(buf)
  T.eq(#vim.api.nvim_buf_get_extmarks(buf, dashboard.namespace(), 0, -1, {}), 0)

  cleanup(dir)
end)

T.test("renders a note-manager-health block", function()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile({ "# Dash", "```note-manager-health", "```" }, dir .. "/Dash.md")
  vim.cmd("edit " .. vim.fn.fnameescape(dir .. "/Dash.md"))
  local buf = vim.api.nvim_get_current_buf()
  vim.bo[buf].filetype = "markdown"

  dashboard.render(buf)

  local marks = vim.api.nvim_buf_get_extmarks(buf, dashboard.namespace(), 0, -1, { details = true })
  local virt
  for _, m in ipairs(marks) do
    if m[4] and m[4].virt_lines then
      virt = m[4].virt_lines
    end
  end
  T.truthy(virt, "health virtual lines rendered")
  local text = ""
  for _, line in ipairs(virt) do
    for _, chunk in ipairs(line) do
      text = text .. chunk[1]
    end
    text = text .. "\n"
  end
  T.truthy(text:find("Things to do", 1, true), "shows the task header")
  T.truthy(text:find("Vault health", 1, true), "shows the health header")

  cleanup(dir)
end)
