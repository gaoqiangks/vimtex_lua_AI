local M = {}

local inner_env = {
  align = "aligned",
  flalign = "aligned",
  alignat = "alignedat",
  xalignat = "alignedat",
  xxalignat = "alignedat",
  gather = "gathered",
  multline = "gathered",
}

local function surrounding()
  if
    vim.g.vimtex_syntax_enabled == 0
    or require("vimtex.syntax").in_group "texMathZone"
  then
    local pair = require("vimtex.env").get_surrounding "math"
    if next(pair[1]) and next(pair[2]) then
      return unpack(pair)
    end
  end
  return unpack(
    require("vimtex.delim").get_surrounding(
      "env_tex",
      { whitelist = { "tikzcd" } }
    )
  )
end

function M.get_fragment()
  local open, close = surrounding()
  if
    not open.lnum
    or not close.lnum
    or not close.cnum
    or close.lnum < open.lnum
  then
    return vim.empty_dict()
  end
  local lines = vim.api.nvim_buf_get_lines(0, open.lnum - 1, close.lnum, false)
  lines[#lines] = lines[#lines]:sub(1, close.cnum - 1)
  lines[1] = lines[1]:sub(open.cnum + #open.match)
  local body = vim.trim(table.concat(
    vim.tbl_filter(function(line)
      return line:find "%S" ~= nil
    end, lines),
    "\n"
  ))
  if body == "" then
    return vim.empty_dict()
  end

  local fragment =
    { lnum_start = open.lnum, lnum_end = close.lnum, box = "hbox" }
  if open.match == "$" or open.match == [[\(]] then
    fragment.code = [[$\strut ]] .. body .. "$"
    return fragment
  end
  local name = open.name or ""
  local stripped = vim.trim(
    vim.fn.substitute(
      body,
      [[\v\s*\\%(label|tag\*?)\s*\{[^}]*\}|\s*\\%(nonumber|notag)>]],
      "",
      "g"
    )
  )
  if inner_env[name] then
    stripped = ([[\begin{%s}%s\end{%s}]]):format(
      inner_env[name],
      stripped,
      inner_env[name]
    )
  elseif name == "eqnarray" then
    stripped = [[\begin{array}{rcl}]] .. stripped .. [[\end{array}]]
  elseif name == "tikzcd" then
    stripped = open.match .. stripped .. close.match
  elseif
    name ~= ""
    and name ~= "equation"
    and name ~= "displaymath"
    and name ~= "math"
  then
    fragment.box = "vbox"
    fragment.code = open.match .. body .. close.match
    return fragment
  end
  fragment.code = [[$\displaystyle\strut ]] .. stripped .. "$"
  return fragment
end

function M.get_document(fragment, color)
  local state = require("vimtex.state").get(vim.b.vimtex_id)
  local lines =
    require("vimtex.parser").preamble(state.tex, { root = state.root })
  local begin = table.remove(lines)
  if not begin or not begin:find [[\begin%s*{document}]] then
    lines = { [[\documentclass{article}]], [[\usepackage{amsmath}]] }
    begin = [[\begin{document}]]
  end
  local box = fragment.box == "hbox" and [[\hbox{]] or [[\vbox{\noindent]]
  vim.list_extend(lines, {
    [[\usepackage[active,tightpage]{preview}]],
    [[\usepackage{xcolor}]],
    [[\setlength\PreviewBorder{0pt}]],
    [[\newsavebox\vimtexpreviewbox]],
    [[\newcommand\vimtexpreviewceil[2]{\dimexpr#2*\numexpr(#1+\dimexpr#2/2\relax-1)/\dimexpr#2\relax\relax\relax}]],
    begin,
    [[\csname tikzexternaldisable\endcsname]],
    [[\begin{preview}]],
    [[\setbox\vimtexpreviewbox]] .. box .. [[\color[HTML]{]] .. color .. "}%",
  })
  vim.list_extend(lines, vim.split(fragment.code, "\n", { plain = true }))
  return vim.list_extend(lines, {
    "}%",
    [[\vbox to \vimtexpreviewceil{\dimexpr\ht\vimtexpreviewbox+\dp\vimtexpreviewbox\relax}{12bp}{\vss]],
    [[  \hbox to \vimtexpreviewceil{\wd\vimtexpreviewbox}{6bp}{%]],
    [[    \box\vimtexpreviewbox\hss}\vss}%]],
    [[\end{preview}]],
    [[\end{document}]],
  })
end

function M.get_engine()
  local state = require("vimtex.state").get(vim.b.vimtex_id)
  local compiler = state.compiler
  local engine = compiler and compiler.get_engine and compiler.get_engine()
    or state.get_tex_program()
  return engine:find "lua" and "lualatex"
    or engine:find "xe" and "xelatex"
    or "pdflatex"
end

return M
