local M = {}

local cache = require "vimtex.cache"
local label_types = require "vimtex.parser.label_types"
local paths = require "vimtex.paths"
local tex = require "vimtex.parser.tex"
local util = require "vimtex.util"

local function input_line_parser(line, source)
  local file = line:match "\\@input{([^}]+)}" or ""
  file = file:gsub("%.aux", "", 1)
  file = file:gsub('^[%s"]*', ""):gsub('[%s"]*$', "") .. ".aux"
  if not paths.is_abs(file) then
    file = vim.fn.fnamemodify(source, ":p:h") .. "/" .. file
  end
  return file
end

local function file_stamp(file)
  local stat = vim.uv.fs_stat(file)
  return stat
      and table.concat({ stat.size, stat.mtime.sec, stat.mtime.nsec }, ":")
    or "missing"
end

local function parse_recursive(file, parsed)
  if parsed[file] then
    return {}
  end
  parsed[file] = file_stamp(file)
  local content, readable = util.readfile(file)
  if not readable then
    return {}
  end
  local lines = {}
  for _, line in ipairs(content) do
    lines[#lines + 1] = line
    if line:find("\\@input{", 1, true) then
      vim.list_extend(
        lines,
        parse_recursive(input_line_parser(line, file), parsed)
      )
    end
  end
  return lines
end

function M.parse(file)
  return parse_recursive(file, {})
end

local function parse_number(tree)
  if type(tree) == "table" then
    if #tree == 0 then
      return "-"
    end
    return parse_number(tree[#tree == 1 and 1 or 2])
  end
  local matches =
    vim.fn.matchlist(tree, [[\v(^|.*\s)((\u|\d+)(\.\d+)*\S?)($|\s.*)]])
  return #matches > 3 and matches[3] or "-"
end

local function parse_labels(file)
  local labels, stamps = {}, {}
  local lines = parse_recursive(file, stamps)
  local cref = {}
  for _, line in ipairs(lines) do
    local word, kind = line:match "^\\newlabel{([^}]+)@cref}{{%[([^%]]+)%]"
    if word then
      cref[word] = kind
    end
  end
  for _, original in ipairs(lines) do
    if
      original:find("\\newlabel{", 1, true)
      and not original:find("@cref", 1, true)
      and not original:find("sub@", 1, true)
      and not original:find "tocindent%-?%d"
    then
      local tree = util.tex2tree(util.tex2unicode(original))
      if #tree >= 2 then
        local name_tree = tree[2]
        local name = type(name_tree) == "table" and (name_tree[1] or "") or ""
        if name ~= "" then
          local context = tree[3]
          if type(context) == "table" and #context > 1 then
            labels[#labels + 1] = {
              word = name,
              number = parse_number(context[1]),
              page = type(context[2]) == "table" and context[2][1] or nil,
              cref = cref[name],
              anchor = type(context[4]) == "table"
                  and type(context[4][1]) == "string"
                  and context[4][1]:match "^([^.]+)"
                or nil,
            }
          end
        end
      end
    end
  end
  return labels, stamps
end

local function aux_changed(stamps)
  if not stamps then
    return true
  end
  for path, stamp in pairs(stamps) do
    if file_stamp(path) ~= stamp then
      return true
    end
  end
  return false
end

local function external_files()
  local state = vim.b.vimtex
  if type(state) ~= "table" then
    return {}
  end
  local result = {}
  for _, line in ipairs(tex.parse_preamble(state.tex)) do
    if line:find("\\externaldocument", 1, true) then
      local name = line:match "{([^}]*)}" or ""
      if not paths.is_abs(name) then
        name = paths.join(state.root, name)
      end
      result[#result + 1] = {
        tex = name .. ".tex",
        aux = name .. ".aux",
        opt = line:match "%[([^]]*)%]" or "",
      }
    end
  end
  return result
end

function M.labels()
  local state = vim.b.vimtex
  if type(state) ~= "table" or type(state.compiler) ~= "table" then
    return {}
  end
  local files = { { state.compiler.get_file "aux", "", state.tex, state.root } }
  local local_state = vim.b.vimtex_local
  if
    type(local_state) == "table"
    and (local_state.active == true or local_state.active == 1)
  then
    local main = require("vimtex.state").get(local_state.main_id)
    files[#files + 1] =
      { main.compiler.get_file "aux", "", main.tex, main.root }
  end
  for _, item in ipairs(external_files()) do
    files[#files + 1] =
      { item.aux, item.opt, item.tex, vim.fn.fnamemodify(item.tex, ":p:h") }
  end

  local store = cache.open("refcomplete", {
    ["local"] = true,
    default = {},
    validate = { label_types = 1 },
  })
  local labels = {}
  for _, item in ipairs(files) do
    local file, prefix = item[1], item[2]
    local stat = vim.uv.fs_stat(file)
    if stat and stat.type == "file" then
      local current = store:get(file)
      if aux_changed(current.stamps) then
        current.labels, current.stamps = parse_labels(file)
        store.modified = true
      end
      local index = label_types.get(item[3], item[4])
      for _, entry in ipairs(current.labels) do
        local kind = label_types.resolve(index, entry)
        local number = entry.number
        if kind == "Equation" or kind == "Subequation" then
          number = "(" .. number .. ")"
        end
        local menu = kind and kind .. " " .. number or number
        if entry.page then
          menu = menu .. " [p. " .. entry.page .. "]"
        end
        labels[#labels + 1] = { word = prefix .. entry.word, menu = menu }
      end
    end
  end
  store:write()
  return labels
end

function M.labels_manual()
  local state = vim.b.vimtex
  if type(state) ~= "table" then
    return {}
  end
  local index = label_types.get(state.tex, state.root)
  local result = {}
  for _, word in ipairs(index.words) do
    local entry = index.types[word]
    local kind = entry.kind or entry.section
    result[#result + 1] =
      { word = word, menu = kind and kind .. " [manual]" or "[manual]" }
  end
  return result
end

return M
