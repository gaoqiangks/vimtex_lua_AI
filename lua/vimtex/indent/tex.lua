local syntax = require "vimtex.syntax"
local item = require "vimtex.indent.item"

local M = {}
local configs = {}

local function get_line(line_number)
  if line_number < 1 then
    return ""
  end
  return vim.api.nvim_buf_get_lines(0, line_number - 1, line_number, false)[1]
    or ""
end
local option_group =
  vim.api.nvim_create_augroup("vimtex_indent_options", { clear = true })
vim.api.nvim_create_autocmd("OptionSet", {
  group = option_group,
  pattern = { "shiftwidth", "tabstop" },
  callback = function()
    local buffer = vim.api.nvim_get_current_buf()
    if configs[buffer] then
      configs[buffer].sw = vim.fn.shiftwidth()
    end
  end,
})

local function clean_line(line)
  local start = 1
  while true do
    local index = line:find("%", start, true)
    if not index then
      return line
    end
    if index == 1 or line:sub(index - 1, index - 1) ~= "\\" then
      return line:sub(1, index - 1):gsub("%s*$", "")
    end
    start = index + 1
  end
end

local function in_verbatim(line_number, line)
  local column = #(line or get_line(line_number)) - 1
  local stack = syntax.stack(line_number, column)
  local zone, environment = false, false
  for _, group in ipairs(stack) do
    if
      group:match "^texLstZone"
      or group:match "^texVerbZone"
      or group:match "^texMarkdownZone"
      or group:match "^texMintedZone"
    then
      zone = true
    elseif group:match "^texEnv" or group:match "^texMintedEnv" then
      environment = true
    end
  end
  return zone and not environment
end

local function previous_line(line_number, plain)
  local line = get_line(line_number)
  while
    line_number > 0
    and (
      line:find "^%s*%%" ~= nil
      or (not plain and in_verbatim(line_number, line))
    )
  do
    line_number = vim.fn.prevnonblank(line_number - 1)
    line = get_line(line_number)
  end
  return line_number, line_number > 0 and clean_line(line) or ""
end

-- The cleaned text is a prefix of the buffer line. match_line() takes byte
-- bounds, so repeated searches need neither a new regex nor a substring.
local function count(config, lnum, line, pattern, start, limit)
  -- A request for the next empty line may be past the end of the buffer.
  local re = line ~= "" and config.compile(pattern)
  local total, first, last = 0
  start = start or 0
  while start <= #line do
    local from, to
    if re then
      from, to = re:match_line(0, lnum - 1, start, #line)
      if not from then
        break
      end
      from, to = start + from, start + to
    else
      local found = vim.fn.matchstrpos(line, pattern, start)
      from, to = found[2], found[3]
    end
    if from < 0 or (limit and from >= limit) then
      break
    end
    total, first, last = total + 1, first or from, from
    start = to > from and to or from + 1
  end
  return total, first, last
end

local function parse_amp_context(config, context, line_number, only_amp)
  local matches = config.matches
  local depth = 1
  line_number = vim.fn.prevnonblank(line_number - 1)
  while line_number >= 1 do
    local line = get_line(line_number)
    local command = line:find("\\", 1, true)
    if
      (command or line:find("}", 1, true)) and matches(line, config.depth_end)
    then
      depth = depth + 1
    end
    if command and matches(line, config.depth_begin) then
      depth = depth - 1
      if depth == 0 then
        context.init_lnum, context.init_line = line_number, line
        context.init_ind = vim.fn.indent(line_number)
        break
      end
    end
    if depth == 1 and line:find("&", 1, true) and matches(line, config.amp) then
      if context.amp_ind < 0 then
        context.amp_ind = vim.fn.strdisplaywidth(
          vim.fn.strpart(line, 0, vim.fn.match(line, config.amp))
        )
      end
      -- Continuation rows only use the column of the nearest ampersand.
      if only_amp then
        return
      end
      if not matches(line, config.align) then
        context.init_lnum, context.init_line = line_number, line
        context.init_ind = vim.fn.indent(line_number)
        break
      end
    end
    line_number = vim.fn.prevnonblank(line_number - 1)
  end
end

local function indent_amps(config, line_number, line, previous_number, previous)
  local context = {
    finished = false,
    amp_ind = -1,
    init_ind = -1,
    prev_lnum = previous_number,
    prev_line = previous,
    prev_ind = previous_number > 0 and vim.fn.indent(previous_number) or 0,
  }
  if not config.ampersands then
    return context.prev_ind, context
  end
  local matches = config.matches
  local has_amp = line:find("&", 1, true)
  local aligned = has_amp and matches(line, config.align)
  if
    not (
      aligned
      or (has_amp and matches(line, config.amp))
      or matches(line, [[^\v\s*\\%(end|])]])
    )
  then
    return context.prev_ind, context
  end
  parse_amp_context(config, context, line_number, aligned)
  if aligned then
    context.finished = true
    local difference = vim.fn.strdisplaywidth(
      vim.fn.strpart(line, 0, vim.fn.match(line, config.amp))
    ) - vim.fn.strdisplaywidth(
      vim.fn.strpart(line, 0, vim.fn.match(line, [[\S]]))
    )
    return context.amp_ind - difference, context
  end
  if context.amp_ind >= 0 then
    context.prev_lnum, context.prev_line = context.init_lnum, context.init_line
    return context.init_ind, context
  end
  return context.prev_ind, context
