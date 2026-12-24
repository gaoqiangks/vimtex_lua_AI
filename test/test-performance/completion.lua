-- Exercise the real persistent cache under a private root.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
vim.g.vimtex_cache_root = dir .. "/cache"
vim.g.vimtex_view_enabled = 0
vim.opt.runtimepath:prepend(root)
vim.cmd "filetype plugin indent on"
vim.cmd "runtime plugin/vimtex.lua"

local function write(name, lines)
  local path = dir .. "/" .. name
  assert(vim.fn.writefile(lines, path) == 0)
  return path
end

local function edit(name, item)
  local file = write(name, {
    [[\documentclass{article}]],
    [[\bibliography{shared}]],
    [[\begin{document}]],
    [[\cite{}]],
    "\\bibitem{" .. item .. "} Text",
    [[\end{document}]],
  })
  vim.cmd("silent edit " .. vim.fn.fnameescape(file))
  assert(vim.b.vimtex.tex == file)
end

local library = write("shared.bib", { "@book{first, title={One}}" })
local stamp = 1700000000
assert(vim.uv.fs_utime(library, stamp, stamp))
edit("first.tex", "localone")
local parser = require "vimtex.parser"
local complete = require "vimtex.complete"
local calls, parse = 0, parser.bib
parser.bib = function(...)
  calls = calls + 1
  return parse(...)
end

local function candidates()
  return complete.complete("bib", "")
end
local function cache_files()
  return vim.fn.globpath(
    vim.g.vimtex_cache_root,
    "bibcomplete_lua_*.json",
    false,
    true
  )
end

local first = candidates()
assert(#first == 2 and first[1].word == "first" and first[2].word == "localone")
assert(calls == 1 and #cache_files() == 1)
first[1].word = "changed"
assert(candidates()[1].word == "first")

-- A second project must load the library from disk without the first
-- project's inline bibliography or the caller's changes.
complete.clear_bib_cache()
edit("second.tex", "localtwo")
local second = candidates()
assert(calls == 1 and #second == 2)
assert(second[1].word == "first" and second[2].word == "localtwo")
assert(not vim.inspect(second):find("localone", 1, true))

-- The Vimscript bridge copies results. Closing a brace must also be safe.
vim.api.nvim_win_set_cursor(0, { 4, 6 })
local function omni()
  local fn = vim.fn[vim.bo.omnifunc]
  assert(fn(1, "") == 6)
  return fn(0, "")
end
vim.cmd [[
  call vimtex#complete#omnifunc(1, '')
  let result = vimtex#complete#omnifunc(0, '')
  let result[0].word = 'changed'
]]
assert(omni()[1].word == "first")
vim.g.vimtex_complete_close_braces = 1
vim.api.nvim_buf_set_lines(0, 3, 4, false, { [[\cite{ x]] })
vim.api.nvim_win_set_cursor(0, { 4, 6 })
assert(omni()[1].word == "first}")
assert(candidates()[1].word == "first")
vim.g.vimtex_complete_close_braces = 0

-- Replace a library with one of the same size and mtime.
local replacement = write("new.bib", { "@book{other, title={Two}}" })
assert(vim.uv.fs_utime(replacement, stamp, stamp))
assert(vim.uv.fs_rename(replacement, library))
assert(candidates()[1].word == "other" and calls == 2)
local options = vim.g.vimtex_complete_bib
options.menu_fmt = "@title (@key)"
vim.g.vimtex_complete_bib = options
assert(candidates()[1].menu == "Two (other)" and calls == 3)
vim.g.vimtex_parser_bib_backend = "vim"
assert(candidates()[1].word == "other" and calls == 4)

-- Malformed records must be rebuilt, even with a matching signature.
local path = cache_files()[1]
local record = vim.json.decode(table.concat(vim.fn.readfile(path)))
record.library.candidates = { false }
vim.fn.writefile({ vim.json.encode(record) }, path)
complete.clear_bib_cache()
assert(candidates()[1].word == "other" and calls == 5)
vim.cmd "VimtexClearCache bibcomplete"
assert(#cache_files() == 0)
assert(candidates()[1].word == "other" and calls == 6)
vim.cmd "VimtexClearCache ALL"
vim.g.vimtex_cache_persistent = 0
assert(candidates()[1].word == "other" and calls == 7)
assert(#cache_files() == 0)
parser.bib = parse

-- Exercise missing results, space-containing names, duplicates and local
-- paths without requiring a particular TeX distribution.
local kpse = require "vimtex.kpsewhich"
local system, searches = vim.system, 0
vim.system = function(argv, opts)
  searches = searches + 1
  assert(opts.cwd == dir)
  assert(vim.deep_equal(argv, {
    "kpsewhich",
    "--",
    "one.sty",
    "absent.sty",
    "a file.cls",
  }))
  return {
    wait = function()
      return { signal = 0, code = 1, stdout = "./one.sty\n/tex/a file.cls\n" }
    end,
  }
end
local files =
  { "one.sty", "absent.sty", "a file.cls", "one.sty", "sub/local.sty" }
kpse.prefetch(files)
kpse.prefetch(files)
assert(kpse.find "one.sty" == dir .. "/one.sty")
assert(kpse.find "absent.sty" == "")
assert(kpse.find "a file.cls" == "/tex/a file.cls")
assert(searches == 1)
vim.system = system

vim.cmd "silent %bwipeout!"
vim.fn.delete(dir, "rf")
