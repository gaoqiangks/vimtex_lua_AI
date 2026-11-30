set nocompatible
set runtimepath^=../..
filetype plugin indent on
syntax on

set shiftwidth=4
set expandtab

new
setfiletype tex
call setline(1, [
      \ '\begin{itemize}',
      \ '    \item first',
      \ '        continuation',
      \ '\end{itemize}',
      \])

call cursor(3, 1)
call feedkeys('A' . "\<CR>" . '\item' . "\<Esc>", 'xt')
call assert_equal('    \item', getline(4))

for width in [6, 0]
  let g:vimtex_indent_item_continuation = width
  %delete _
  call setline(1, [
        \ '\begin{quote}', '\begin{itemize}', '\item first',
        \ 'continuation', '\begin{enumerate}', '\item nested',
        \ 'nested continuation', '\end{enumerate}', '\item second',
        \ 'continuation', '\end{itemize}', '\end{quote}',
        \])
  silent normal! gg=G
  let body = 8 + width
  let nested = body + 4
  call assert_equal([0, 4, 8, body, body, nested, nested + width,
        \ body, 8, body, 4, 0], map(range(1, 12), 'indent(v:val)'))
  call cursor(3, 1)
  call feedkeys('A' . "\<CR>" . 'more' . "\<Esc>", 'xt')
  call assert_equal(repeat(' ', body) . 'more', getline(4))
endfor

let g:vimtex_indent_item_continuation = 'text'
%delete _
call setline(1, [
      \ '\begin{itemize}', '\item[甲]  First', 'Second', '', 'Third',
      \ '\begin{enumerate}', '\item inner', 'more', '\end{enumerate}',
      \ '\item next', 'last', '\end{itemize}',
      \])
silent normal! gg=G
let body = strdisplaywidth('    \item[甲]  ')
call assert_equal([0, 4, body, 0, body, body, body + 4, body + 10,
      \ body, 4, 10, 0], map(range(1, 12), 'indent(v:val)'))

call cursor(2, 1)
call feedkeys("A\<CR>First continuation\<CR>\<CR>Next paragraph\<Esc>", 'xt')
call assert_equal([body, 0, body], map(range(3, 5), 'indent(v:val)'))

call v:lua.require('vimtex.test').finished()
