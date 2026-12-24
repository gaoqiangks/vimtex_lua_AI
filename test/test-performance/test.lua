local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h:h")
vim.opt.runtimepath:prepend(root)
vim.g.vimtex_cache_persistent = 0
vim.g.vimtex_view_enabled = 0
vim.g.vimtex_root_auto_add_enabled = 0
vim.o.swapfile = false
vim.cmd "filetype plugin on"

local directory = vim.fn.tempname()
vim.fn.mkdir(directory, "p")
vim.g.vimtex_cache_root = directory .. "/cache"

local function write(name, lines, timestamp)
  local file = directory .. "/" .. name
  vim.fn.writefile(lines, file)
  if timestamp then
    assert(vim.uv.fs_utime(file, timestamp, timestamp))
  end
  return file
end

local function test(name, callback)
  local ok, message = xpcall(callback, debug.traceback)
  if not ok then
    vim.fn.assert_report(name .. ": " .. message)
  end
end

local util = require "vimtex.util"
local tex = require "vimtex.parser.tex"

test("text reader preserves Vim readfile semantics", function()
  for _, text in ipairs {
    "",
    "one",
    "one\n",
    "\n\n",
    "one\r\ntwo\r\n",
    "one\0two\nthree",
    "one\r",
    string.rep("long line", 10000),
  } do
    local file = directory .. "/reader"
    local fd = assert(vim.uv.fs_open(file, "w", 420))
    assert(vim.uv.fs_write(fd, text, 0))
    assert(vim.uv.fs_close(fd))
    vim.fn.assert_equal(vim.fn.readfile(file), util.readfile(file))
  end
  local lines, readable = util.readfile(directory .. "/absent")
  assert(not readable and #lines == 0)
end)

local main = write("main.tex", {
  "\\documentclass{article}",
  "\\input{settings}",
  "\\begin{document}",
  "\\input{child}",
  "\\end{document}",
}, 1700000010)
write("settings.tex", { "\\newcommand{\\fromsettings}{Old}" }, 1700000010)
write("child.tex", {
  "\\section{Alpha}",
  "\\newcommand{\\oldchild}{Old}",
  "\\bibitem{first} First",
}, 1700000010)
vim.cmd("silent edit " .. vim.fn.fnameescape(main))

test("a candidate rebuild checks each source once", function()
  local complete = require "vimtex.complete"
  local stat, checked = vim.uv.fs_stat, {}
  local ok, err = pcall(function()
    vim.uv.fs_stat = function(path, ...)
      if path:sub(-4) == ".tex" then
        checked[path] = (checked[path] or 0) + 1
      end
      return stat(path, ...)
    end
    assert(#complete.complete("cmd", "oldchild") == 1)
  end)
  vim.uv.fs_stat = stat
  assert(ok, err)
  for _, name in ipairs { "main.tex", "settings.tex", "child.tex" } do
    assert(checked[directory .. "/" .. name] == 1, name)
  end
end)

test(
  "repeated inputs preserve order and a consistent source snapshot",
  function()
    local input = [[\input{shared}]]
    local file = write("repeated.tex", { input, "between", input })
    local child = write("shared.tex", { "old", [[\input{repeated}]] })
    local opts = { root = directory, detailed = false }
    local signature, lines = tex.snapshot(file, opts)
    assert(vim.deep_equal(tex.parse_files(file, opts), { file, child }))
    write("shared.tex", { "new content" })
    assert(signature ~= tex.signature(file, opts))
    assert(vim.deep_equal(lines(), {
      input,
      "old",
      [[\input{repeated}]],
      "between",
      input,
      "old",
      [[\input{repeated}]],
    }))
    assert(vim.deep_equal(tex.parse(file, opts), {
      input,
      "new content",
      "between",
      input,
      "new content",
    }))
    assert(vim.deep_equal(tex.parse(file, { root = directory }), {
      { file, 1, input },
      { child, 1, "new content" },
      { file, 2, "between" },
      { file, 3, input },
      { child, 1, "new content" },
    }))
  end
)

test("preamble refreshes included files with older mtimes", function()
  local options = { root = directory }
  local initial = tex.parse_preamble(main, options)
  assert(table.concat(initial, "\n"):find("Old", 1, true))
  write("settings.tex", { "\\newcommand{\\fromsettings}{New}" }, 1700000000)
  local refreshed = tex.parse_preamble(main, options)
  assert(table.concat(refreshed, "\n"):find("New", 1, true))
  refreshed[1] = "mutated"
  assert(
    tex.parse_preamble(main, { root = directory, cached = true })[1]
      ~= "mutated"
  )
end)

test(
  "parallel preamble checks retry failed requests and detect restores",
  function()
    local root_file = write("parallel.tex", {
      [[\input{parallel-settings}]],
      [[\begin{document}]],
    })
    local child = write("parallel-settings.tex", { "before" }, 1700000000)
    local is_9p, stat = util.is_9p, vim.uv.fs_stat
    local requests = 0
    local ok, err = pcall(function()
      util.is_9p = function()
        return true
      end
      local function content()
        return table.concat(
          tex.parse_preamble(root_file, { root = directory }),
          "\n"
        )
      end
      assert(content():find("before", 1, true))
      vim.uv.fs_stat = function(path, callback)
        if path == child and callback then
          requests = requests + 1
          if requests == 1 then
            return nil
          end
        end
        return stat(path, callback)
      end
      write("parallel-settings.tex", { "after" }, 1500000000)
      assert(content():find("after", 1, true))
      assert(vim.fn.delete(child) == 0)
      assert(not content():find("after", 1, true))
      write("parallel-settings.tex", { "restored" }, 1400000000)
      assert(content():find("restored", 1, true))
      assert(requests == 3)
    end)
    util.is_9p, vim.uv.fs_stat = is_9p, stat
    assert(ok, err)
  end
)

test(
  "project caches refresh child changes, deletion, and recreation",
  function()
    local parser = require "vimtex.parser"
    local complete = require "vimtex.complete"
    assert(#complete.complete("cmd", "oldchild") == 1)
    assert(#complete.complete("bib", "first") == 1)
    local function has_section(title)
      for _, entry in ipairs(parser.toc()) do
        if entry.title == title then
          return true
        end
      end
      return false
    end
    assert(has_section "Alpha")
    write("child.tex", {
      "\\section{Beta}",
      "\\newcommand{\\newchild}{New}",
      "\\bibitem{second} Second",
    }, 1700000000)
    assert(has_section "Beta")
    assert(not has_section "Alpha")
    assert(#complete.complete("cmd", "oldchild") == 0)
    assert(#complete.complete("cmd", "newchild") == 1)
    assert(#complete.complete("bib", "first") == 0)
    local candidates = complete.complete("bib", "second")
    assert(#candidates == 1)
    candidates[1].word = "mutated"
    assert(complete.complete("bib", "second")[1].word == "second")
    assert(vim.fn.delete(directory .. "/child.tex") == 0)
    assert(#complete.complete("cmd", "newchild") == 0)
    assert(not has_section "Beta")
    write(
      "child.tex",
      { "\\section{Restored}", "\\newcommand{\\restoredchild}{Restored}" },
      1699999990
    )
    assert(#complete.complete("cmd", "restoredchild") == 1)
    assert(has_section "Restored")
  end
)

test(
  "file completion respects hidden files, symlinks, and wildignore",
  function()
    vim.fn.mkdir(directory .. "/images/sub", "p")
    vim.fn.mkdir(directory .. "/images/.hidden", "p")
    write("images/sub/a.png", {})
    write("images/sub/UPPER.PNG", {})
    write("images/sub/skip.png", {})
    write("images/sub/not-an-image.txt", {})
    write("images/.hidden/invisible.png", {})
    write("images/.invisible.png", {})
    local images = directory .. "/images"
    -- A directory symlink is a valid source of graphics. A cycle must terminate.
    if vim.fn.has "win32" == 0 then
      assert(vim.uv.fs_symlink(images .. "/sub", images .. "/linked"))
      assert(vim.uv.fs_symlink(images, images .. "/sub/cycle"))
    end
    local files = util.find_files(images, { png = true }, true)
    assert(vim.tbl_contains(files, images .. "/sub/a.png"))
    assert(vim.tbl_contains(files, images .. "/sub/UPPER.PNG"))
    assert(not vim.tbl_contains(files, images .. "/.invisible.png"))
    assert(not vim.tbl_contains(files, images .. "/.hidden/invisible.png"))
    if vim.fn.has "win32" == 0 then
      assert(vim.tbl_contains(files, images .. "/linked/a.png"))
      assert(vim.uv.fs_unlink(images .. "/sub/cycle"))
    end
    local ignore = vim.o.wildignore
    vim.o.wildignore = "*skip.png"
    local filtered = util.find_files(images, { png = true }, true)
    vim.o.wildignore = ignore
    assert(not vim.tbl_contains(filtered, images .. "/sub/skip.png"))
    write("images/new.png", {})
    assert(
      vim.tbl_contains(
        util.find_files(images, { png = true }, true),
        images .. "/new.png"
      )
    )
  end
)

test(
  "9p completion sees filesystem changes and honors traversal rules",
  function()
    if vim.fn.has "linux" == 0 or vim.fn.executable "rg" == 0 then
      return
    end
    local images = directory .. "/mounted images"
    vim.fn.mkdir(images .. "/parts", "p")
    vim.fn.mkdir(images .. "/.private", "p")
    write("mounted images/.ignore", { "*.PNG" })
    write("mounted images/parts/first image.PNG", {})
    write("mounted images/parts/a\nb.png", {})
    write("mounted images/.private/hidden.png", {})
    assert(vim.uv.fs_symlink("parts", images .. "/alias"))
    local extensions = { png = true }
    -- Exercise the 9p selection on CI's local filesystem as well.
    local statfs = vim.uv.fs_statfs
    local ok, err = pcall(function()
      vim.uv.fs_statfs = function()
        return { type = 0x01021997 }
      end
      local function files()
        return util.find_files(images, extensions, true)
      end
      local expected = {
        images .. "/alias/a\nb.png",
        images .. "/alias/first image.PNG",
        images .. "/parts/a\nb.png",
        images .. "/parts/first image.PNG",
      }
      assert(vim.deep_equal(files(), expected))
      assert(vim.uv.fs_rename(expected[4], images .. "/parts/replacement.png"))
      write("mounted images/added.png", {})
      local changed = files()
      assert(#changed == 5 and changed[1] == images .. "/added.png")
      assert(not vim.tbl_contains(changed, expected[2]))
      assert(vim.tbl_contains(changed, images .. "/alias/replacement.png"))
      assert(vim.uv.fs_symlink(images, images .. "/parts/cycle"))
      assert(vim.deep_equal(files(), changed))
    end)
    vim.uv.fs_statfs = statfs
    assert(ok, err)
  end
)

test(
  "9p source checks preserve order and recover from late callbacks",
  function()
    local file = write("book.tex", {
      [[\input{one}]],
      [[\input{two}]],
      [[\input{three}]],
      [[\input{one}]],
    })
    local one = write("one.tex", { "one" })
    local two = write("two.tex", { "two" })
    write("three.tex", { "three" })
    local opts = { root = directory, detailed = false }
    local expected = tex.parse(file, opts)
    local is_9p, stat, wait = util.is_9p, vim.uv.fs_stat, vim.wait
    local ok, err = pcall(function()
      util.is_9p = function()
        return true
      end
      local queued = 0
      vim.uv.fs_stat = function(path, callback)
        if callback then
          queued = queued + 1
          return stat(path, callback)
        end
        return stat(path)
      end
      assert(vim.deep_equal(tex.parse(file, opts), expected))
      assert(queued == 3)
      assert(vim.fn.delete(two) == 0)
      assert(#tex.parse(file, opts) == #expected - 1)
      write("two.tex", { "replacement" }, 1600000000)
      assert(tex.parse(file, opts)[4] == "replacement")

      -- Lose one request, time out on another, then deliver a stale result.
      local late
      vim.uv.fs_stat = function(path, callback)
        if not callback then
          return stat(path)
        end
        if path == one then
          late = callback
          return true
        end
        return nil, "unavailable"
      end
      vim.wait = function()
        return false
      end
      local _, lines, signatures = tex.snapshot(file, opts)
      assert(lines()[2] == "one" and lines()[4] == "replacement")
      local before = signatures[one]
      late(nil, { type = "file", size = 999, mtime = { sec = 1, nsec = 0 } })
      assert(before and signatures[one] == before)
    end)
    util.is_9p, vim.uv.fs_stat, vim.wait = is_9p, stat, wait
    assert(ok, err)
  end
)

test(
  "bibliography discovery shares checks and detects older sources",
  function()
    local complete = require("vimtex.complete").complete
    write("first.bib", { "@book{bookone, title={One}}" })
    write("second.bib", { "@book{booktwo, title={Two}}" })
    local child = write("child.tex", { [[\bibliography{first}]] })
    local stat, readable = vim.uv.fs_stat, vim.fn.filereadable
    local checks, bib_checks = 0, 0
    local ok, err = pcall(function()
      vim.uv.fs_stat = function(path, ...)
        if path == child then
          checks = checks + 1
        end
        return stat(path, ...)
      end
      vim.fn.filereadable = function(path)
        if path == "first.bib" then
          bib_checks = bib_checks + 1
        end
        return readable(path)
      end
      assert(#complete("bib", "bookone") == 1)
      assert(checks == 1, checks)
      assert(bib_checks == 1, bib_checks)
    end)
    vim.uv.fs_stat, vim.fn.filereadable = stat, readable
    assert(ok, err)
    write("child.tex", { [[\bibliography{second}]] }, 1500000000)
    assert(#complete("bib", "bookone") == 0)
    assert(#complete("bib", "booktwo") == 1)
    assert(vim.fn.delete(child) == 0)
    assert(#complete("bib", "booktwo") == 0)
  end
)

test(
  "citation formats count characters and refresh between requests",
  function()
    local complete = require("vimtex.complete").complete
    write("authors.bib", { "@book{multi, author={周明é}, title={Book}}" })
    write("child.tex", { [[\bibliography{authors}]] })
    local options = vim.g.vimtex_complete_bib
    local ok, err = pcall(function()
      for _, length in ipairs { 2, 0, 5 } do
        vim.g.vimtex_complete_bib = vim.tbl_extend("force", options, {
          auth_len = length,
          menu_fmt = "@author_all",
        })
        local item = complete("bib", "multi")[1]
        assert(item.menu == (length == 2 and "周明" or "周明é"), item.menu)
      end
    end)
    vim.g.vimtex_complete_bib = options
    assert(ok, err)
  end
)

test("cached regex predicates preserve match() semantics", function()
  local ignorecase, cpoptions = vim.o.ignorecase, vim.o.cpoptions
  local ok, err = pcall(function()
    vim.opt.cpoptions:remove "l"
    local matches = require("vimtex.re").cached_match()
    for _, ignore in ipairs { false, true, false } do
      vim.o.ignorecase = ignore
      for _, pattern in ipairs { "sec", [[\Csec]], [[\cSEC]], [[\%#=1sec]] } do
        for _, text in ipairs { "SEC", "sec", "other" } do
          assert(matches(text, pattern) == (vim.fn.match(text, pattern) >= 0))
        end
      end
    end
    vim.opt.cpoptions:append "l"
    assert(matches("\t", [=[[\t]]=]))
    assert(not matches("t", [=[[\t]]=]))
  end)
  vim.o.ignorecase, vim.o.cpoptions = ignorecase, cpoptions
  assert(ok, err)
end)

test("bulk indentation rechecks verbatim rules and buffer contents", function()
  local lines = {
    [[\documentclass{article}]],
    [[\begin{document}]],
    [[\begin{quote}]],
  }
  for i = 1, 160 do
    lines[#lines + 1] = "paragraph " .. i
  end
  lines[#lines + 1] = [[\end{quote}]]
  lines[#lines + 1] = [[\end{document}]]
  local path = write("plain.tex", lines)
  local syntax = require "vimtex.syntax"
  local stack, queries = syntax.stack, 0
  local ok, err = pcall(function()
    vim.cmd "syntax enable"
    vim.cmd("silent edit " .. vim.fn.fnameescape(path))
    require("vimtex.indent.tex").setup()
    syntax.stack = function(...)
      queries = queries + 1
      return stack(...)
    end
    vim.cmd "silent normal! gg=G"
    assert(vim.fn.indent(5) == vim.fn.shiftwidth())
    assert(queries == 0, queries)

    local function check_region(start, finish)
      vim.api.nvim_buf_set_lines(
        0,
        3,
        6,
        false,
        { start, "      code", finish }
      )
      queries = 0
      vim.cmd "silent normal! gg=G"
      assert(queries > 0 and vim.fn.indent(5) == 6)
    end
    check_region([[\begin{Verbatim}]], [[\end{Verbatim}]])
    vim.api.nvim_buf_set_lines(0, 3, 6, false, { "START", "text", "STOP" })
    vim.cmd "syntax sync match texSync grouphere texVerbZone /START/"
    queries = 0
    vim.cmd "silent normal! gg=G"
    assert(queries > 0)
    vim.cmd "syntax sync clear texSync"
    vim.cmd "syntax region texVerbZoneExtra start=/START/ end=/STOP/"
    check_region("START", "STOP")
  end)
  syntax.stack = stack
  vim.cmd "bwipeout!"
  vim.cmd "syntax off"
  assert(ok, err)
end)

test(
  "bulk indentation with listings checks actual regions and custom rules",
  function()
    local lines = {
      [[\documentclass{article}]],
      [[\usepackage{listings}]],
      [[\begin{document}]],
      [[\begin{quote}]],
    }
    for i = 1, 150 do
      lines[#lines + 1] = "text " .. i
    end
    lines[#lines + 1] = [[\end{quote}]]
    lines[#lines + 1] = [[\end{document}]]
    local path = write("listing.tex", lines)
    local syntax = require "vimtex.syntax"
    local stack, queries = syntax.stack, 0
    local ok, err = pcall(function()
      vim.cmd "syntax enable"
      vim.cmd("silent edit " .. vim.fn.fnameescape(path))
      require("vimtex.indent.tex").setup()
      syntax.stack = function(...)
        queries = queries + 1
        return stack(...)
      end
      local function indent(first, last)
        vim.api.nvim_buf_set_lines(
          0,
          4,
          7,
          false,
          { first, "      code", last }
        )
        queries = 0
        vim.cmd "silent normal! gg=G"
      end
      indent("plain", "text")
      assert(queries == 0, queries)
      assert(vim.fn.indent(6) == vim.fn.shiftwidth())
      indent([[\begin{lstlisting}]], [[\end{lstlisting}]])
      assert(queries > 0 and vim.fn.indent(6) == 6)
      indent([[\lstinline|text|]], "text")
      assert(queries > 0)
      vim.cmd "syntax region texLstZone start=/START/ end=/STOP/"
      indent("START", "STOP")
      assert(queries > 0 and vim.fn.indent(6) == 6)
    end)
    syntax.stack = stack
    vim.cmd "bwipeout!"
    vim.cmd "syntax off"
    assert(ok, err)
  end
)

test("verbatim indentation avoids rescanning every preceding line", function()
  vim.cmd "enew"
  local syntax = require "vimtex.syntax"
  local stack, queries = syntax.stack, 0
  local ok, err = pcall(function()
    local indent = require "vimtex.indent.tex"
    indent.setup()
    local lines = { "BEGIN" }
    for _ = 1, 40 do
      lines[#lines + 1] = "   code"
    end
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.cmd "syntax region texVerbZone start=/BEGIN/ end=/END/"
    syntax.stack = function(...)
      queries = queries + 1
      return stack(...)
    end
    for i = 2, #lines do
      assert(indent.indent(i) == 3)
    end
    assert(queries <= 2 * #lines, queries)
  end)
  syntax.stack = stack
  vim.cmd "bwipeout!"
  assert(ok, err)
end)

test(
  "delimiter counts respect byte offsets, comments and case changes",
  function()
    local saved = vim.g.vimtex_indent_delims
    local ignore = vim.o.ignorecase
    vim.cmd "enew"
    local ok, err = pcall(function()
      vim.bo.shiftwidth = 2
      vim.g.vimtex_indent_delims = {
        open = { [[\%#=1OPEN]] },
        close = { [[\CEND]] },
        include_modified_math = 0,
      }
      local indent = require "vimtex.indent.tex"
      indent.setup()
      vim.api.nvim_buf_set_lines(0, 0, -1, false, {
        "  END中文OPENopen% END",
        "  end",
        "  ENDOPEN",
        "    ENDEND",
      })
      for _, value in ipairs { false, true, false } do
        vim.o.ignorecase = value
        assert(indent.indent(2) == (value and 6 or 4))
        assert(indent.indent(3) == 0)
        assert(indent.indent(4) == 0)
        assert(indent.indent(5) == 4)
      end
    end)
    vim.g.vimtex_indent_delims, vim.o.ignorecase = saved, ignore
    vim.cmd "bwipeout!"
    assert(ok, err)
  end
)

test(
  "quickfix resolves repeated box warnings and errors without a file",
  function()
    local warning = [[Overfull \hbox (2.0pt too wide) at line 3]]
    local first = write("one.tex", {})
    local second = write("two.tex", {})
    local log = write("boxes.log", {
      "header",
      "(" .. first,
      warning,
      ")",
      "(" .. second,
      warning,
    })
    vim.fn.setqflist({
      { text = warning, type = "W", lnum = 3 },
      { text = warning, type = "W", lnum = 3 },
      { text = "! Emergency stop.", type = "E" },
    }, "r")
    require("vimtex.qf.latexlog").fix_paths(main, log)
    local entries = vim.fn.getqflist()
    for i, file in ipairs { first, second, main } do
      assert(vim.api.nvim_buf_get_name(entries[i].bufnr) == file)
    end
    assert(entries[3].text == "Emergency stop (fatal error)!")
  end
)

test("syntax group lookup preserves ignorecase and regex semantics", function()
  vim.cmd "enew"
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "comment" })
  vim.cmd "syntax match texComment /comment/"
  local syntax = require "vimtex.syntax"
  local ignore_case = vim.o.ignorecase
  vim.o.ignorecase = true
  assert(syntax.in_group("texcomment", 1, 1))
  vim.o.ignorecase = false
  assert(not syntax.in_group("texcomment", 1, 1))
  assert(syntax.in_group([[tex\%(Comment\)]], 1, 1))
  vim.o.ignorecase = ignore_case
  vim.bo.modified = false
end)

test("a completed compiler job only reports its result once", function()
  vim.g.vimtex_compiler_method = "generic"
  vim.g.vimtex_compiler_generic = {
    command = "printf '%s\\n' vimtex_compiler_callback_compiling vimtex_compiler_callback_success",
  }
  local file = write("callback.tex", {
    "\\documentclass{article}",
    "\\begin{document}",
    "content",
    "\\end{document}",
  })
  vim.cmd("silent edit " .. vim.fn.fnameescape(file))
  local successes, failures = 0, 0
  local autocmd = vim.api.nvim_create_autocmd("User", {
    pattern = { "VimtexEventCompileSuccess", "VimtexEventCompileFailed" },
    callback = function(args)
      if args.match == "VimtexEventCompileSuccess" then
        successes = successes + 1
      else
        failures = failures + 1
      end
    end,
  })
  local compiler = require("vimtex.state").get(vim.b.vimtex_id).compiler
  require("vimtex.compiler").compile_ss()
  assert(vim.wait(2000, function()
    return successes > 0 and not compiler.is_running()
  end))
  vim.wait(50, function()
    return false
  end)
  vim.api.nvim_del_autocmd(autocmd)
  vim.fn.assert_equal(1, successes)
  vim.fn.assert_equal(0, failures)
end)

test("same-directory operations do not emit DirChanged", function()
  local paths = require "vimtex.paths"
  local current = vim.fn.getcwd()
  local changes = 0
  local autocmd = vim.api.nvim_create_autocmd("DirChanged", {
    callback = function()
      changes = changes + 1
    end,
  })
  paths.pushd(current .. "/")
  paths.popd()
  vim.fn.assert_equal(0, changes)
  paths.pushd(directory)
  paths.pushd(directory .. "/")
  paths.popd()
  vim.fn.assert_equal(vim.fn.fnamemodify(directory, ":p:h"), vim.fn.getcwd())
  paths.popd()
  vim.fn.assert_equal(current, vim.fn.getcwd())
  vim.fn.assert_equal(2, changes)
  vim.api.nvim_del_autocmd(autocmd)
end)

test("relative paths respect directory boundaries", function()
  local paths = require "vimtex.paths"
  vim.fn.assert_equal(
    "../chapter-two/file.tex",
    paths.relative("/project/chapter-two/file.tex", "/project/chapter")
  )
  vim.fn.assert_equal(
    "../sibling/file.tex",
    paths.relative("/sibling/file.tex", "/project")
  )
  vim.fn.assert_equal("file.tex", paths.relative("/file.tex", "/"))
end)

vim.cmd "silent %bwipeout!"
vim.fn.delete(directory, "rf")
require("vimtex.test").finished()
