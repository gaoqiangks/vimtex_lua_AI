local M = {}
local paths = require "vimtex.paths"
local parser = require "vimtex.parser"
local tex = require "vimtex.parser.tex"
local util = require "vimtex.util"
local complete_dir = vim.fn.fnamemodify(
  debug.getinfo(1, "S").source:sub(2),
  ":p:h:h:h"
) .. "/autoload/vimtex/complete"

local active
local texmf_cache = {}
local bib_candidate_cache = {}
local bib_candidate_order = {}
local package_candidate_cache = {}
local command_candidate_cache = {}
local command_candidate_generation = 0
local invalidation_autocmd_initialized = false
local package_store

local function cache_bib_candidates(key, value)
  if bib_candidate_cache[key] == nil then
    bib_candidate_order[#bib_candidate_order + 1] = key
    if #bib_candidate_order > 8 then
      bib_candidate_cache[table.remove(bib_candidate_order, 1)] = nil
    end
  end
  bib_candidate_cache[key] = value
end

function M.clear_bib_cache()
  bib_candidate_cache, bib_candidate_order = {}, {}
end

local function copy_candidates(candidates)
  local result = {}
  for index, candidate in ipairs(candidates) do
    local copy = {}
    for key, value in pairs(candidate) do
      copy[key] = value
    end
    result[index] = copy
  end
  return result
end

local function invalidate_command_candidates()
  command_candidate_generation = command_candidate_generation + 1
  command_candidate_cache = {}
end

local function ensure_command_cache_invalidation()
  if invalidation_autocmd_initialized then
    return
  end
  invalidation_autocmd_initialized = true
  local group = vim.api.nvim_create_augroup(
    "vimtex_complete_command_cache",
    { clear = true }
  )
  vim.api.nvim_create_autocmd(
    { "TextChanged", "InsertLeave", "BufWritePost" },
    {
      group = group,
      pattern = "*.tex",
      callback = invalidate_command_candidates,
    }
  )
end

local function matches(text, regex, ignore_case)
  return vim.fn.match(text, (ignore_case and [=[\c]=] or [=[\C]=]) .. regex)
    >= 0
end

local function filter(candidates, regex, options)
  if regex == "" then
    return candidates
  end
  options = options or {}
  local anchor = options.anchor ~= false
  local ignore_case = vim.g.vimtex_complete_ignore_case == 1
    and (
      vim.g.vimtex_complete_smart_case == 0
      or vim.fn.match(regex, [=[\u]=]) < 0
    )
  if regex:match "^[%w_:%- /]*$" then
    local needle = ignore_case and regex:lower() or regex
    return vim.tbl_filter(function(candidate)
      local value = type(candidate) == "table"
          and candidate[options.key or "word"]
        or candidate
      value = tostring(value or "")
      if ignore_case then
        value = value:lower()
      end
      return anchor and value:sub(1, #needle) == needle
        or not anchor and value:find(needle, 1, true) ~= nil
    end, candidates)
  end
  local pattern = (anchor and "^" or "") .. regex
  return vim.tbl_filter(function(candidate)
    local value = type(candidate) == "table"
        and candidate[options.key or "word"]
      or candidate
    return matches(value or "", pattern, ignore_case)
  end, candidates)
end

local function uniq(candidates)
  local seen, result = {}, {}
  for _, candidate in ipairs(candidates) do
    local key = type(candidate) == "table" and candidate.word or candidate
    if key and key ~= "" and not seen[key] then
      seen[key] = true
      result[#result + 1] = candidate
    end
  end
  return result
end

local function texmf(filetype)
  if texmf_cache[filetype] then
    return util.copy_list(texmf_cache[filetype])
  end
  local result = {}
  local home = vim.env.TEXMFHOME or ""
  if home == "" then
    home = require("vimtex.kpsewhich").run("--var-value TEXMFHOME")[1] or ""
  end
  if home ~= "" then
    for _, file in
      ipairs(vim.fn.glob(home .. "/**/*." .. filetype, false, true))
    do
      result[#result + 1] = vim.fn.fnamemodify(file, ":t:r")
    end
  end
  for _, database in ipairs(require("vimtex.kpsewhich").run "--all ls-R") do
    if vim.fn.filereadable(database) == 1 then
      for _, line in ipairs(util.readfile(database)) do
        if line:match("%." .. filetype .. "$") then
          result[#result + 1] = vim.fn.fnamemodify(line, ":r")
        end
      end
    end
  end
  texmf_cache[filetype] = uniq(result)
  return util.copy_list(texmf_cache[filetype])
end

local function candidate_from_bib(entry, formats, author_length)
  local author = (entry.author or "Unknown"):gsub("~", " ")
  local author_all = author
  if author_length > 0 and #author > author_length then
    author_all = vim.fn.strcharpart(author, 0, author_length)
  end
  local substitutes = {
    ["@author_all"] = author_all,
    ["@author_short"] = author:gsub(",.*", " et al.", 1),
    ["@key"] = entry.key,
    ["@title"] = entry.title or "No title",
    ["@type"] = entry.type == "" and "-" or entry.type,
    ["@year"] = entry.year or entry.date or "?",
  }
  local result = { word = entry.key }
  for field, format in pairs(formats) do
    if format and format ~= "" then
      result[field] = format:gsub("@[%a_]+", substitutes)
    end
  end
  return result
end

local function valid_library(record, signature)
  if
    type(record) ~= "table"
    or record.signature ~= signature
    or type(record.candidates) ~= "table"
    or not vim.islist(record.candidates)
    or #record.candidates == 0
  then
    return false
  end
  for _, entry in ipairs(record.candidates) do
    if type(entry) ~= "table" or type(entry.word) ~= "string" then
      return false
    end
  end
  return true
end

-- A library can be shared by many projects. Keep project-local \bibitems
-- out of its disk cache, and release the cache handle after each miss.
local function library_candidates(file, signature, formats, author_length)
  local cache = require "vimtex.cache"
  local persistent = vim.g.vimtex_cache_persistent
  local name, store
  if persistent ~= 0 and persistent ~= false then
    name = "bibcomplete_lua_" .. vim.fn.sha256(file)
    store = cache.open(name)
    local record = store:get "library"
    if valid_library(record, signature) then
      cache.close(name)
      return record.candidates
    end
  end
  local candidates = {}
  for i, entry in ipairs(parser.bib(file, { readonly = true })) do
    candidates[i] = candidate_from_bib(entry, formats, author_length)
  end
  if store then
    if #candidates > 0 then
      store:set("library", { signature = signature, candidates = candidates })
    end
    cache.close(name)
  end
  return candidates
end

local function complete_bib(regex, _, transfer)
  local project = require("vimtex.state").get(vim.b.vimtex_id)
  paths.pushd(project.root)
  local sources, read_lines, by_path =
    tex.snapshot(project.tex, { root = project.root, detailed = false })
  local files = require("vimtex.bib").files(by_path)
  for i, file in ipairs(files) do
    files[i] = vim.fn.fnamemodify(file, ":p")
  end
  paths.popd()
  local options = vim.g.vimtex_complete_bib
  -- Only construction options affect the stored strings. Match options
  -- such as simple and ignore_case are applied on every request.
  local settings = vim.json.encode {
    1,
    vim.g.vimtex_parser_bib_backend,
    options.auth_len,
    options.match_str_fmt,
    options.menu_fmt,
    options.info_fmt,
    options.abbr_fmt,
  }
  local signature, stamps = { settings }, {}
  for _, path in ipairs(files) do
    local stamp = require("vimtex.parser.bib").signature(vim.uv.fs_stat(path))
    stamps[path] = settings .. "\0" .. stamp
    signature[#signature + 1] = path
    signature[#signature + 1] = stamp
  end
  signature[#signature + 1] = sources
  signature = table.concat(signature, "\0")
  local cached = bib_candidate_cache[project.tex]
  local result
  if cached and cached.signature == signature then
    result = cached.candidates
  else
    -- Reading a dictionary from vim.g copies the entire table.
    local formats = {
      mstr = options.match_str_fmt,
      menu = options.menu_fmt,
      info = options.info_fmt,
      abbr = options.abbr_fmt,
    }
    result = {}
    local libraries = {}
    for _, file in ipairs(files) do
      local library = libraries[file] or cached and cached.libraries[file]
      if not library or library.signature ~= stamps[file] then
        library = {
          signature = stamps[file],
          candidates = library_candidates(
            file,
            stamps[file],
            formats,
            options.auth_len
          ),
        }
      end
      libraries[file] = library
      vim.list_extend(result, library.candidates)
    end
    for _, line in ipairs(read_lines()) do
      local key = line:find("\\bibitem", 1, true)
          and (line:match "\\bibitem%s*%b[]%s*{([^}]*)" or line:match "\\bibitem%s*{([^}]*)")
        or ""
      if key ~= "" then
        table.insert(
          result,
          candidate_from_bib({
            key = key,
            type = "thebibliography",
            author = "",
            year = "",
            title = key,
          }, formats, options.auth_len)
        )
      end
    end
    cache_bib_candidates(project.tex, {
      signature = signature,
      candidates = result,
      libraries = libraries,
    })
  end
  local filtered = options.simple == 1 and filter(result, regex)
    or filter(result, regex, { anchor = false, key = "mstr" })
  -- v:lua copies the list into Vimscript. Lua callers and close_braces()
  -- still need independent candidates because they can mutate the result.
  return transfer and filtered or copy_candidates(filtered)
end

local function complete_ref(regex, context)
  local labels = require("vimtex.parser.auxiliary").labels()
  local words = {}
  for _, label in ipairs(labels) do
    words[label.word] = true
  end
  for _, label in ipairs(require("vimtex.parser.auxiliary").labels_manual()) do
    if not words[label.word] then
      table.insert(labels, label)
    end
  end
  local result = {}
  for _, label in ipairs(labels) do
    if matches(label.menu or "", regex, false) then
      result[#result + 1] = label
    end
  end
  if #result == 0 then
    for _, label in ipairs(labels) do
      if matches(label.word, regex, false) then
        result[#result + 1] = label
      end
    end
  end
  if context:find "\\eqref" then
    local equations = {}
    for _, label in ipairs(result) do
      if label.word:match "^eq:" then
        equations[#equations + 1] = label
      end
    end
    if #equations > 0 then
      result = equations
    end
  end
  return result
end

local function package_filename(package)
  return package:match "^class%-" and package:sub(7) .. ".cls"
    or package .. ".sty"
end

local function packages(state)
  local result = { "default", "class-" .. (state.documentclass or "") }
  vim.list_extend(result, vim.tbl_keys(state.packages or {}))
  local seen, missing, definitions = {}, {}, {}
  local index = 1
  while index <= #result do
    local package = result[index]
    index = index + 1
    if not seen[package] then
      seen[package] = true
      local file = complete_dir .. "/" .. package
      local lines, readable = util.readfile(file)
      if readable then
        definitions[package] = lines
        for _, line in ipairs(lines) do
          local included = line:match "^#%s*include:%s*(.-)%s*$"
          if included and not seen[included] then
            table.insert(result, included)
          end
        end
      elseif not package_candidate_cache[state.root .. "\0" .. package] then
        missing[#missing + 1] = package_filename(package)
      end
    end
  end
  if #missing > 1 then
    require("vimtex.kpsewhich").prefetch(missing)
  end
  return result, definitions
end

local function parse_source(lines, package)
  local result, local_commands = { cmd = {}, env = {} }, {}
  local command_re =
    [=[\v\\%(%(provide|renew|new)command|%(New|Declare|Provide|Renew)%(Expandable)?DocumentCommand|DeclarePairedDelimiter)\*?%(\{\\?\zs[^}]*|\\\zs\w+)]=]
  local environment_re =
    [=[\v\\((renew|new)environment|(New|Renew|Provide|Declare)DocumentEnvironment)\*?\{\\?\zs[^}]*]=]
  for _, line in ipairs(lines) do
    local has_backslash = line:find("\\", 1, true) ~= nil
    local command = has_backslash
        and (line:find("command", 1, true) or line:find(
          "DocumentCommand",
          1,
          true
        ) or line:find("DeclarePairedDelimiter", 1, true))
        and vim.fn.matchstr(line, command_re)
      or ""
    if command ~= "" then
      table.insert(
        result.cmd,
        { word = command, mode = ".", kind = "[cmd: " .. package .. "]" }
      )
    end
    local environment = has_backslash
        and (line:find("environment", 1, true) or line:find(
          "DocumentEnvironment",
          1,
          true
        ))
        and vim.fn.matchstr(line, environment_re)
      or ""
    if environment ~= "" then
      table.insert(
        result.env,
        { word = environment, mode = ".", kind = "[env: " .. package .. "]" }
      )
    end
    local let = has_backslash
        and (line:match "\\let[^\\]*\\([%w_]*)" or line:match "\\def[^\\]*\\([%w_]*)")
      or ""
    if let ~= "" then
      table.insert(
        local_commands,
        { word = let, mode = ".", kind = "[cmd: local]" }
      )
    end
  end
  vim.list_extend(result.cmd, local_commands)
  return result
end

local function get_package_store()
  if not package_store then
    package_store = require("vimtex.cache").open("pkgcomplete_lua", {
      default = {},
      validate = { format = 1 },
    })
    package_store:read()
  end
  return package_store
end

local function load_package(package, lines, root)
  local key = lines and package or root .. "\0" .. package
  local memory = package_candidate_cache[key]
  if memory then
    return memory
  end

  local source = lines and complete_dir .. "/" .. package
    or require("vimtex.kpsewhich").find(package_filename(package))
  local stat = source ~= "" and vim.uv.fs_stat(source) or nil

  local store = get_package_store()
  local signature = stat
      and table.concat(
        { source, stat.size, stat.mtime.sec, stat.mtime.nsec },
        ":"
      )
    or source
  local stored = store.data[package] or {}
  if stored.signature == signature and type(stored.candidates) == "table" then
    package_candidate_cache[key] = stored.candidates
    return stored.candidates
  end

  local result
  if lines then
    result = { cmd = {}, env = {} }
    for _, line in ipairs(lines) do
      if line:match "^%a" then
        local fields = vim.split(line, "%s+")
        table.insert(result.cmd, {
          word = fields[1],
          mode = ".",
          kind = "[cmd: " .. package .. "] ",
          menu = fields[2] or "",
        })
      end
      local environment = line:match "^\\begin{(.-)}$"
      if environment then
        table.insert(result.env, {
          word = environment,
          mode = ".",
          kind = "[env: " .. package .. "] ",
        })
      end
    end
  else
    result = parse_source(util.readfile(source), package)
  end
  package_candidate_cache[key] = result
  store.data[package] = { signature = signature, candidates = result }
  store.modified = true
  return result
end

local function document_candidates(lines)
  local result = parse_source(lines, "local")
  if (vim.b.vimtex.packages or {}).glossaries then
    local source = table.concat(lines, "\n")
    for block in source:gmatch "\\glsaddkey%s*(%b{}.-)%s*\\glsaddkey" do
      for command in block:gmatch "{\\([%a@]+)}" do
        table.insert(result.cmd, {
          word = command,
          mode = ".",
          kind = "[cmd: local]",
        })
      end
    end
    local block = source:match "\\glsaddkey%s*(%b{}.*)$"
    if block then
      for command in block:gmatch "{\\([%a@]+)}" do
        table.insert(result.cmd, {
          word = command,
          mode = ".",
          kind = "[cmd: local]",
        })
      end
    end
  end
  return result
end

local function complete_commands(regex, kind)
  ensure_command_cache_invalidation()
  local project = require("vimtex.state").get(vim.b.vimtex_id)
  local state = vim.b.vimtex
  local package_names = vim.tbl_keys(state.packages or {})
  table.sort(package_names)
  local sources, read_lines =
    tex.snapshot(project.tex, { root = project.root, detailed = false })
  local signature = table.concat({
    tostring(command_candidate_generation),
    tostring(state.documentclass or ""),
    table.concat(package_names, "\0"),
    sources,
  }, "\1")
  local cache_key = project.tex .. "\0" .. kind
  local cached = command_candidate_cache[cache_key]
  if not cached or cached.signature ~= signature then
    local result = document_candidates(read_lines())
    local names, definitions = packages(state)
    for _, package in ipairs(names) do
      local package_result =
        load_package(package, definitions[package], state.root)
      vim.list_extend(result.cmd, package_result.cmd or {})
      vim.list_extend(result.env, package_result.env or {})
    end
    if package_store and package_store.modified then
      package_store:write()
    end
    for _, candidate_kind in ipairs { "cmd", "env" } do
      command_candidate_cache[project.tex .. "\0" .. candidate_kind] = {
        signature = signature,
        candidates = uniq(result[candidate_kind]),
      }
    end
    cached = command_candidate_cache[cache_key]
  end
  return copy_candidates(filter(cached.candidates, regex))
end

local function files(extension, root, transform, kind)
  local result = {}
  for _, file in ipairs(util.find_files(root, { [extension] = true })) do
    table.insert(result, { word = transform(file), kind = kind })
  end
  return result
end

local function complete_graphics(regex)
  local result, added, searched = {}, {}, {}
  local state = vim.b.vimtex
  local graphicspath = state.graphicspath or {}
  local roots = { unpack(graphicspath) }
  roots[#roots + 1] = state.root
  local generated = state.compiler and state.compiler.get_file "pdf" or ""
  local extensions =
    { png = true, jpg = true, eps = true, pdf = true, pgf = true, tikz = true }
  for _, root in ipairs(roots) do
    root = root == "" and "." or root:gsub("/+$", "")
    if root == "" then
      root = "/"
    end
    if not searched[root] then
      searched[root] = true
      for _, file in ipairs(util.find_files(root, extensions, true)) do
        if file ~= generated and not added[file] then
          added[file] = true
          local relative = paths.relative(file, state.root)
          table.insert(result, {
            abbr = #relative < #file and relative or file,
            word = paths.relative(file, root),
            kind = "[graphics]",
          })
        end
      end
    end
  end
  return filter(result, regex)
end

local function complete_include(regex, context)
  local state = vim.b.vimtex
  local root, result = state.root, {}
  local include_tikz = state.packages.tikz and not context:find "\\subfile"
  local all, tikz = {}, {}
  for _, file in
    ipairs(util.find_files(root, { tex = true, tikz = include_tikz }))
  do
    local list = file:sub(-5) == ".tikz" and tikz or all
    list[#list + 1] = file
  end
  vim.list_extend(all, tikz)
  for _, file in ipairs(all) do
    local word = paths.relative(file, root)
    if context:find "\\include" then
      word = vim.fn.fnamemodify(word, ":r")
    end
    table.insert(result, {
      word = word,
      kind = context:find "\\include" and "[include]" or "[input]",
    })
  end
  return filter(result, regex)
end

local glossary_types = {
  newglossaryentry = " [gls]",
  longnewglossaryentry = " [gls]",
  newacronym = " [acr]",
  newabbreviation = " [abbr]",
  glsxtrnewsymbol = " [symbol]",
}

local function complete_glossary(regex)
  local result = {}
  for _, line in ipairs(parser.tex(vim.b.vimtex.tex, { detailed = false })) do
    for command, menu in pairs(glossary_types) do
      local word = vim.fn.matchstr(
        line,
        "\\\\" .. command .. [=[\s*\%(\[.*\]\)\?\s*{\zs[^{}]*]=]
      )
      if word ~= "" then
        table.insert(result, { word = word, menu = menu })
      end
    end
  end
  for _, file in ipairs(vim.b.vimtex.glossaries or {}) do
    for _, entry in ipairs(parser.bib(file, { backend = "vim" })) do
      table.insert(result, {
        word = entry.key,
        kind = "[gls]",
        menu = " " .. (entry.name or entry.long or entry.title or ""),
      })
    end
  end
  return filter(result, regex)
end

local completers = {
  bib = {
    patterns = {
      [=[\v\\%(\a*cite|Cite)\a*\*?%(\s*\[[^]]*\]|\s*\<[^>]*\>){0,2}\s*\{[^}]*$]=],
      [=[\v\\%(\a*cites|Cites).{-}\{[^}]*$]=],
      [=[\\bibentry\s*{[^}]*$]=],
      [=[\v\\%(text|block)cquote\*?.{-}\{[^}]*$]=],
    },
    complete = complete_bib,
  },
  ref = {
    patterns = {
      [=[\v\\v?%(auto|eq|[cC]?%(page)?|labelc|zc%(page)?)?ref.{-}\{[^}]*$]=],
      [=[\\hyperref\s*\[[^]]*$]=],
      [=[\\subref\*\?{[^}]*$]=],
      [=[\\nameref{[^}]*$]=],
    },
    complete = complete_ref,
  },
  cmd = {
    patterns = { vim.g["vimtex#re#not_bslash"] .. [=[\\\a*$]=] },
    inside_braces = false,
    complete = function(regex)
      return complete_commands(regex, "cmd")
    end,
  },
  env = {
    patterns = { [=[\v\\%(begin|end)%(\s*\[[^]]*\])?\s*\{[^}]*$]=] },
    complete = function(regex)
      return complete_commands(regex, "env")
    end,
  },
  img = {
    patterns = { [=[\v\\includegraphics\*?%(\s*\[[^]]*\]){0,2}\s*\{[^}]*$]=] },
    complete = complete_graphics,
  },
  inc = {
    patterns = {
      vim.g["vimtex#re#tex_input"] .. "[^}]*$",
      [=[\v\\includeonly\s*\{[^}]*$]=],
    },
    complete = complete_include,
  },
  pdf = {
    patterns = { [=[\v\\includepdf%(\s*\[[^]]*\])?\s*\{[^}]*$]=] },
    complete = function(regex)
      return filter(
        files("pdf", vim.b.vimtex.root, function(file)
          return paths.relative(file, vim.b.vimtex.root)
        end, "[includepdf]"),
        regex
      )
    end,
  },
  sta = {
    patterns = { [=[\v\\includestandalone%(\s*\[[^]]*\])?\s*\{[^}]*$]=] },
    complete = function(regex)
      return filter(
        files("tex", vim.b.vimtex.root, function(file)
          return vim.fn.fnamemodify(
            paths.relative(file, vim.b.vimtex.root),
            ":r"
          )
        end, "[includestandalone]"),
        regex
      )
    end,
  },
  gls = {
    patterns = {
      [=[\v\\([cpdr]?(gls|Gls|GLS)|acr|Acr|ACR)\a*\s*\{[^}]*$]=],
      [=[\v\\(ac|Ac|AC)\s*\{[^}]*$]=],
    },
    complete = complete_glossary,
  },
  pck = {
    patterns = {
      [=[\v\\%(usepackage|RequirePackage)%(\s*\[[^]]*\])?\s*\{[^}]*$]=],
      [=[\v\\PassOptionsToPackage\s*\{[^}]*\}\s*\{[^}]*$]=],
    },
    complete = function(regex)
      return filter(
        vim.tbl_map(function(word)
          return { word = word, kind = "[package]" }
        end, texmf "sty"),
        regex
      )
    end,
  },
  doc = {
    patterns = {
      [=[\v\\documentclass%(\s*\[[^]]*\])?\s*\{[^}]*$]=],
      [=[\v\\PassOptionsToClass\s*\{[^}]*\}\s*\{[^}]*$]=],
    },
    complete = function(regex)
      return filter(
        vim.tbl_map(function(word)
          return { word = word, kind = "[documentclass]" }
        end, texmf "cls"),
        regex
      )
    end,
  },
  bst = {
    patterns = { [=[\v\\bibliographystyle\s*\{[^}]*$]=] },
    complete = function(regex)
      return filter(
        vim.tbl_map(function(word)
          return { word = word, kind = "[bst files]" }
        end, texmf "bst"),
        regex
      )
    end,
  },
}

local order = {
  "bib",
  "ref",
  "cmd",
  "env",
  "img",
  "inc",
  "pdf",
  "sta",
  "gls",
  "pck",
  "doc",
  "bst",
}

local function custom_patterns(name)
  local config = name == "bib" and vim.g.vimtex_complete_bib
    or name == "ref" and vim.g.vimtex_complete_ref
  return type(config) == "table" and config.custom_patterns or nil
end

local function matches_completer(name, completer, line)
  for _, pattern in ipairs(completer.patterns) do
    if matches(line, pattern, false) then
      return true
    end
  end
  for _, pattern in ipairs(custom_patterns(name) or {}) do
    if matches(line, pattern, false) then
      return true
    end
  end
  return false
end

local function close_braces(candidates)
  if not vim.fn.getline("."):sub(vim.fn.col "."):match "^%s*[,}]" then
    for _, candidate in ipairs(candidates) do
      candidate.abbr = candidate.abbr or candidate.word
      candidate.word = candidate.word:gsub("}*$", "}")
    end
  end
  return candidates
end

function M.omnifunc(findstart, base, from_vim)
  if findstart == 1 then
    active = nil
    local position = vim.fn.col "." - 1
    local line = vim.fn.getline("."):sub(1, position)
    for _, name in ipairs(order) do
      local completer = completers[name]
      if matches_completer(name, completer, line) then
        active = completer
        while position > 0 do
          local previous = line:sub(position, position)
          if
            previous:match "[{,%[\\]"
            or line:sub(position - 1, position) == ", "
          then
            completer.context =
              vim.fn.matchstr(line, completer.re_context or [=[\S*$]=])
            return position
          end
          position = position - 1
        end
        return -2
      end
    end
    return -3
  elseif not active then
    return {}
  end
  local close = vim.g.vimtex_complete_close_braces == 1
    and active.inside_braces ~= false
  local result =
    active.complete(base, active.context or "", from_vim and not close)
  return close and close_braces(result) or result
end

function M.complete(kind, input, context)
  local completer = completers[kind]
  return completer and completer.complete(input, context or "") or {}
end

function M.init_buffer()
  if vim.g.vimtex_complete_enabled == 0 then
    return
  end
  ensure_command_cache_invalidation()
  vim.bo.omnifunc = "vimtex#complete#omnifunc"
end

return M
