" Vimscript entry points for preview commands and configuration.

function! vimtex#preview#enable() abort
  return v:lua.require('vimtex.preview').enable()
endfunction

function! vimtex#preview#toggle() abort
  return v:lua.require('vimtex.preview').toggle()
endfunction

function! vimtex#preview#clear_cache() abort
  return v:lua.require('vimtex.preview').clear_cache()
endfunction

function! vimtex#preview#get_engine() abort
  return v:lua.require('vimtex.preview.fragment').get_engine()
endfunction

function! vimtex#preview#get_fragment() abort
  return v:lua.require('vimtex.preview.fragment').get_fragment()
endfunction

function! vimtex#preview#get_document(fragment, color) abort
  return v:lua.require('vimtex.preview.fragment').get_document(a:fragment, a:color)
endfunction
