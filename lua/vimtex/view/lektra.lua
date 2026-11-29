local M = {}

local function socket(pdf)
  return "vimtex-lektra-" .. vim.fn.sha256(pdf):sub(1, 16)
end

function M.check(self)
  local exe = vim.g.vimtex_view_lektra_exe
  if vim.fn.executable(exe) == 0 then
    require("vimtex.log").error(exe .. " is not executable!")
    return false
  end

  self.has_synctex = vim.fn.empty(vim.g.vimtex_view_lektra_use_synctex) == 0
  if self.has_synctex then
    local help = vim.fn.system { exe, "--help" }
    self.has_synctex = help:find("--synctex-forward", 1, true) ~= nil
    if not self.has_synctex then
      require("vimtex.log").warning "Lektra is compiled without synctex support!"
    end
  end
  return true
end

function M.start(self, output)
  local pdf = vim.fn.fnamemodify(output, ":p")
  local name = socket(pdf)
  local running = self.started_pdf == pdf
  if vim.fn.executable "pgrep" == 1 then
    -- Lektra re-executes itself with --foreground when it starts its IPC server.
    vim.fn.system { "pgrep", "-nf", " --foreground .*--socket " .. name }
    running = vim.v.shell_error == 0
  end

  local command = vim.fn.shellescape(vim.g.vimtex_view_lektra_exe)
    .. " --single-instance --socket "
    .. name
  if not running and vim.g.vimtex_view_lektra_options ~= "" then
    command = command .. " " .. vim.g.vimtex_view_lektra_options
  end

  if running then
    local stem = vim.fn.fnamemodify(pdf, ":r")
    if
      not self.has_synctex
      or (
        vim.fn.filereadable(stem .. ".synctex.gz") == 0
        and vim.fn.filereadable(stem .. ".synctex") == 0
      )
    then
      return
    end
  end
  if
    self.has_synctex
    and (
      running or vim.fn.empty(vim.g.vimtex_view_forward_search_on_start) == 0
    )
  then
    local position = ("%s#%s:%d:%d"):format(
      pdf,
      vim.fn.expand "%:p",
      vim.fn.line ".",
      vim.fn.col "."
    )
    command = command .. " --synctex-forward " .. vim.fn.shellescape(position)
  else
    command = command .. " " .. vim.fn.shellescape(pdf)
  end
  if running then
    self.cmd_forward_search = command
  else
    self.cmd_start = command
  end
  self.job =
    require("vimtex.jobs").start(command, { detached = true, forget = true })
  self.started_pdf = pdf
end

return M
