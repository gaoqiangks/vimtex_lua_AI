local bib = require "vimtex.bib"
local paths = require "vimtex.paths"
local log = require "vimtex.log"
local uv = vim.uv

local M = {}

local function collect(project)
  local cited, resources = require("vimtex.bib.sources").collect(project)
  if not next(cited) then
    error("No citations found in " .. project.base, 0)
  end

  local files, seen = {}, {}
  local function add(file)
    local path = vim.fn.fnamemodify(file, ":p")
    local real = uv.fs_realpath(path) or path
    if not seen[real] then
      seen[real] = true
      files[#files + 1] = path
    end
  end
  for _, ref in ipairs(resources) do
    ref = vim.fs.normalize(ref)
    local candidates = { ref }
    if ref:find "[*?{[]" then
      candidates = vim.fn.glob(ref, true, true)
    end
    local matches = bib.resolve(candidates)
    if #matches == 0 then
      error("Bibliography not found: " .. ref, 0)
    end
    for _, file in ipairs(matches) do
      add(file)
    end
  end
  if #resources == 0 then
    -- Some packages declare the database indirectly in compiler output.
    for _, file in ipairs(bib.files()) do
      add(file)
    end
  end
  if #files == 0 then
    error("No bibliography found in " .. project.base, 0)
  end
  return cited, files
end

local function destination(project, files, name, force)
  if name == "" then
    local stem = #files == 1 and vim.fn.fnamemodify(files[1], ":t:r")
      or project.name
    name = stem .. "-cited.bib"
  end
  name = vim.fs.normalize((name:gsub("\\ ", " ")))
  if not name:lower():match "%.bib$" then
    name = name .. ".bib"
  end
  local path = paths.is_abs(name) and name or paths.join(project.root, name)
  local stat = uv.fs_lstat(path)
  if stat then
    if stat.type ~= "file" then
      error("Not a regular file: " .. path, 0)
    end
    for _, file in ipairs(files) do
      local input = uv.fs_stat(file)
      if input and input.dev == stat.dev and input.ino == stat.ino then
        error("Cannot overwrite a source bibliography: " .. path, 0)
      end
    end
    if not force then
      error("File exists. Use :VimtexBibExport! to replace " .. path, 0)
    end
  end
  local buf = vim.fn.bufnr(path)
  if buf > 0 and vim.bo[buf].modified then
    error("Unsaved edits in " .. path, 0)
  end
  return path
end

-- Stage replacements next to the destination. A failed write must leave an
-- existing submission file intact. New files use exclusive creation.
local function write(path, records, force)
  local data = table.concat(records, "\n\n") .. "\n"
  local fd, temp
  if force then
    fd, temp = uv.fs_mkstemp(path .. ".XXXXXX")
  else
    fd, temp = uv.fs_open(path, "wx", 420)
  end
  if not fd then
    error(temp, 0)
  end
  local bytes, err = uv.fs_write(fd, data, 0)
  local closed, close_err = uv.fs_close(fd)
  if bytes ~= #data or not closed then
    uv.fs_unlink(temp or path)
    error(err or close_err or "Incomplete write to " .. path, 0)
  end
  if temp then
    local ok, reason = uv.fs_rename(temp, path)
    if not ok then
      uv.fs_unlink(temp)
      error(reason, 0)
    end
  end
end

local function export(name, force)
  local local_state = vim.b.vimtex_local
  local project = require("vimtex.state").get(
    local_state and local_state.main_id or vim.b.vimtex_id
  )
  if not project or project.tex == "" then
    error("No active TeX project", 0)
  end
  paths.pushd(project.root)
  local ok, cited, files = pcall(collect, project)
  paths.popd()
  if not ok then
    error(cited, 0)
  end

  local path = destination(project, files, name, force)
  local output, count, duplicates =
    require("vimtex.bib.entries").select(files, cited)
  if count == 0 then
    error("No bibliography entries found", 0)
  end
  write(path, output, force)
  local noun = count == 1 and "entry" or "entries"
  log.info(("Exported %d bibliography %s to %s"):format(count, noun, path))
  if #duplicates > 0 then
    log.warning(
      "Kept the first entry for duplicate keys: "
        .. table.concat(duplicates, ", ")
    )
  end
  return path
end

function M.run(name, force)
  local ok, result = pcall(export, name or "", force)
  if not ok then
    log.error(result)
    return
  end
  return result
end

return M
