local cache = require "vimtex.cache"
local tex = require "vimtex.parser.tex"
local M = {}

local equations = {
  equation = true,
  align = true,
  alignat = true,
  flalign = true,
  gather = true,
  multline = true,
  eqnarray = true,
  subequations = true,
}
local sections = {
  part = true,
  chapter = true,
  section = true,
  subsection = true,
  subsubsection = true,
  paragraph = true,
  subparagraph = true,
}
local float = {
  figure = "Figure",
  table = "Table",
  subfigure = "Subfigure",
  subtable = "Subtable",
  algorithm = "Algorithm",
}
local literal = {
  verbatim = true,
  ["verbatim*"] = true,
  Verbatim = true,
  lstlisting = true,
  minted = true,
  comment = true,
}

local function title(name)
  return (name:gsub("^%l", string.upper))
end

local function group(text, pos, pattern)
  -- Comments may separate the arguments of a declaration.
  local start = text:match("^%s*()", pos)
  while text:sub(start, start) == "%" do
    start = text:match("\n%s*()", start) or #text + 1
  end
  local arg, after = text:match("^(" .. pattern .. ")()", start)
  if arg then
    return vim.trim(arg:sub(2, -2)), after
  end
  return nil, pos
end

local package_ext = {
  documentclass = ".cls",
  LoadClass = ".cls",
  usepackage = ".sty",
  RequirePackage = ".sty",
}

local function declaration(cmd, text, pos, index)
  if cmd == "newtheorem" then
    local env, heading
    env, pos = group(text, pos, "%b{}")
    if env then
      local _
      _, pos = group(text, pos, "%b[]")
      heading, pos = group(text, pos, "%b{}")
      if heading then
        index.names[env] = heading
      end
    end
  elseif cmd == "declaretheorem" then
    local opts, env
    opts, pos = group(text, pos, "%b[]")
    env, pos = group(text, pos, "%b{}")
    if env and not (opts or ""):match "numbered%s*=%s*no" then
      index.names[env] = (opts or ""):match "%f[%a]name%s*=%s*{([^}]+)}"
        or (opts or ""):match "%f[%a]name%s*=%s*([^,%s}]+)"
        or title(env)
    end
  elseif cmd == "newfloat" or cmd == "DeclareFloatingEnvironment" then
    local options, env
    options, pos = group(text, pos, "%b[]")
    env, pos = group(text, pos, "%b{}")
    if env then
      local heading = (options or ""):match "%f[%a]name%s*=%s*{([^}]+)}"
        or (options or ""):match "%f[%a]name%s*=%s*([^,%s}]+)"
      index.floats[env] = heading or title(env)
    end
  elseif cmd == "floatname" then
    local env, heading
    env, pos = group(text, pos, "%b{}")
    heading, pos = group(text, pos, "%b{}")
    if env and heading then
      index.floats[env] = heading
    end
  elseif cmd == "newlist" then
    local env, base
    env, pos = group(text, pos, "%b{}")
    base, pos = group(text, pos, "%b{}")
    if env and base == "enumerate" then
      index.lists[env] = true
    end
  elseif cmd == "newenvironment" or cmd == "renewenvironment" then
    local env, _, body
    env, pos = group(text, pos, "%b{}")
    _, pos = group(text, pos, "%b[]")
    _, pos = group(text, pos, "%b[]")
    body, pos = group(text, pos, "%b{}")
    if env and body and body:find "\\refstepcounter%s*{" then
      index.names[env] = title(env)
    end
    -- The end code is a definition too, not part of the surrounding document.
    _, pos = group(text, pos, "%b{}")
  elseif cmd == "Crefname" or cmd == "crefname" then
    local id, singular
    id, pos = group(text, pos, "%b{}")
    singular, pos = group(text, pos, "%b{}")
    if id and singular and (cmd == "Crefname" or not index.cref_names[id]) then
      index.cref_names[id] = title(singular)
    end
  end
  return pos
end

