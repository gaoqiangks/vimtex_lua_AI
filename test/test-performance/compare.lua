-- Invoked by compare.py, one implementation and workload per Neovim process.
local runtime, mode, path, output, extra = unpack(arg, 1, 5)
local lua = vim.fn.filereadable(runtime .. "/plugin/vimtex.lua") == 1
local uv = vim.uv
local result, checks = {}, {}
local function rss()
  for _, line in ipairs(vim.fn.readfile "/proc/self/status") do
    local kb = line:match "^VmRSS:%s*(%d+)"
    if kb then
      return tonumber(kb) / 1024
    end
  end
  error "RSS unavailable"
end

-- Time each native API in its own language. Converting a large list of
-- dictionaries through vim.fn during the timer would penalize Vimscript.
vim.cmd [[
  function! BenchTime(name, args, count) abort
    let start = reltime()
    for i in range(a:count)
      let g:bench_last = call(a:name, a:args)
    endfor
    return 1000.0 * reltimefloat(reltime(start)) / a:count
  endfunction
]]
local last
local function call(label, n, module, func, native, ...)
  local args = { ... }
  if lua then
    local start = uv.hrtime()
    local callback = require("vimtex." .. module)[func]
    for _ = 1, n do
      last = callback(unpack(args))
    end
    result[label] = (uv.hrtime() - start) / 1e6 / n
  else
    result[label] = vim.fn.BenchTime(native, args, n)
  end
end
local function value()
  if lua then
    return last
  end
  return vim.g.bench_last
end
local function time(label, count, callback)
  local start = uv.hrtime()
  for i = 1, count do
    callback(i)
  end
  result[label] = (uv.hrtime() - start) / 1e6 / count
