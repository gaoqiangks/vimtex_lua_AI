local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
vim.opt.runtimepath:prepend(root)
vim.g.tex_flavor = "latex"
vim.g.vimtex_root_auto_add_enabled = 0
vim.g.vimtex_cache_persistent = 0
vim.g.vimtex_compiler_enabled = 0
vim.g.vimtex_view_enabled = 0
vim.o.swapfile = false
vim.cmd "filetype plugin on"

local dir = vim.fn.tempname() .. " my paper"
vim.fn.mkdir(dir .. "/chapters", "p")
vim.fn.mkdir(dir .. "/db", "p")
vim.g.vimtex_cache_root = dir .. "/cache"
local function write(file, lines)
  assert(
    vim.fn.writefile(
      vim.split(table.concat(lines, "\n"), "\n"),
      dir .. "/" .. file
    ) == 0
  )
end
local function read(file)
  return table.concat(vim.fn.readfile(dir .. "/" .. file), "\n")
end
local function edit(file)
  vim.cmd("silent edit! " .. vim.fn.fnameescape(dir .. "/" .. file))
end

local log = require "vimtex.log"
log.set_silent()
local function run(cmd, level, message)
  local before = #log.get()
  local cwd = vim.fn.getcwd()
  vim.cmd("VimtexBibExport" .. (cmd or ""))
  assert(vim.fn.getcwd() == cwd)
  local result = log.get()[#log.get()]
  assert(#log.get() > before)
  assert(result.type == (level or "info"), result.msg[1])
  if message then
    assert(result.msg[1]:find(message, 1, true), result.msg[1])
  end
end

local function tests()
  local article = table.concat({
    "@Article{key:one,",
    "  title = {{Mixed} Case, crossref = {ignored}},",
    '  journal = abbrev # " 2026",',
    "  author = {张三},",
    "  year = 2026,",
    "}",
  }, "\n")
  local parent = "@book{parent, title = {Parent}}"
  local child = '@inbook(child, title = "Part (I)", crossref = {parent})'
  write("db/ref.bib", {
    "@comment{ @book{unused, title={not a record}} }",
    '@string{base = "Journal"}',
    '@string{abbrev = base # " of Tests"}',
    '@string{unusedstring = "Unused"}',
    parent,
    article,
    child,
    "@book{other, title={Other}}",
    "@book{uncited, title={Unused}}",
  })
  local original = read "db/ref.bib"
  write("paper.tex", {
    [[\documentclass{article}]],
    [[\begin{document}]],
    [[\citep*[see][42]{key:one,]],
    [[   child, key:one} % \cite{ignored}]],
    [[\input{chapters/part}]],
    [[\begin{verbatim}]],
    [[\cite{ignored}]],
    [[\end{verbatim}]],
    [[\verb|\cite{ignored}| \\cite{ignored}]],
    [[\bibliography{db/ref}]],
    [[\end{document}]],
    [[\cite{ignored}]],
  })
  write("chapters/part.tex", {
    [[% !TEX root = ../paper.tex]],
    [[\parencites(see)[2]{key:one}[3]{other}]],
  })
  edit "chapters/part.tex"
  assert(vim.b.vimtex.tex == dir .. "/paper.tex")
  assert(not package.loaded["vimtex.bib.export"])
  run(nil, "info", "4 bibliography entries")
  local exported = read "ref-cited.bib"
  assert(exported:find(article, 1, true))
  assert(exported:find(child, 1, true) < exported:find(parent, 1, true))
  assert(
    exported:find("@string{base", 1, true)
      < exported:find("@string{abbrev", 1, true)
  )
  assert(exported:find("@book{other", 1, true))
  assert(not exported:find "unused" and not exported:find "uncited")
  assert(not exported:find "@comment")
  vim.cmd "BibExport submission.bib"
  assert(read "submission.bib" == exported)
  write("submission.bib", { "previous export" })
  vim.cmd "BibExport! submission.bib"
  assert(read "submission.bib" == exported)
  run("", "error", "File exists")
  run("! db/ref.bib", "error", "source bibliography")
  assert(read "db/ref.bib" == original)
  run [[ chapters/my\ submission.bib]]
  assert(read "chapters/my submission.bib" == exported)

  -- Read unsaved text in an included buffer, including newly missing keys.
  vim.api.nvim_buf_set_lines(0, 1, -1, false, { [[\nocite{missing}]] })
  run("!", "error", "missing")
  assert(read "ref-cited.bib" == exported)
  vim.api.nvim_buf_set_lines(0, 1, -1, false, { [[\textcite{child}]] })
  run("!", "info", "3 bibliography entries")
  assert(not read("ref-cited.bib"):find("@book{other", 1, true))

  write("multi.tex", {
    [[\documentclass{article}]],
    [[\addbibresource[location=local]{db/ref.bib}]],
    [[\addbibresource{db/extra.bib}]],
    [[\begin{document}]],
    [[\autocite{other, data}]],
    [[\end{document}]],
  })
  write("db/extra.bib", {
    "@book{other,title={Duplicate}}",
    "@misc{data,xdata={first,second}}",
    "@xdata{first,year=2001}",
    "@xdata{second,year=2002}",
  })
  edit "multi.tex"
  run("", "warning", "other")
  local multi = read "multi-cited.bib"
  assert(multi:find("@book{other, title={Other}}", 1, true))
  assert(not multi:find "Duplicate")
  assert(
    multi:find("@xdata{first", 1, true) and multi:find("@xdata{second", 1, true)
  )
  run("! db/extra.bib", "error", "source bibliography")

  write("all.tex", {
    [[\documentclass{article}]],
    [[\bibliography{db/ref}]],
    [[\begin{document}\nocite{*}\end{document}]],
  })
  edit "all.tex"
  run(" complete", "info", "5 bibliography entries")
  assert(read("complete.bib"):find("uncited", 1, true))
  vim.api.nvim_buf_set_lines(0, 2, -1, false, { [[% \cite{key:one}]] })
  run("! complete", "error", "No citations")
  assert(read("complete.bib"):find("uncited", 1, true))

  -- Fresh AUX files resolve user-defined citation macros. An edit makes
  -- those files stale, so the source scanner must take over.
  write("macros.tex", {
    [[\documentclass{article}]],
    [[\newcommand{\showref}[1]{\cite{#1}}]],
    [[\bibliography{db/ref}]],
    [[\begin{document}\showref{other}\end{document}]],
  })
  write(
    "macros.aux",
    { [[\@input{chapters/part.aux}]], [[\abx@aux@cite{0}{parent}]] }
  )
  write("chapters/part.aux", { [[\citation{other}]] })
  assert(vim.uv.fs_utime(dir .. "/macros.tex", 1500000000, 1500000000))
  edit "macros.tex"
  run(" from-aux", "info", "2 bibliography entries")
  assert(read("from-aux.bib"):find(parent, 1, true))
  vim.api.nvim_buf_set_lines(0, 3, -1, false, { [[\cite{key:one}]] })
  run("! from-aux", "info", "1 bibliography entry")
  assert(read("from-aux.bib"):find(article, 1, true))

  -- Split both a header and a field across the 256 KiB read boundary.
  write("large.bib", {
    string.rep(" ", 256 * 1024 - 4),
    "@book{needed, title={" .. string.rep("x", 256 * 1024) .. "}}",
    "@book{extra, title={Unrelated}}",
  })
  write("large.tex", {
    [[\documentclass{article}]],
    [[\bibliography{large}]],
    [[\begin{document}\cite{needed}\end{document}]],
  })
  edit "large.tex"
  vim.cmd "BibExport"
  local data = read "large-cited.bib"
  assert(data == "@book{needed, title={" .. string.rep("x", 256 * 1024) .. "}}")
  local buf = vim.fn.bufadd(dir .. "/large.bib")
  vim.fn.bufload(buf)
  vim.api.nvim_buf_set_lines(
    buf,
    0,
    -1,
    false,
    { "@book{needed, title={Edited}}" }
  )
  run "!"
  assert(read "large-cited.bib" == "@book{needed, title={Edited}}")
  vim.api.nvim_buf_set_lines(
    buf,
    0,
    -1,
    false,
    { "@book{needed, title={Oops}" }
  )
  run("!", "error", "Unclosed BibTeX entry")
  assert(read "large-cited.bib" == "@book{needed, title={Edited}}")
end

local ok, err = xpcall(tests, debug.traceback)
vim.cmd "silent %bwipeout!"
assert(vim.fn.delete(dir, "rf") == 0)
assert(ok, err)
