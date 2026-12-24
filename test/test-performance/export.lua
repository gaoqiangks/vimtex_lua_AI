-- One independent :BibExport sample. Only the command is inside the timer.
local runtime = arg[1]
  or vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, "p")
vim.env.XDG_CACHE_HOME = dir .. "/cache"
vim.opt.runtimepath:prepend(runtime)
vim.opt.runtimepath:append(runtime .. "/after")
vim.cmd "filetype plugin indent on"
vim.cmd "syntax enable"
vim.cmd "runtime plugin/vimtex.lua"

local function write(name, lines)
  assert(vim.fn.writefile(lines, dir .. "/" .. name) == 0)
end

local function benchmark()
  -- Match the article layout in compare.py. Spread 100 keys across the
  -- library so the last cited article is close to the end of the file.
  local library = assert(io.open(dir .. "/ref.bib", "wb"))
  local expected = {}
  for i = 0, 49999 do
    local record = ([[@article{paper%06d,
  author = {Doe, Jane and Writer, Alex},
  title = {Sample document %d with a unique title},
  journal = {Journal of Examples},
  year = {%d},
  volume = {%d},
  pages = {10--25}
}]]):format(i, i, 1980 + i % 45, 1 + i % 100)
    assert(library:write(record, "\n"))
    if i % 500 == 0 then
      expected[#expected + 1] = record
    end
  end
  assert(library:close())
  local main = { [[\documentclass{article}]], [[\begin{document}]] }
  for chapter = 0, 9 do
    local part = { [[% \cite{paper000001}]] }
    for i = 0, 9 do
      part[#part + 1] = ("\\cite{paper%06d}"):format((10 * chapter + i) * 500)
    end
    write("part" .. chapter .. ".tex", part)
    main[#main + 1] = "\\input{part" .. chapter .. "}"
  end
  main[#main + 1] = [[\cite{paper000000}]]
  main[#main + 1] = [[\bibliography{ref}]]
  main[#main + 1] = [[\end{document}]]
  write("paper.tex", main)
  vim.cmd("silent edit " .. vim.fn.fnameescape(dir .. "/paper.tex"))
  assert(vim.fn.exists ":BibExport" == 2)
  collectgarbage "collect"
  local start = vim.uv.hrtime()
  vim.cmd "silent BibExport"
  local ms = (vim.uv.hrtime() - start) / 1e6
  local output = assert(io.open(dir .. "/ref-cited.bib", "rb"))
  local contents = output:read "*a"
  output:close()
  assert(
    #expected == 100 and contents == table.concat(expected, "\n\n") .. "\n"
  )
  io.write(vim.json.encode { entries = #expected, ms = ms }, "\n")
end

local ok, err = xpcall(benchmark, debug.traceback)
vim.cmd "silent %bwipeout!"
vim.fn.delete(dir, "rf")
assert(ok, err)
