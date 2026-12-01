set nocompatible
let &rtp = '../..,' . &rtp
filetype plugin on

nnoremap q :qall!<cr>

silent edit test-args.tex

if empty($INMAKE) | finish | endif

let s:cmd = v:lua.require('vimtex.cmd').get_at(6, 1)
call assert_equal('LucidaBrightOT', s:cmd.args[0].text)
call assert_match('BoldItalicFont', s:cmd.opts[0].text)

let s:cmd = v:lua.require('vimtex.cmd').get_at(11, 1)
call assert_equal('helloworld', s:cmd.args[0].text)
call assert_match('BoldItalicFont', s:cmd.opts[0].text)

let s:cmd = v:lua.require('vimtex.cmd').get_at(17, 1)
call assert_equal('\begin{textblock*}{3in}[0,0](3in,1in)', s:cmd.text)
call assert_equal(1, len(s:cmd.args_parens))
call assert_equal('(3in,1in)', s:cmd.args_parens[0].text)

let s:cmd = v:lua.require('vimtex.cmd').get_at(21, 1)
call assert_equal('\test', s:cmd.text)

" A paren group that does not touch the command must not be captured
let s:cmd = v:lua.require('vimtex.cmd').get_at(23, 1)
call assert_equal('\varepsilon', s:cmd.text)
call assert_equal(0, len(s:cmd.args_parens))

%delete _
call setline(1, '\test{valid}[unfinished')
let s:cmd = v:lua.require('vimtex.cmd').get_at(1, 1)
call assert_equal('\test{valid}', s:cmd.text)
call assert_equal([], s:cmd.opts)

call setline(1, '\test{unfinished')
let s:cmd = v:lua.require('vimtex.cmd').get_at(1, 1)
call assert_equal('\test', s:cmd.text)
call assert_equal([], s:cmd.args)

call v:lua.require('vimtex.test').finished()
