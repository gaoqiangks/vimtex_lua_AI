set runtimepath^=../..
filetype plugin on
let g:vimtex_view_method = 'lektra'
let g:vimtex_view_lektra_options = '--layout single'

" Capture the actual argv from :VimtexView, including paths containing spaces.
let s:dir = tempname() . ' lektra'
call mkdir(s:dir, 'p')
let g:vimtex_view_lektra_exe = s:dir . '/custom viewer'
let g:vimtex_cache_root = s:dir . '/cache'
let $VIMTEX_LEKTRA_ARGS = s:dir . '/args'
let $VIMTEX_LEKTRA_IPC = s:dir . '/running'
let s:path = $PATH
let $PATH = s:dir . ':' . $PATH
call writefile(['#!/bin/sh', 'if [ "$1" = --help ]; then echo --synctex-forward; exit; fi',
      \ 'printf "%s\n" "$@" > "$VIMTEX_LEKTRA_ARGS.tmp"',
      \ 'mv "$VIMTEX_LEKTRA_ARGS.tmp" "$VIMTEX_LEKTRA_ARGS"'], g:vimtex_view_lektra_exe)
call writefile(['#!/bin/sh', 'test -f "$VIMTEX_LEKTRA_IPC"'], s:dir . '/pgrep')
call setfperm(g:vimtex_view_lektra_exe, 'rwx------')
call setfperm(s:dir . '/pgrep', 'rwx------')
let s:pdf = s:dir . '/output file.pdf'
call writefile([], s:pdf)
silent edit main.tex
call cursor(7, 3)
let s:forward = ['--synctex-forward', s:pdf . '#' . expand('%:p') . ':7:3']
let s:prefix = ['--single-instance', '--socket', 'vimtex-lektra-' . sha256(s:pdf)[:15]]

function! s:view_args() abort
  call delete($VIMTEX_LEKTRA_ARGS)
  execute 'VimtexView' s:pdf
  call assert_equal(0, wait(3000, { -> filereadable($VIMTEX_LEKTRA_ARGS) }))
  return filereadable($VIMTEX_LEKTRA_ARGS) ? readfile($VIMTEX_LEKTRA_ARGS) : []
endfunction

call assert_equal(s:prefix + ['--layout', 'single'] + s:forward, s:view_args())
let g:vimtex_view_forward_search_on_start = 0
call assert_equal(s:prefix + ['--layout', 'single', s:pdf], s:view_args())
call writefile([], $VIMTEX_LEKTRA_IPC)
call writefile([], fnamemodify(s:pdf, ':r') . '.synctex.gz')
call assert_equal(s:prefix + s:forward, s:view_args())
call delete($VIMTEX_LEKTRA_IPC)
call writefile(['#!/bin/sh', 'if [ "$1" = --help ]; then echo usage; exit; fi',
      \ 'printf "%s\n" "$@" > "$VIMTEX_LEKTRA_ARGS.tmp"',
      \ 'mv "$VIMTEX_LEKTRA_ARGS.tmp" "$VIMTEX_LEKTRA_ARGS"'], g:vimtex_view_lektra_exe)
let g:vimtex_view_forward_search_on_start = 1
silent VimtexReloadState
call assert_equal(s:prefix + ['--layout', 'single', s:pdf], s:view_args())
" Run the command from Lektra's editor_command in a separate Neovim.
" A stale socket and a non-TeX foreground buffer must not hide the project.
call writefile([s:dir . '/stale.socket'], g:vimtex_cache_root . '/nvim_servernames.log')
let s:target = fnamemodify('included.tex', ':p')
enew
let s:exit = []
let s:child = jobstart([v:progpath, '--clean', '--headless',
      \ '--cmd', 'set runtimepath^=' . fnameescape(fnamemodify('../..', ':p')),
      \ '--cmd', 'let g:vimtex_cache_root = ' . string(g:vimtex_cache_root),
      \ '-c', 'VimtexInverseSearch 3 ' . string(s:target)],
      \ {'on_exit': {job, code, event -> add(s:exit, code)}})
call assert_equal(0, wait(5000, { -> expand('%:p') ==# s:target && line('.') == 3 }))
call assert_equal(0, wait(3000, { -> !empty(s:exit) }))
call assert_equal([0], s:exit)
let $PATH = s:path
call delete(s:dir, 'rf')
call v:lua.require('vimtex.test').finished()