end

local function indent_envs(config, line, previous)
  local matches = config.matches
  local indent = 0
  if
    matches(previous, config.env_begin)
    and not matches(previous, config.env_end)
    and not matches(previous, config.env_ignored)
  then
    indent = indent + config.sw
  end
  if
    not matches(line, config.env_begin)
    and matches(line, config.env_end)
    and not matches(line, config.env_ignored)
  then
    indent = indent - config.sw
  end
  return indent
end

local function indent_items(config, line, previous, previous_number)
  local matches = config.matches
  if config.lists_empty then
    return 0
  end
  if
    matches(previous, config.item)
    and (
      not matches(line, config.enditem)
      or (matches(line, config.item) and matches(previous, config.beglist))
    )
  then
    return item.width(previous)
  end
  if
    (matches(line, config.endlist) and not matches(previous, config.begitem))
    or (matches(line, config.item) and not matches(previous, config.item))
  then
    -- Remove the hanging indent of the item being left. A nested list may
    -- have ended since then; its label can have a different display width.
    local depth = 0
    while previous_number >= 1 do
      if matches(previous, config.endlist) then
        depth = depth + 1
      end
      if matches(previous, config.beglist) then
        if depth == 0 then
          return 0
        end
        depth = depth - 1
      end
      if depth == 0 and matches(previous, config.item) then
        return -item.width(previous)
      end
      previous_number = vim.fn.prevnonblank(previous_number - 1)
      previous = clean_line(get_line(previous_number))
    end
  end
  return 0
end

local function indent_delims(config, lnum, line, prev_lnum, previous)
  if config.delim_trivial then
    return 0
  end
  local opens, first = count(config, prev_lnum, previous, config.open)
  if config.delim_options.close_indented == 1 then
    return config.sw
      * (opens - count(config, prev_lnum, previous, config.close))
  end
  -- Ignore closing delimiters before the first opening on the previous
  -- line and openings after the last closing on the current line.
  if first then
    opens = math.max(
      0,
      opens - count(config, prev_lnum, previous, config.close, first)
    )
  end
  local closes, _, last = count(config, lnum, line, config.close)
  if last then
    closes =
      math.max(0, closes - count(config, lnum, line, config.open, 0, last))
  end
  return config.sw * (opens - closes)
end

local function indent_conditionals(config, line, previous)
  local matches = config.matches
  local conditional = config.conditionals
  if config.conditionals_empty then
    return 0
  end
  local indent = 0
  if
    (
      matches(previous, conditional.open)
      or matches(previous, conditional["else"])
    ) and not matches(previous, conditional.close)
  then
    indent = indent + config.sw
  end
  if
    not matches(line, conditional.open)
    and (matches(line, conditional.close) or matches(line, conditional["else"]))
  then
    indent = indent - config.sw
  end
  return indent
end

