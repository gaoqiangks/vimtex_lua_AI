-- Run one workload per Neovim process. See the performance audit for commands.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
local fixtures = root .. "/test/"
local directory = vim.fn.tempname()
vim.fn.mkdir(directory, "p")
vim.opt.runtimepath:prepend(root)
vim.opt.runtimepath:append(root .. "/after")
vim.g.vimtex_cache_root = directory .. "/cache"
vim.g.vimtex_cache_persistent = 0
vim.g.vimtex_root_auto_add_enabled = 0
vim.g.vimtex_view_automatic = 0
vim.o.swapfile = false
vim.o.showmode = false
vim.cmd "filetype plugin indent on"
vim.cmd "syntax enable"

local results = { workload = arg[1] }
local function timed(name, callback)
  local start = vim.uv.hrtime()
  local result = callback()
  results[name] = (vim.uv.hrtime() - start) / 1e6
  return result
end

local function edit(path)
  vim.cmd("silent edit " .. vim.fn.fnameescape(path))
  assert(vim.b.vimtex_id, "VimTeX did not initialize")
end

local workloads = {}
function workloads.toc()
  timed("first_open_ms", function()
    edit(fixtures .. "test-toc-speed/main.tex")
  end)
  local function entries()
    return require("vimtex.toc").get_entries(false)
  end
  local first = timed("first_toc_ms", entries)
  assert(#first > 100 and first[#first].file:find("chapter99.tex", 1, true))
  results.entries = #first
  assert(#timed("repeat_toc_ms", entries) == #first)
end

function workloads.indent()
  edit(fixtures .. "test-indentation-timing/thesis.tex")
  assert(vim.bo.indentexpr:find("vimtex", 1, true))
  results.lines = vim.api.nvim_buf_line_count(0)
  local tick = vim.b.changedtick
  timed("reindent_ms", function()
    vim.cmd "silent normal! gg=G"
  end)
  assert(vim.b.changedtick > tick and vim.bo.modified)
end

function workloads.prose()
  local file = directory .. "/prose.tex"
  local lines = { [[\documentclass{article}]], [[\begin{document}]] }
  for i = 1, 200 do
    lines[#lines + 1] = "\\section{Section " .. i .. "}"
    lines[#lines + 1] = [[\begin{quote}]]
    lines[#lines + 1] = [[A paragraph with \emph{emphasis} and $a+b=c$.]]
    lines[#lines + 1] = [[Another line of text.]]
    lines[#lines + 1] = [[\end{quote}]]
  end
  lines[#lines + 1] = [[\end{document}]]
  vim.fn.writefile(lines, file)
  edit(file)
  timed("reindent_ms", function()
    vim.cmd "silent normal! gg=G"
  end)
  for i = 5, 1000, 5 do
    assert(vim.fn.indent(i) == vim.fn.shiftwidth())
    assert(vim.fn.indent(i + 2) == 0)
  end
end

function workloads.verbatim()
  local file = directory .. "/listing.tex"
  local lines = {
    [[\documentclass{article}]],
    [[\begin{document}]],
    [[\begin{verbatim}]],
  }
  for i = 1, 160 do
    lines[#lines + 1] = "  code  " .. i
  end
  lines[#lines + 1] = [[\end{verbatim}]]
  lines[#lines + 1] = [[\end{document}]]
  vim.fn.writefile(lines, file)
  edit(file)
  timed("verbatim_ms", function()
    vim.cmd "silent normal! gg=G"
  end)
  assert(vim.deep_equal(lines, vim.api.nvim_buf_get_lines(0, 0, -1, false)))
end

function workloads.fold()
  vim.g.vimtex_fold_enabled = 1
  edit(fixtures .. "test-indentation-timing/thesis.tex")
  assert(vim.wo.foldexpr:find("vimtex", 1, true))
  timed("recompute_ms", function()
    vim.cmd "silent normal! zX"
    assert(vim.fn.foldlevel(2) > 0)
  end)
end

function workloads.bib()
  local file = fixtures .. "common/huge.bib"
  local main = directory .. "/main.tex"
  vim.fn.writefile({
    [[\documentclass{article}]],
    [[\bibliography{references}]],
    [[\begin{document}]],
    [[\end{document}]],
  }, main)
  assert(vim.uv.fs_copyfile(file, directory .. "/references.bib"))
  edit(main)
  local complete = require("vimtex.complete").complete
  local function all()
    return complete("bib", "")
  end
  local first = timed("first_completion_ms", all)
  results.entries = #first
  assert(#first > 1000 and #timed("repeat_completion_ms", all) == #first)
  local filtered = timed("filtered_completion_ms", function()
    return complete("bib", "aroraLinearAlgebraicStructure2018")
  end)
  assert(
    #filtered == 1 and filtered[1].word == "aroraLinearAlgebraicStructure2018"
  )
  -- The source and the copy have distinct paths and parser cache keys.
  local function parse()
    return require("vimtex.parser.bib").parse(file)
  end
  assert(#timed("first_parse_ms", parse) == #first)
  assert(#timed("repeat_parse_ms", parse) == #first)
end

function workloads.editing()
  local file = directory .. "/main.tex"
  vim.fn.writefile({
    [[\documentclass{article}]],
    [[\begin{document}]],
    [[Plain text with {a pair}.]],
    [[\end{document}]],
  }, file)
  edit(file)
  vim.api.nvim_win_set_cursor(0, { 3, 16 })
  local highlight = require("vimtex.matchparen").highlight
  highlight()
  assert(vim.w.vimtex_match_id1 and vim.w.vimtex_match_id2)
  timed("match_pair_100_ms", function()
    for _ = 1, 100 do
      highlight()
    end
  end)
  vim.g.vimtex_auto_par_enabled = 1
  timed("type_par_ms", function()
    vim.api.nvim_feedkeys([[A \par next]] .. string.char(27), "xt", false)
  end)
  assert(vim.fn.getline(4) == [[\par]] and vim.fn.getline(5) == "next")

  -- Measure the last continuation in increasingly long align environments.
  for _, length in ipairs { 32, 128, 512 } do
    local lines = { [[\begin{align}]], [[  x &= a \\]] }
    for _ = 1, length do
      lines[#lines + 1] = [[    &= b \\]]
    end
    lines[#lines + 1] = [[\end{align}]]
    vim.api.nvim_buf_set_lines(0, 2, -2, false, lines)
    local row = 4 + length
    vim.api.nvim_win_set_cursor(0, { row, 0 })
    local indent = require("vimtex.indent.tex").indent
    local expected = indent(row)
    assert(expected == 4)
    timed("align_" .. length .. "_10_ms", function()
      for _ = 1, 10 do
        assert(indent(row) == expected)
      end
    end)
  end
end

function workloads.quickfix()
  local file = directory .. "/main.tex"
  vim.fn.writefile({ [[\documentclass{article}]] }, file)
  edit(file)
  local log = directory .. "/main.log"
  local lines = {}
  for i = 1, 500 do
    lines[#lines + 1] = file .. ":" .. i .. ": Undefined control sequence."
    lines[#lines + 1] = "l." .. i .. [[ \undefined]]
  end
  vim.fn.writefile(lines, log)
  timed("parse_log_ms", function()
    require("vimtex.qf.latexlog").addqflist(file, log)
  end)
  local entries = vim.fn.getqflist()
  assert(
    #entries == 500 and entries[500].lnum == 500 and entries[1].type == "E"
  )
end

local workload = assert(workloads[arg[1]], "unknown benchmark workload")
workload()
io.write(vim.json.encode(results), "\n")
vim.cmd "silent %bwipeout!"
assert(vim.fn.delete(directory, "rf") == 0)
