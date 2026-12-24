-- Read citations and bibliography declarations together. The ordinary TeX
-- parser works from disk, while an export should also see unsaved chapters.
local tex = require "vimtex.parser.tex"
local M = {}

local literal = {
  verbatim = true,
  Verbatim = true,
  lstlisting = true,
  minted = true,
  comment = true,
  filecontents = true,
}

local function argument(text, pos)
  pos = text:match("^%s*()", pos)
  while true do
    local suffix = text:match("^%b[]%s*()", pos)
      or text:match("^%b()%s*()", pos)
      or text:match("^%b<>%s*()", pos)
    if not suffix then
      break
    end
    pos = suffix
  end
  local value, after = text:match("^(%b{})()", pos)
  if value then
    return vim.trim(value:sub(2, -2)), after
  end
end

local function source(file)
  local buf = vim.fn.bufnr(file)
  local lines
  local modified = buf > 0 and vim.bo[buf].modified
  if modified then
    lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  else
    lines = vim.fn.readfile(file)
  end
  -- Remove unescaped comments before parsing arguments split across lines.
  for i, line in ipairs(lines) do
    local pos = 1
    while true do
      local at = line:find("%", pos, true)
      if not at then
        break
      end
      local slashes = line:sub(1, at - 1):match "\\*$"
      if #slashes % 2 == 0 then
        lines[i] = line:sub(1, at - 1)
        break
      end
      pos = at + 1
    end
  end
  return table.concat(lines, "\n"), modified
end

-- A current .aux contains the keys after TeX macro expansion, including
-- conditional citations. Never rely on it after editing a source file.
local function compiled_keys(aux)
  local keys = {}
  for _, line in ipairs(require("vimtex.parser.auxiliary").parse(aux)) do
    local list = line:match "^\\citation{([^}]+)}"
      or line:match "^\\abx@aux@cite{%d+}{([^}]+)}"
    if list then
      for key in list:gmatch "[^,%s]+" do
        keys[key] = true
      end
    elseif line:match "^\\abx@aux@nociteall" then
      keys["*"] = true
    end
  end
  return next(keys) and keys
end

local function older(file, stat)
  local source_stat = vim.uv.fs_stat(file)
  if not source_stat then
    return false
  end
  local a, b = source_stat.mtime, stat.mtime
  return a.sec < b.sec or (a.sec == b.sec and a.nsec < b.nsec)
end

function M.collect(project)
  local cited, resources, seen = {}, {}, {}
  local matches = require("vimtex.re").cached_match()
  local cite = [[\v^%(]] .. vim.g["vimtex#re#cite_cmd"] .. ")$"
  local bib = [[\v^%(]]
    .. table.concat(vim.g.vimtex_bibliography_commands, "|")
    .. ")$"
  local include = vim.g["vimtex#re#tex_input"]
  local aux = project.compiler and project.compiler.get_file "aux"
  if not aux or aux == "" then
    aux = project.tex:gsub("%.[^.]+$", ".aux")
  end
  local stamp = vim.uv.fs_stat(aux)

  local function scan(file, root)
    local path = vim.fn.resolve(vim.fn.fnamemodify(file, ":p"))
    if seen[path] then
      return
    end
    seen[path] = true
    local text, modified = source(file)
    if stamp and (modified or not older(file, stamp)) then
      stamp = nil
    end
    local pos = 1
    while true do
      local start = text:find("\\", pos, true)
      if not start then
        break
      end
      local name, after = text:match("^\\([%a@]+)%*?()", start)
      pos = after or start + 2
      if name == "endinput" then
        break
      end
      if name == "verb" or name == "lstinline" then
        local stop = text:find(text:sub(pos, pos), pos + 1, true)
        if stop then
          pos = stop + 1
        end
      elseif name == "begin" or name == "end" then
        local env, last = argument(text, pos)
        if name == "end" and env == "document" then
          break
        end
        if name == "begin" and env and literal[env:gsub("%*$", "")] then
          local _, stop = text:find("\\end{" .. env .. "}", last, true)
          if not stop then
            break
          end
          pos = stop + 1
        end
      elseif
        name
        and name ~= "citestyle"
        and name ~= "setcitestyle"
        and name ~= "newcites"
        and matches(name, cite)
      then
        if name:match "^[fh].*cquote$" then
          local _, last = argument(text, pos)
          pos = last or pos
        end
        repeat
          local list, last = argument(text, pos)
          if not list then
            break
          end
          for key in list:gmatch "[^,%s]+" do
            if not key:find "[#\\]" then
              cited[key] = true
            end
          end
          pos = last
        until not name:match "cites$" and name ~= "Cites"
      elseif name and matches(name, bib) then
        local list, last = argument(text, pos)
        if list then
          for item in list:gmatch "[^,]+" do
            local ref = vim
              .trim(item)
              :gsub('^"(.*)"$', "%1")
              :gsub("\\jobname", function()
                return project.name
              end)
            resources[#resources + 1] = ref
          end
          pos = last
        end
      elseif name then
        local input, last = text:match("^(\\%a+%*?%s*%b{})()", start)
        if not input and name == "input" then
          local file_name, finish = text:match("^%s*([^%s{}\\]+)()", pos)
          if file_name then
            input, last = "\\input{" .. file_name .. "}", finish
          end
        end
        if input and not matches(input, include) then
          -- \import and its variants split directory and filename.
          local second, finish = text:match("^%s*(%b{})()", last)
          if second then
            input, last = input .. second, finish
          end
        end
        if
          input
          and matches(input, include)
          and not input:find("#", 1, true)
        then
          local child = tex.input_parser(input, file, root)
          scan(child.file, child.new_root)
          pos = last
        end
      end
    end
  end

  scan(project.tex, project.root)
  return (stamp and compiled_keys(aux)) or cited, resources
end

return M