end
local function save(label, entries, normalize)
  assert(#entries > 0, "empty result for " .. label)
  local rows = {}
  for i, entry in ipairs(entries) do
    rows[i] = vim.json.encode(normalize and normalize(entry) or entry)
  end
  checks[label] = #rows
  assert(vim.fn.writefile(rows, output .. "." .. label) == 0)
end

vim.opt.runtimepath:prepend(runtime)
vim.opt.runtimepath:append(runtime .. "/after")
vim.cmd "filetype plugin indent on"
vim.cmd "syntax enable"
local baseline = rss()
time("load", 1, function()
  vim.cmd(lua and "runtime plugin/vimtex.lua" or "runtime plugin/vimtex.vim")
end)
local function edit(file)
  vim.cmd("silent edit " .. vim.fn.fnameescape(file))
end
time("open", 1, function()
  edit(path)
end)
result.start = result.load + result.open
result.open_mib = rss() - baseline
assert(vim.b.vimtex_id and vim.b.current_syntax == "tex")
local main = vim.fn.eval "b:vimtex.tex"
assert(main == path, "wrong project: " .. main)
assert(vim.g.vimtex_parser_bib_backend == "lua")
assert(vim.bo.indentexpr:lower():find "vimtex")
assert(vim.bo.omnifunc == "vimtex#complete#omnifunc")

local function complete(label, count, kind, query)
  call(
    label,
    count,
    "complete",
    "complete",
    "vimtex#complete#complete",
    kind,
    query,
    ""
  )
end
local function word(entry)
  return type(entry) == "table" and entry.word or entry
end
local function lines()
  return vim.api.nvim_buf_get_lines(0, 0, -1, false)
end
if mode == "project" then
  local before = rss()
  call("parse", 1, "parser", "tex", "vimtex#parser#tex", main)
  result.parse_mib = rss() - before
  call("parse_again", 4, "parser", "tex", "vimtex#parser#tex", main)
  save("source", value())
  call("preamble", 10, "parser", "preamble", "vimtex#parser#preamble", main)
  save("preamble", value())
elseif mode == "toc" then
  call("toc", 1, "toc", "get_entries", "vimtex#toc#get_entries")
  call("toc_again", 3, "toc", "get_entries", "vimtex#toc#get_entries")
  save("toc", value(), function(e)
    return { e.title, e.type, e.level, e.file, e.line or e.lnum, e.rank }
  end)
elseif mode == "completion" then
  for _, kind in ipairs { "cmd", "env" } do
    complete(kind, 1, kind, "a")
    complete(kind .. "_again", 5, kind, "a")
    save(kind, value(), word)
  end
  vim.api.nvim_exec_autocmds("InsertLeave", { buffer = 0, modeline = false })
  complete("cmd_rebuild", 1, "cmd", "a")
  save("cmd_rebuild", value(), word)
elseif mode == "bib" then
  local before = rss()
  complete("cite", 1, "bib", "")
  result.cite_mib = rss() - before
  complete("cite_again", 4, "bib", "")
  local candidates = value()
  save("citations", candidates, word)
  complete("cite_filter", 6, "bib", word(candidates[1]))
  save("filtered", value(), word)
  call("bib", 1, "parser.bib", "parse", "vimtex#parser#bib", extra)
  call("bib_again", 1, "parser.bib", "parse", "vimtex#parser#bib", extra)
  save("bib", value(), function(e)
    return { e.key, e.type, e.title or "", e.author or "", e.year or "" }
  end)
elseif mode == "indent" then
  if extra then
    edit(extra)
  end
  time("indent", 1, function()
    vim.cmd "silent normal! gg=G"
  end)
  save("indent", lines())
elseif mode == "images" then
  complete("images", 1, "img", "images")
  complete("images_again", 3, "img", "images")
  save("images", value(), word)
elseif mode == "log" then
  time("log", 1, function()
    if lua then
      require("vimtex.qf.latexlog").addqflist(path, extra)
    else
      vim.g.bench_log = extra
      vim.cmd [[
        let qf = vimtex#qf#latexlog#new()
        call qf.init(b:vimtex)
        call qf.addqflist(b:vimtex.tex, g:bench_log)
      ]]
    end
  end)
  save("errors", vim.fn.getqflist(), function(e)
    return { vim.fn.bufname(e.bufnr), e.lnum, e.col, e.type, e.text }
  end)
elseif mode == "scroll" then
  vim.cmd "redraw!"
  assert(vim.fn.screenchar(1, 1) > 0)
  local positions = {}
  time("scroll", 60, function(i)
    vim.cmd("normal! " .. string.char(i <= 30 and 4 or 21))
    vim.cmd "redraw!"
    positions[i] =
      { vim.fn.line "w0", vim.fn.line "w$", vim.fn.screenchar(1, 1) }
  end)
  assert(positions[30][1] > positions[1][1])
  save("positions", positions)
elseif mode == "chapter" then
  time("chapter", 1, function()
    edit(extra)
  end)
  assert(vim.fn.eval "b:vimtex.tex" == main)
  local line = vim.fn.search(
    [=[\\begin{\%(equation\|align\|enumerate\|itemize\)\*\?}]=],
    "nw"
  )
  assert(line > 0, "no nested environment")
  vim.api.nvim_win_set_cursor(0, { line + 1, 0 })
  local function surrounding(n)
    call(
      "environment",
      n,
      "env",
      "get_surrounding",
      "vimtex#env#get_surrounding",
      "normal"
    )
  end
  surrounding(1)
  surrounding(200)
  save("environment", value(), function(d)
    assert(d.lnum)
    return { d.name, d.lnum, d.cnum }
  end)
elseif mode == "editing" then
  local text = vim.fn.getline(3)
  local brace = text:find("{", 1, true)
  local function move(pos)
    vim.api.nvim_win_set_cursor(0, { 3, pos - 1 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = 0, modeline = false })
  end
  move(brace)
  time("pair", 200, function()
    move(brace)
  end)
  assert(vim.w.vimtex_match_id1 and vim.w.vimtex_match_id2)
  time("plain", 200, function(i)
    move(1 + i % 8)
  end)
  assert(not vim.w.vimtex_match_id1)
  local column = text:find("$", 1, true) + 2
  local function mathzone(n)
    call(
      "mathzone",
      n,
      "syntax",
      "in_mathzone",
      "vimtex#syntax#in_mathzone",
      3,
      column
    )
  end
  mathzone(1)
  mathzone(500)
  assert(value() == true or value() == 1)
  local indents = {}
  for _, count in ipairs { 32, 128, 512 } do
    local block = { [[\begin{align}]], [[  x &= a \\]] }
    for _ = 1, count do
      block[#block + 1] = [[    &= b \\]]
    end
    block[#block + 1] = [[\end{align}]]
    vim.api.nvim_buf_set_lines(0, 2, -2, false, block)
    local row = 4 + count
    vim.api.nvim_win_set_cursor(0, { row, 0 })
    for _, calls in ipairs { 1, 15 } do
      call(
        "align_" .. count,
        calls,
        "indent.tex",
        "indent",
        "VimtexIndent",
        row
      )
    end
    indents[#indents + 1] = value()
  end
  save("align", indents)
elseif mode == "omni" then
  -- Exercise both phases of the actual editor-facing completion interface.
  vim.api.nvim_buf_set_lines(0, 1, 1, false, { [[\a ]] })
  vim.api.nvim_win_set_cursor(0, { 2, 2 })
  vim.cmd [[
    function! BenchOmni() abort
      let start = vimtex#complete#omnifunc(1, '')
      if start != 1 | throw 'unexpected start column ' . start | endif
      return vimtex#complete#omnifunc(0, 'a')
    endfunction
  ]]
  result.omni = vim.fn.BenchTime("BenchOmni", {}, 1)
  result.omni_again = vim.fn.BenchTime("BenchOmni", {}, 5)
  save("omni", vim.g.bench_last, word)
elseif mode == "cite_omni" then
  -- Include conversion to the editor's completion list, even for large libraries.
  vim.cmd [[
    function! BenchCite(base) abort
      let start = vimtex#complete#omnifunc(1, '')
      if start != 6 | throw 'unexpected start column ' . start | endif
      return vimtex#complete#omnifunc(0, a:base)
    endfunction
  ]]
  local function query(base)
    vim.api.nvim_buf_set_lines(0, 3, 4, false, { [[\cite{]] .. base .. "}" })
    vim.api.nvim_win_set_cursor(0, { 4, 6 + #base })
  end
  query ""
  result.cite_omni = vim.fn.BenchTime("BenchCite", { "" }, 1)
  result.cite_omni_again = vim.fn.BenchTime("BenchCite", { "" }, 4)
  local candidates = vim.g.bench_last
  save("citations", candidates, word)
  local key = word(candidates[1])
  query(key)
  result.cite_omni_filter = vim.fn.BenchTime("BenchCite", { key }, 6)
  save("filtered", vim.g.bench_last, word)
else
  error(mode)
end
assert(vim.v.errmsg == "", vim.v.errmsg)
assert(
  vim.fn.writefile(
    { vim.json.encode { metrics = result, counts = checks } },
    output
  ) == 0
)