local function indent_tikz(config, line_number, previous)
  local matches = config.matches
  -- Only a command without a terminator or a standalone terminator can
  -- change the indent. Avoid querying syntax on the previous line otherwise.
  local starts = matches(previous, config.tikz_commands)
  local stops = matches(previous, [[;\s*$]])
  if starts == stops then
    return 0
  end
  local state = vim.b.vimtex
  if
    type(state) ~= "table"
    or type(state.packages) ~= "table"
    or not state.packages.tikz
  then
    return 0
  end
  local in_tikz = false
  for _, group in ipairs(syntax.stack(line_number, 1)) do
    if group:match "^texTikzZone" then
      in_tikz = true
      break
    end
  end
  if not in_tikz then
    return 0
  end
  local environment = vim.fn.search([[\\begin\s*{tikzpicture\*\?}]], "bn")
  if environment > 0 and environment < line_number then
    if starts then
      return config.sw
    end
    local context = table.concat(vim.fn.getline(environment, line_number - 1))
    return -config.sw * (matches(context, config.tikz_commands) and 1 or 0)
  end
  return 0
end

-- Only skip stock verbatim and listings rules with no matching starts.
-- Check once for a long = operation. Any additional zone, reference to a
-- core zone or unexpected :syntax list format keeps the syntax-stack path.
local function start_pass(config)
  local core = vim.b.vimtex_verbatim_rules
  if not core or vim.fn.search([[\c\\verb\|\\begin{verbatim}]], "ncw") > 0 then
    return
  end
  if
    type(core) == "table"
    and vim.fn.search([[\c\\lst\|\\begin{lstlisting}]], "ncw") > 0
  then
    return
  end
  -- Sync matches can enter a region without matching its start pattern.
  local rules = vim.fn.execute "syntax list" .. vim.fn.execute "syntax sync"
  for _, definition in ipairs(type(core) == "table" and core or { core }) do
    local first, last = rules:find(definition, 1, true)
    if not first or rules:sub(last + 1, last + 2) == "\n " then
      return
    end
    rules = rules:sub(1, first - 1) .. rules:sub(last + 1)
  end
  for _, name in ipairs {
    "texVerbZone",
    "texLstZone",
    "texLstInlineOpt",
    "texMarkdownZone",
    "texMintedZone",
    "ALL",
    "CONTAINED",
  } do
    if rules:find(name, 1, true) then
      return
    end
  end
  return {
    tick = vim.api.nvim_buf_get_changedtick(0),
    last = vim.fn.prevnonblank(vim.fn.line "']"),
    sync_tikz = config.tikz
      and rules:find("texTikzZone", 1, true)
      and vim.fn.search([[\\begin\s*{tikzpicture\*\?}]], "ncw") > 0,
  }
end

local function skip_verbatim(config, lnum)
  if vim.v.lnum ~= lnum or vim.v.operator ~= "=" then
    return false
  end
  -- Amortize :syntax list only over large ranges starting at the top.
  if lnum == 1 then
    config.pass = vim.fn.line "']" >= 128
        and vim.fn.mode(1) == "no"
        and start_pass(config)
      or nil
  end
  local pass = config.pass
  if not pass then
    return false
  end
  if
    pass.tick ~= vim.api.nvim_buf_get_changedtick(0) or vim.fn.line "'[" ~= 1
  then
    config.pass = nil
    return false
  end
  if lnum >= pass.last then
    config.pass = nil
  end
  if pass.sync_tikz then
    -- Keep Neovim's syntax state moving forward for TikZ. Jumping directly
    -- to a drawing command can lose an enclosing multiline region.
    vim.fn.synstack(lnum, 1)
  end
  return true
end

function M.indent(line_number)
  local config = configs[vim.api.nvim_get_current_buf()]
  if not config then
    return 0
  end
  local line = get_line(line_number)
  -- Nonempty verbatim lines keep their indent. Walking back to the opening
  -- environment for each of them makes large code listings quadratic.
  local plain = skip_verbatim(config, line_number)
  local verbatim = not plain and in_verbatim(line_number, line)
  if verbatim and line ~= "" then
    return vim.fn.indent(line_number)
  end
  local previous_number, previous =
    previous_line(vim.fn.prevnonblank(line_number - 1), plain)
  if previous_number == 0 then
    return vim.fn.indent(line_number)
  end
  if verbatim then
    return vim.fn.indent(previous_number)
  end
  line = clean_line(line)

  local indent, amp =
    indent_amps(config, line_number, line, previous_number, previous)
  if amp.finished then
    return indent
  end
  previous_number, previous = amp.prev_lnum, amp.prev_line
  indent = indent + indent_envs(config, line, previous)
  indent = indent + indent_items(config, line, previous, previous_number)
  indent = indent
    + indent_delims(config, line_number, line, previous_number, previous)
  indent = indent + indent_conditionals(config, line, previous)
  if config.tikz then
    indent = indent + indent_tikz(config, previous_number, previous)
  end
  return math.max(indent, 0)
