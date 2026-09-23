-- Minimal test framework (no external dependencies).
local T = { cases = {}, passed = 0, failed = 0 }

function T.test(name, fn)
  T.cases[#T.cases + 1] = { name = name, fn = fn }
end

function T.eq(actual, expected, msg)
  if not vim.deep_equal(actual, expected) then
    error(string.format(
      "%s\n  expected: %s\n  actual:   %s",
      msg or "values differ",
      vim.inspect(expected),
      vim.inspect(actual)
    ), 2)
  end
end

function T.truthy(v, msg)
  if not v then
    error(msg or "expected truthy value", 2)
  end
end

function T.falsy(v, msg)
  if v then
    error(msg or "expected falsy value", 2)
  end
end

function T.run()
  for _, case in ipairs(T.cases) do
    local ok, err = xpcall(case.fn, debug.traceback)
    if ok then
      T.passed = T.passed + 1
      io.write(string.format("  ok   %s\n", case.name))
    else
      T.failed = T.failed + 1
      io.write(string.format("  FAIL %s\n%s\n", case.name, err))
    end
  end
  io.write(string.format("\n%d passed, %d failed, %d total\n", T.passed, T.failed, #T.cases))
  return T.failed == 0
end

return T
