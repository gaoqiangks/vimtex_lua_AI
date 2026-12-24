local cache = require "vimtex.cache"
local jobs = require "vimtex.jobs"
local paths = require "vimtex.paths"

local M = {}

local function project_root()
  local state = vim.b.vimtex
  return type(state) == "table" and state.root or vim.fn.getcwd()
end

function M.run(args)
  local output = jobs.capture("kpsewhich " .. args, { cwd = project_root() })
  return vim.tbl_filter(function(line)
    return not line:find("kpsewhich: warning: ", 1, true)
  end, output)
end

local function lookup(current, root)
  if type(current) ~= "table" then
    vim.notify(
      'Invalid kpsewhich cache; clear it with ":VimtexClearCache kpsewhich"',
      vim.log.levels.ERROR
    )
    return ""
  end
  for _, cached in ipairs(current) do
    if cached[2] == "" or cached[2] == root then
      return cached[1]
    end
  end
end

local function remember(current, root, result)
  if paths.is_abs(result) then
    current[#current + 1] = { result, "" }
  else
    result = result == "" and "" or paths.join(root, result)
    current[#current + 1] = { result, root }
  end
  return result
end

local function search(files, root)
  local args = vim.list_extend({ "kpsewhich", "--" }, files)
  local ok, handle = pcall(vim.system, args, { cwd = root, text = true })
  if not ok then
    return
  end
  local result = handle:wait()
  -- kpsewhich exits with 1 when only some of the files were found.
  if result.signal == 0 and (result.code == 0 or result.code == 1) then
    return vim.split(
      result.stdout or "",
      "\n",
      { plain = true, trimempty = true }
    )
  end
end

-- Missing files can be omitted from stdout. Only batch unambiguous basenames
-- and let find() handle paths, aliases and unexpected output individually.
function M.prefetch(files)
  if #files < 2 then
    return
  end
  local store = cache.open("kpsewhich", { default = {} })
  local root = project_root()
  local pending, entries = {}, {}
  for _, file in ipairs(files) do
    if not entries[file] and not file:find "[/\\\r\n]" then
      local current = store:get(file)
      if lookup(current, root) == nil then
        pending[#pending + 1] = file
        entries[file] = current
      end
    end
  end
  if #pending < 2 then
    return
  end
  local results = search(pending, root)
  if not results then
    return
  end
  local found = {}
  for _, path in ipairs(results) do
    if path ~= "" then
      local name = path:match "[^/\\]+$"
      if not entries[name] or found[name] then
        return
      end
      found[name] = path
    end
  end
  for file, current in pairs(entries) do
    remember(current, root, found[file] or "")
  end
  store.modified = true
  store:write()
end

function M.find(file)
  local store = cache.open("kpsewhich", { default = {} })
  local root = project_root()
  local current = store:get(file)
  local cached = lookup(current, root)
  if cached ~= nil then
    return cached
  end
  local results = search({ file }, root)
  if not results then
    return ""
  end
  local result = remember(current, root, results[1] or "")
  store.modified = true
  store:write()
  return result
end

return M
