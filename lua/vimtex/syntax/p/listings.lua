local M = {}

local function stock_rules()
  local core = vim.b.vimtex_verbatim_rules
  if type(core) ~= "string" then
    return false
  end
  local rules =
    vim.fn.execute "syntax list texVerbZone texVerbZoneInline texCmdVerb"
  if not rules:find(core, 1, true) then
    return false
  end
  -- A highlight link can survive from another buffer. Any actual syntax
  -- definition here means the set of entry points is unknown.
  for _, name in ipairs { "texLstZone", "texLstZoneInline", "texLstInlineOpt" } do
    if
      vim.fn.hlexists(name) == 1
      and not vim.fn
        .execute("syntax list " .. name)
        :match("\n" .. name .. "%s+xxx links to %w+$")
    then
      return false
    end
  end
  return true
end

function M.load(_)
  local stock = stock_rules()
  vim.cmd [==[
function! VimtexSyntaxPackage_listings() abort
  let b:vimtex_syntax.listings.nested = map(
        \ filter(getline(1, '$'), "v:val =~# 'language='"),
        \ {_, x -> matchstr(x, 'language=\zs\w\+')})

  " Match input file commands
  syntax match texCmd "\\lstinputlisting\>"
        \ nextgroup=texFileOpt,texFileArg skipwhite skipnl

  " Match \lstset
  syntax match texCmdLstset "\\lstset\>"
        \ nextgroup=texLstsetArg skipwhite skipnl
  call VimtexSyntaxCore_new_arg('texLstsetArg', {
        \ 'contains': 'texCmdSize,texCmdStyle,@texClusterOpt'
        \})

  " Match unspecified lstlisting environment
  syntax match texLstEnvBgn "\\begin{lstlisting}"
        \ nextgroup=texLstOpt skipwhite skipnl contains=texCmdEnv
  call VimtexSyntaxCore_new_opt('texLstOpt')
  call VimtexSyntaxCore_new_env({
        \ 'name': 'lstlisting',
        \ 'region': 'texLstZone',
        \ 'contains': 'texLstEnvBgn',
        \})

  " Match generic "arguments" for \lstinline
  call VimtexSyntaxCore_new_opt('texLstInlineOpt', {
        \ 'next': 'texLstZoneInline'
        \})
  call VimtexSyntaxCore_new_arg('texLstZoneInline', {'contains': ''})
  call VimtexSyntaxCore_new_arg('texLstZoneInline', {
        \ 'contains': '',
        \ 'matcher': 'start="\z([|+/]\)" end="\z1"',
        \})
  syntax match texLstDelim contained "\[\|\]"

  " Add nested syntax support for desired languages
  for l:nested in b:vimtex_syntax.listings.nested
    let l:cluster = v:lua.require('vimtex.syntax.nested').include(l:nested)
    if empty(l:cluster) | continue | endif
    let l:name = toupper(l:nested[0]) . l:nested[1:]
    let l:grp = 'texLstZone' . l:name
    let l:grp_inline = 'texLstZoneInline' . l:name

    execute 'syntax match texLstsetArg'
          \ '"\c{\_[^}]*language=' . l:nested . '\%(\s*,\|}\)"'
          \ 'nextgroup=' . l:grp 'skipwhite skipnl'
          \ 'contains=texLstsetArg'

    call VimtexSyntaxCore_new_env({
          \ 'name': 'lstlisting',
          \ 'region': l:grp,
          \ 'contains': 'texLstEnvBgn,' . l:cluster,
          \ 'opts': 'contained',
          \})

    execute 'syntax region' l:grp
          \ 'start="\c\\begin{lstlisting}\s*'
          \ . '\[\_[^\]]\{-}language=' . l:nested . '\%(\s*,\_[^\]]\{-}\)\?\]"'
          \ 'end="\\end{lstlisting}"'
          \ 'keepend'
          \ 'contains=texCmdEnv,texLstEnvBgn,' . l:cluster

    " Allow inline \lstinline[language=...]{....} variants
    execute 'syntax region texLstInlineOpt'
          \ 'contained'
          \ 'start="\[language=' . l:nested . '"'
          \ 'skip="\\\\\|\\\]"'
          \ 'end="\]"'
          \ 'contains=@texClusterOpt,texLstDelim'
          \ 'nextgroup=' . l:grp_inline
          \ 'skipwhite skipnl keepend'
    call VimtexSyntaxCore_new_arg(l:grp_inline, {'contains': l:cluster})
    call VimtexSyntaxCore_new_arg(l:grp_inline, {
          \ 'contains': l:cluster,
          \ 'matcher': 'start="\z([|+/]\)" end="\z1"',
          \})
  endfor

  " Match inline listings
  syntax match texCmdVerb "\\lstinline\>"
        \ nextgroup=texLstInlineOpt,texLstZoneInline

  highlight def link texCmdLstset     texCmd
  highlight def link texLstDelim      texDelim
  highlight def link texLstInlineOpt  texOpt
  highlight def link texLstOpt        texOpt
  highlight def link texLstZone       texZone
  highlight def link texLstZoneInline texVerbZoneInline
  highlight def link texLstsetArg     texOpt
endfunction
call VimtexSyntaxPackage_listings()
delfunction VimtexSyntaxPackage_listings
  ]==]
  -- Only the stock, non-nested rules have a known set of entry points.
  if not stock or #vim.b.vimtex_syntax.listings.nested > 0 then
    return
  end
  local groups = {}
  for _, name in ipairs {
    "texVerbZone",
    "texVerbZoneInline",
    "texCmdVerb",
    "texLstZone",
    "texLstZoneInline",
    "texLstInlineOpt",
  } do
    local definition =
      vim.fn.execute("syntax list " .. name):match("\n" .. name .. " .*")
    if not definition then
      return
    end
    groups[#groups + 1] = definition
  end
  vim.b.vimtex_verbatim_rules = groups
end

return M
