local M = {}
local ns = vim.api.nvim_create_namespace "vimtex_auto_par"

local function literal_context(row, col, prefix)
  -- Remove escaped backslashes and percent signs before looking for a comment.
  if prefix:gsub("\\[\\%%]", ""):find "%%" then
    return true
  end
  for _, group in ipairs(require("vimtex.syntax").stack(row + 1, col + 2)) do
    if
      group:match "^texComment"
      or group:match "^texVerbZone"
      or group:match "^texLstZone"
      or group:match "^texMintedZone"
      or group:match "^texMarkdownZone"
    then
      return true
    end
  end
  return false
end

local function split(buf, row, col, line)
  local prefix = line:sub(1, col)
  if literal_context(row, col, prefix) then
    return
  end
  local pos = vim.api.nvim_win_get_cursor(0)
  local cursor = vim.api.nvim_buf_set_extmark(buf, ns, pos[1] - 1, pos[2], {})
  local leading = prefix:match "^[ \t]*"
  local indent = leading
  if
    vim.g.vimtex_indent_enabled ~= 0
    and #vim.g.vimtex_indent_lists > 0
    and vim.fn.match(prefix, [[\C^\s*\\item\>]]) >= 0
  then
    indent = leading
      .. string.rep(" ", require("vimtex.indent.item").width(line))
  end
  local function newline(first, last)
    vim.cmd "undojoin"
    vim.api.nvim_buf_set_text(buf, row, first, row, last, { "", indent })
  end
  -- Edit only adjacent whitespace so marks track the surrounding text.
  local after = col + 4
  if after < #line then
    newline(after, after + #line:sub(after + 1):match "^[ \t]*")
  end
  if prefix ~= leading then
    newline(col - #prefix:match "[ \t]*$", col)
  end
  pos = vim.api.nvim_buf_get_extmark_by_id(buf, ns, cursor, {})
  vim.api.nvim_buf_del_extmark(buf, ns, cursor)
  vim.api.nvim_win_set_cursor(0, { pos[1] + 1, pos[2] })
end

function M.init_buffer(buf, group)
  local pending = {}
  vim.api.nvim_buf_create_user_command(buf, "VimtexAutoParToggle", function()
    local enabled = vim.g.vimtex_auto_par_enabled ~= 1
    vim.g.vimtex_auto_par_enabled = enabled and 1 or 0
    vim.notify("VimTeX auto \\par " .. (enabled and "on" or "off"))
  end, {})

  vim.api.nvim_create_autocmd("InsertCharPre", {
    group = group,
    buffer = buf,
    callback = function()
      if
        vim.v.char ~= "r"
        or vim.g.vimtex_auto_par_enabled ~= 1
        or vim.bo.filetype ~= "tex"
      then
        return
      end
      local pos = vim.api.nvim_win_get_cursor(0)
      local prefix = vim.api.nvim_get_current_line():sub(1, pos[2])
      local slashes = prefix:match "(\\+)pa$"
      if slashes and #slashes % 2 == 1 then
        pending[#pending + 1] =
          vim.api.nvim_buf_set_extmark(buf, ns, pos[1] - 1, pos[2] - 3, {})
      end
    end,
  })
  vim.api.nvim_create_autocmd(
    { "TextChangedI", "TextChangedP", "InsertLeavePre" },
    {
      group = group,
      buffer = buf,
      callback = function(event)
        for i = #pending, 1, -1 do
          local id = pending[i]
          local mark = vim.api.nvim_buf_get_extmark_by_id(buf, ns, id, {})
          local row, col = mark[1], mark[2]
          local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
            or ""
          local cursor = vim.api.nvim_win_get_cursor(0)
          local incomplete = event.event ~= "InsertLeavePre"
            and cursor[1] == row + 1
            and cursor[2] == col + 4
          if not incomplete then
            vim.api.nvim_buf_del_extmark(buf, ns, id)
            table.remove(pending, i)
            if
              vim.g.vimtex_auto_par_enabled == 1
              and line:sub(col + 1, col + 4) == "\\par"
              and not line:sub(col + 5, col + 5):match "[A-Za-z@]"
            then
              split(buf, row, col, line)
            end
          end
        end
      end,
    }
  )
end

return M
