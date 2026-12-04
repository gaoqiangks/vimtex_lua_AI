set nocompatible
let &rtp = fnamemodify('../..', ':p') . ',' . &rtp
filetype plugin on
let g:vimtex_cache_persistent = 0

let s:dir = tempname()
call mkdir(s:dir)
execute 'lcd' fnameescape(s:dir)
call writefile(['\newtheorem{result}{Theorem}',
      \ '\newtheorem{custom}[result]% shared counter', '  {Main Claim}',
      \ '\Crefname{axiom}{Axiom}{Axioms}'], 'localdefs.sty')
call writefile(['\documentclass{article}', '\usepackage{localdefs}',
      \ '\begin{document}', '\section{Examples}\label{section}',
      \ '\input{body}', '\end{document}'], 'main.tex')
call writefile(['\begin{custom}', '% \end{custom}',
      \ '\verb|%\end{custom}| \label{eq:misleading}',
      \ '\begin{align}x=y\label{nested-equation}\end{align}',
      \ '\begin{enumerate}\item Text\label{item}\end{enumerate}',
      \ '\footnote{Text\label{note}}\label{after-note}', '\end{custom}',
      \ '\begin{table}\caption{Data}\label{data}\end{table}',
      \ '\begin{verbatim}', '\label{literal}', '\end{verbatim}'], 'body.tex')
call writefile(['\newlabel{section}{{3}{7}{}{section.3}{}}',
      \ '\newlabel{eq:misleading}{{3.3}{8}{}{result.3.3}{}}',
      \ '\newlabel{eq:misleading@cref}{{[result][3][]3.3}{[1][8][]8}}',
      \ '\newlabel{nested-equation}{{3.3}{8}{}{AMS.27}{}}',
      \ '\newlabel{item}{{1}{8}{}{result.3.3}{}}',
      \ '\newlabel{note}{{2}{8}{}{Hfootnote.2}{}}',
      \ '\newlabel{after-note}{{3.3}{8}{}{result.3.3}{}}',
      \ '\newlabel{data}{{1}{9}{}{table.caption.1}{}}',
      \ '\newlabel{generated}{{4}{9}{}{result.4}{}}',
      \ '\@input{child.aux}',
      \ '\newlabel{unknown}{{5}{9}{}{sharedcounter.5}{}}'], 'main.aux')
call writefile(['\newlabel{generated@cref}{{[axiom][4][]4}{[1][9][]9}}'], 'child.aux')
edit main.tex
function! s:menus() abort
  let menus = {}
  for entry in v:lua.require('vimtex.test').completion('\ref{', '')
    let menus[entry.word] = entry.menu
  endfor
  return menus
endfunction
let s:menus = s:menus()
call assert_equal({
      \ 'section': 'Section 3 [p. 7]', 'eq:misleading': 'Main Claim 3.3 [p. 8]',
      \ 'nested-equation': 'Equation (3.3) [p. 8]', 'item': 'Item 1 [p. 8]',
      \ 'note': 'Footnote 2 [p. 8]', 'after-note': 'Main Claim 3.3 [p. 8]',
      \ 'data': 'Table 1 [p. 9]', 'generated': 'Axiom 4 [p. 9]',
      \ 'unknown': '5 [p. 9]'}, s:menus)
" A renamed environment heading takes effect without a new aux file.
call writefile(['\newtheorem{custom}[result]{Observation}'], 'localdefs.sty')
call assert_equal('Observation 3.3 [p. 8]', s:menus()['eq:misleading'])
call writefile(['\newlabel{generated@cref}{{[diagram][4][]4}{[1][9][]9}}'], 'child.aux')
call assert_equal('Diagram 4 [p. 9]', s:menus()['generated'])
call delete(s:dir, 'rf')
call v:lua.require('vimtex.test').finished()