local function scan(file, root, index, dependencies)
  if dependencies[file] then
    return
  end
  local opts = { root = root, detailed = false }
  local signature, read_lines = tex.snapshot(file, opts)
  dependencies[file] = signature
  local text = table.concat(read_lines(), "\n")
  local names, floats, lists = index.names, index.floats, index.lists
  local types, words, cref_names = index.types, index.words, index.cref_names
  local stack = { {} }
  local pos = 1
  while true do
    local slash = text:find("[\\%%]", pos)
    if not slash then
      break
    end
    local cmd
    if text:sub(slash, slash) == "%" then
      pos = text:find("\n", slash + 1, true) or #text + 1
    else
      cmd, pos = text:match("^([%a@]+)()", slash + 1)
      pos = pos or slash + 2
    end
    while stack[#stack].finish and slash >= stack[#stack].finish do
      table.remove(stack)
    end
    local frame = stack[#stack]
    if package_ext[cmd] then
      local _, args
      _, pos = group(text, pos, "%b[]")
      args, pos = group(text, pos, "%b{}")
      for name in (args or ""):gmatch "[^,]+" do
        local path = vim.fs.normalize(
          vim.fs.joinpath(root, vim.trim(name) .. package_ext[cmd])
        )
        -- Follow project-local style and class definitions, without opening
        -- a TeX distribution's entire package tree during completion.
        if vim.uv.fs_stat(path) then
          scan(path, root, index, dependencies)
        end
      end
    elseif cmd == "begin" then
      local env
      env, pos = group(text, pos, "%b{}")
      if env and literal[env] then
        local _, finish = text:find("\\end{" .. env .. "}", pos, true)
        pos = finish and finish + 1 or #text + 1
      elseif env then
        local kind = names[env] or (equations[env] and "Equation")
        stack[#stack + 1] = { env = env, kind = kind, section = frame.section }
      end
    elseif cmd == "end" then
      local env
      env, pos = group(text, pos, "%b{}")
      if env and frame.env == env then
        table.remove(stack)
      end
    elseif cmd == "caption" and frame.env and text:sub(pos, pos) ~= "*" then
      -- A caption may sit inside a formatting environment within the float.
      for i = #stack, 1, -1 do
        local env = stack[i].env
        if env and floats[(env:gsub("%*$", ""))] then
          stack[i].kind = floats[(env:gsub("%*$", ""))]
          break
        end
      end
    elseif cmd == "captionof" then
      local env
      env, pos = group(text, pos, "%b{}")
      if env then
        frame.kind = floats[env] or title(env)
      end
    elseif cmd == "item" and lists[frame.env] then
      frame.kind = "Item"
    elseif cmd and sections[cmd] and text:sub(pos, pos) ~= "*" then
      frame.section = title(cmd)
      frame.kind = nil
    elseif cmd == "footnote" or cmd == "footnotetext" then
      local _, body = group(text, pos, "%b[]")
      local first, finish = text:find("^%s*%b{}", body)
      if first then
        stack[#stack + 1] = { kind = "Footnote", finish = finish + 1 }
      end
    elseif cmd == "label" then
      local explicit, word
      explicit, pos = group(text, pos, "%b[]")
      word, pos = group(text, pos, "%b{}")
      if word and word ~= "" and not word:find("#", 1, true) then
        if not types[word] then
          words[#words + 1] = word
        end
        local kind = explicit
          and (cref_names[explicit] or names[explicit] or title(explicit))
        for i = #stack, 1, -1 do
          kind = kind or stack[i].kind
          if kind then
            break
          end
        end
        types[word] = { kind = kind, section = frame.section }
      end
    elseif cmd == "verb" then
      if text:sub(pos, pos) == "*" then
        pos = pos + 1
      end
      local delim = text:sub(pos, pos)
      local finish = text:find(delim, pos + 1, true)
      local newline = text:find("\n", pos, true) or #text + 1
      pos = finish and math.min(finish + 1, newline) or newline
    elseif cmd then
      pos = declaration(cmd, text, pos, index)
    end
  end
end

-- Only confirm a section type with its destination. A destination alone
-- identifies a counter, which can be shared even by unrelated object types.
function M.resolve(index, entry)
  local source = index.types[entry.word] or {}
  if source.kind then
    return source.kind
  end
  local cref = entry.cref
  if cref then
    return index.cref_names[cref]
      or index.names[cref]
      or (cref:match "^enum[iv]+$" and "Item")
      or title(cref)
  end
  local anchor = entry.anchor
  if not anchor then
    return source.section
  end
  if source.section then
    if anchor == "appendix" then
      return "Appendix"
    end
    if title(anchor) == source.section then
      return source.section
    end
  end
end

function M.get(file, root)
  local store =
    cache.open("parser_label_types", { persistent = false, default = {} })
  root = root or vim.fn.fnamemodify(file, ":p:h")
  file = vim.fn.fnamemodify(file, ":p")
  local current = store:get(root .. "\0" .. file)
  if current.dependencies then
    local valid = true
    for path, signature in pairs(current.dependencies) do
      if tex.signature(path, { root = root }) ~= signature then
        valid = false
        break
      end
    end
    if valid then
      return current.index
    end
  end
  local index = {
    words = {},
    types = {},
    names = {},
    cref_names = {},
    floats = vim.deepcopy(float),
    lists = { enumerate = true },
  }
  local dependencies = {}
  scan(file, root, index, dependencies)
  current.index, current.dependencies = index, dependencies
  return index
end

return M