end

function M.setup()
  if vim.b.did_indent then
    return
  end
  require("vimtex.options").init()
  if vim.g.vimtex_indent_enabled == 0 then
    return
  end
  vim.b.did_vimtex_indent, vim.b.did_indent = 1, 1
  vim.bo.autoindent = true
  vim.bo.indentexpr = "v:lua.vimtex_indent_tex_expr()"
  vim.bo.indentkeys =
    [[!^F,o,O,0(,0),],},\&,0=\item,0=\else,0=\fi,0=\rangle,0=\rbrace,0=\rvert,0=\rVert,0=\rfloor,0=\rceil,0=\urcorner]]

  local not_backslash = vim.g["vimtex#re#not_bslash"]
  local lists = table.concat(vim.g.vimtex_indent_lists, [[\|]])
  local delim_options = vim.tbl_deep_extend("force", {
    open = { "{" },
    close = { "}" },
    close_indented = 0,
    include_modified_math = 1,
  }, vim.g.vimtex_indent_delims)
  local opening, closing =
    table.concat(delim_options.open, [[\|]]),
    table.concat(delim_options.close, [[\|]])
  if delim_options.include_modified_math == 1 then
    local builtin = vim.o.regexpengine == 0
      and opening == "{"
      and closing == "}"
      and not next(vim.g.vimtex_delim_list or {})
    local regex = require("vimtex.delim").re.delim_math_mod
    opening = opening .. (opening == "" and "" or [[\|]]) .. regex.open
    closing = closing .. (closing == "" and "" or [[\|]]) .. regex.close
    -- The NFA is expensive on the generated modifier alternatives.
    if builtin then
      opening, closing = [[\%#=1]] .. opening, [[\%#=1]] .. closing
    end
  end
  local buffer = vim.api.nvim_get_current_buf()
  local matches = require("vimtex.re").cached_match()
  configs[buffer] = {
    compile = require("vimtex.re").cached_regex(),
    matches = function(line, pattern)
      return pattern ~= "" and matches(line, pattern)
    end,
    sw = vim.fn.shiftwidth(),
    ampersands = vim.g.vimtex_indent_on_ampersands ~= 0,
    tikz = vim.g.vimtex_indent_tikz_commands ~= 0,
    amp = not_backslash .. [[\&]],
    align = "^[ \\t\\\\]*" .. not_backslash .. [[\&]],
    depth_begin = not_backslash .. [=[\\%(begin\s*\{|\[|\w+\{\s*$)]=],
    depth_end = not_backslash .. [=[\\end\s*\{\w+\*?}|^\s*%(}|\\])]=],
    env_begin = [=[\\begin{.*}\|\\\@<!\\\[]=],
    env_end = [=[\\end{.*}\|\\\]]=],
    env_ignored = [[\v<%(]]
      .. table.concat(vim.g.vimtex_indent_ignored_envs, "|")
      .. ")>",
    lists_empty = #vim.g.vimtex_indent_lists == 0,
    item = [[^\s*\\item\>]],
    beglist = [[\\begin{\%(]] .. lists .. [[\)]],
    endlist = [[\\end{\%(]] .. lists .. [[\)]],
    delim_options = delim_options,
    open = opening,
    close = closing,
    delim_trivial = opening == "" or closing == "",
    conditionals = vim.g.vimtex_indent_conditionals,
    conditionals_empty = next(vim.g.vimtex_indent_conditionals) == nil,
    tikz_commands = [[\v\\%(draw|fill|path|node|coordinate|clip|add%(legendentry|plot))]],
  }
  local config = configs[buffer]
  config.begitem = config.item .. [[\|]] .. config.beglist
  config.enditem = config.item .. [[\|]] .. config.endlist
  local group = vim.api.nvim_create_augroup("vimtex_indent", { clear = false })
  vim.api.nvim_clear_autocmds { group = group, buffer = buffer }
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = buffer,
    once = true,
    callback = function()
      configs[buffer] = nil
    end,
  })
end

_G.vimtex_indent_tex = M.indent
_G.vimtex_indent_tex_expr = function()
  return M.indent(vim.v.lnum)
end

return M
