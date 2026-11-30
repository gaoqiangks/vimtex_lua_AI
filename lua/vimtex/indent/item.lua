local M = {}

-- Include the label and all following whitespace in the hanging indent.
local marker = [=[\C^\s*\\item\>\s*\%(\[[^]]*\]\s*\)\?]=]

function M.width(line)
  local width = vim.g.vimtex_indent_item_continuation
  if width ~= "text" then
    return width < 0 and vim.fn.shiftwidth() or width
  end
  local prefix = vim.fn.matchstr(line, marker)
  local leading = prefix:match "^[ \t]*"
  -- An item with no body on its first line gets the usual separating space.
  if prefix == line and not prefix:match "[ \t]$" then
    prefix = prefix .. " "
  end
  return vim.fn.strdisplaywidth(prefix) - vim.fn.strdisplaywidth(leading)
end

return M
