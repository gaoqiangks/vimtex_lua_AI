set nocompatible
let &rtp = '../..,' . &rtp
filetype plugin on
syntax on

lua << LUA
local test = require "vimtex.test"
require("vimtex.log").set_silent()
test.keys([[iabcd \par efgh]], "", [[abcd \par efgh]])
vim.cmd "VimtexAutoParToggle"
test.keys([[iabcd \par efgh]], "", { "abcd", [[\par]], "efgh" })
vim.cmd "undo"
vim.fn.assert_equal({ "" }, vim.api.nvim_buf_get_lines(0, 0, -1, false))
-- Force an insert-mode redraw boundary before typing the next word.
local redraw = vim.api.nvim_replace_termcodes("<Cmd>doautocmd TextChangedI<CR>", true, false, true)
test.keys([[iabcd \par ]] .. redraw .. "efgh", "", { "abcd", [[\par]], "efgh" })
test.keys([[iabcd \par]] .. redraw .. "agraph", "", [[abcd \paragraph]])
test.keys([[i  甲 \par 乙 \par 丙]], "", { "  甲", [[  \par]], "  乙", [[  \par]], "  丙" })
test.keys([[ia \par]], "", { "a", [[\par]] })
test.keys([[ia \par]] .. "\r" .. "b", "", { "a", [[\par]], "b" })
test.keys([[i\par xyz]], "", { [[\par]], "xyz" })
test.keys([[ia \par!]], "", { "a", [[\par]], "!" })
test.keys([[i\paragraph \parbox \\par % \par text]], "", [[\paragraph \parbox \\par % \par text]])
test.keys([[i\verb|\par text|]], "", [[\verb|\par text|]])
test.keys([[i50\% \par x]], "", { [[50\%]], [[\par]], "x" })
test.keys([[0wi\par ]], "abc xyz", { "abc", [[\par]], "xyz" })
vim.cmd "VimtexAutoParToggle"
test.keys([[ia \par b]], "", [[a \par b]])
test.finished()
LUA
