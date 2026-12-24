-- Keep the original BibTeX text. Reconstructing entries from the completion
-- parser would discard field formatting, string macros and concatenations.
local M = {}

local function braced(text, open)
  local _, last = text:find("^%b{}", open)
  return last
end

local function quoted(text, pos)
  while true do
    local at = text:find('[{"]', pos + 1)
    if not at or text:sub(at, at) == '"' then
      return at
    end
    local last = braced(text, at)
    if not last then
      return
    end
    pos = last
  end
end

local function closing(text, open)
  if text:sub(open, open) == "{" then
    return braced(text, open)
  end
  -- Parentheses in braced or quoted field values do not end @type(...).
  local pos = open
  while pos do
    local at = text:find('[{")]', pos + 1)
    if not at or text:sub(at, at) == ")" then
      return at
    end
    if text:sub(at, at) == '"' then
      pos = quoted(text, at)
    else
      pos = braced(text, at)
    end
  end
end

-- Retain only an incomplete record between blocks, even for very large
-- libraries. Do not parse or copy the fields of unrelated entries.
local function scan(read_chunk, visit)
  local rest = ""
  while true do
    local chunk, err = read_chunk()
    if err then
      error(err, 0)
    end
    local text = rest .. (chunk or "")
    local pos = 1
    rest = ""
    while true do
      local first = text:find("[@%%]", pos)
      if not first then
        break
      end
      local _, open, kind = text:find("^@%s*([%w_:-]+)%s*[{(]", first)
      if not open then
        local eol = text:find("\n", first, true)
        if not eol or text:find("^@%s*[%w_:-]*%s*$", first) then
          rest = text:sub(first)
          break
        end
        pos = eol + 1
      else
        local last = closing(text, open)
        if not last then
          if not chunk then
            error("Unclosed BibTeX entry " .. text:sub(first, first + 48), 0)
          end
          rest = text:sub(first)
          break
        end
        visit(kind:lower(), text, first, open, last)
        pos = last + 1
      end
    end
    if not chunk then
      break
    end
  end
end

local references = {
  crossref = true,
  xref = true,
  xdata = true,
  related = true,
  entryset = true,
}

-- Inspect values only at field boundaries. A title containing "crossref ="
-- or a journal name inside braces is plain text.
local function dependencies(record, add_key, add_string)
  local text = record.raw
  local pos = record.fields
  local field = record.preamble and "preamble" or nil
  while pos < #text do
    local at = text:find("%S", pos)
    if not at then
      break
    end
    local char = text:sub(at, at)
    if char == "," then
      field, pos = nil, at + 1
    elseif char == "%" then
      pos = text:find("\n", at, true) or #text
    elseif not field then
      field, pos = text:match("^([%w_:-]+)%s*=%s*()", at)
      if not field then
        break
      end
      field = field:lower()
    elseif char == "#" then
      pos = at + 1
    elseif char == "{" or char == '"' then
      local last
      if char == "{" then
        last = braced(text, at)
      else
        last = quoted(text, at)
      end
      if not last then
        break
      end
      if add_key and references[field] then
        for key in text:sub(at + 1, last - 1):gmatch "[^,%s]+" do
          add_key(key)
        end
      end
      pos = last + 1
    else
      local token, after = text:match("^([^%s,#})]+)()", at)
      if not token then
        break
      end
      if add_key and references[field] then
        add_key(token)
      else
        add_string(token:lower())
      end
      pos = after
    end
  end
end

local function read(file, visit)
  local buf = vim.fn.bufnr(file)
  if buf > 0 and vim.bo[buf].modified then
    local line, count = 0, vim.api.nvim_buf_line_count(buf)
    return scan(function()
      if line >= count then
        return
      end
      local stop = math.min(line + 2048, count)
      local lines = vim.api.nvim_buf_get_lines(buf, line, stop, false)
      line = stop
      return table.concat(lines, "\n") .. "\n"
    end, visit)
  end
  local handle, err = io.open(file, "rb")
  if not handle then
    error(err, 0)
  end
  local ok, reason = pcall(scan, function()
    return handle:read(256 * 1024)
  end, visit)
  handle:close()
  if not ok then
    error(file .. " - " .. reason, 0)
  end
end

function M.select(files, cited)
  local entries, strings, preambles = {}, {}, {}
  local duplicates, order, macros = {}, {}, {}
  local all = cited["*"]
  cited["*"] = nil

  -- Use a separate set for each pass. A crossref parent might precede
  -- its child, even in a different database.
  local wanted = cited
  while all or next(wanted) do
    local parents = {}
    local function visit(kind, text, first, open, last)
      if kind == "comment" then
        return
      end
      if kind == "string" or kind == "preamble" then
        if wanted ~= cited then
          return
        end
        local record =
          { raw = text:sub(first, last), fields = open - first + 2 }
        if kind == "string" then
          local name = text:match("^%s*([^%s=]+)", open + 1)
          if name then
            strings[name:lower()] = record
          end
        else
          record.preamble = true
          preambles[#preambles + 1] = record
        end
        return
      end
      local key, fields = text:match("^%s*([^,%s})]+)%s*,?()", open + 1)
      if not key or not (all or wanted[key] or parents[key]) then
        return
      end
      if entries[key] then
        duplicates[key] = true
        return
      end
      local record =
        { raw = text:sub(first, last), fields = fields - first + 1, refs = {} }
      entries[key] = record
      order[#order + 1] = key
      dependencies(record, function(parent)
        record.refs[#record.refs + 1] = parent
        if not entries[parent] then
          parents[parent] = true
        end
      end, function(name)
        macros[name] = true
      end)
    end
    for _, file in ipairs(files) do
      read(file, visit)
    end
    local missing = {}
    for key in pairs(wanted) do
      if not entries[key] then
        missing[#missing + 1] = key
      end
    end
    for key in pairs(parents) do
      if entries[key] then
        parents[key] = nil
      elseif all and not wanted[key] then
        missing[#missing + 1] = key
      end
    end
    if #missing > 0 then
      table.sort(missing)
      error("Missing bibliography keys: " .. table.concat(missing, ", "), 0)
    end
    if all then
      break
    end
    wanted = parents
  end

  local output, used = {}, {}
  local function add_string(name)
    local record = strings[name]
    if record and not used[name] then
      used[name] = true
      dependencies(record, nil, add_string)
      output[#output + 1] = record.raw
    end
  end
  local names = vim.tbl_keys(macros)
  table.sort(names)
  for _, name in ipairs(names) do
    add_string(name)
  end
  for _, item in ipairs(preambles) do
    dependencies(item, nil, add_string)
    output[#output + 1] = item.raw
  end

  -- BibTeX expects a crossref parent after its children. Reverse postorder
  -- preserves database order when no dependency requires moving an entry.
  local visited, sorted = {}, {}
  local function visit(key)
    if visited[key] then
      return
    end
    visited[key] = true
    for _, parent in ipairs(entries[key].refs) do
      visit(parent)
    end
    sorted[#sorted + 1] = entries[key].raw
  end
  for i = #order, 1, -1 do
    visit(order[i])
  end
  for i = #sorted, 1, -1 do
    output[#output + 1] = sorted[i]
  end
  return output, #order, vim.tbl_keys(duplicates)
end

return M
