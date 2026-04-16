---@mod clanger.health :checkhealth clanger support
---@brief [[
--- Run `:checkhealth clanger` to diagnose your setup. This module
--- reports:
---   * Neovim version
---   * Detected project root and whether .clanger parses
---   * Available pickers
---   * Sanity of the boilerplate table
---@brief ]]

local M = {}

local health = vim.health or require("health")
local start = health.start or health.report_start
local ok = health.ok or health.report_ok
local warn = health.warn or health.report_warn
local error_ = health.error or health.report_error
local info = health.info or health.report_info

---@return integer, integer  major, minor
local function nvim_version()
  local v = vim.version()
  return v.major, v.minor
end

function M.check()
  start("clanger.nvim")

  -- Neovim version
  local major, minor = nvim_version()
  if (major == 0 and minor < 10) and major < 1 then
    error_(("Neovim %d.%d detected - 0.10+ required, 0.12+ recommended"):format(major, minor))
  elseif major == 0 and minor < 12 then
    warn(("Neovim %d.%d detected - 0.12+ recommended"):format(major, minor))
  else
    ok(("Neovim %d.%d"):format(major, minor))
  end

  -- Config sanity
  local ok_cfg, cfg_or_err = pcall(function()
    return require("clanger").get_config()
  end)
  if not ok_cfg then
    error_("could not load config: " .. tostring(cfg_or_err))
    return
  end
  ---@type clanger.Config
  local cfg = cfg_or_err

  -- Project root detection
  start("Project detection")
  if cfg._project_root then
    ok("project root: " .. cfg._project_root)
  else
    info(
      "no project root detected - using CWD. Create one of: "
        .. table.concat(cfg.root_markers, ", ")
    )
  end

  -- .clanger file
  if cfg._project_file_loaded then
    ok(".clanger loaded from " .. tostring(cfg._project_file_path))
  elseif cfg._project_file_error then
    error_(".clanger failed to load: " .. tostring(cfg._project_file_error))
  else
    info("no .clanger file found - using global defaults")
  end

  -- Pickers
  start("Pickers")
  local picker = require("clanger.picker")
  local active = picker.resolve(cfg.picker)
  info("requested picker: " .. cfg.picker)
  info("active picker:    " .. active)

  for name, detector in pairs(picker._has) do
    if detector() then
      ok("found: " .. name)
    else
      info("not installed: " .. name)
    end
  end
  ok("vim.ui.select fallback always available")

  -- Boilerplate sanity
  start("Boilerplates")
  local bps = cfg.default_boilerplates or {}
  local count = 0
  for kind, set in pairs(bps) do
    count = count + 1
    if type(set) ~= "table" then
      error_(("boilerplate %q is not a table"):format(kind))
    elseif type(set.header) ~= "string" or set.header == "" then
      error_(("boilerplate %q is missing a 'header' template"):format(kind))
    else
      local has_cpp = (type(set.cpp) == "string" and set.cpp ~= "")
      ok(("%s: header %s source"):format(kind, has_cpp and "+" or "(no)"))
    end
  end
  if count == 0 then
    error_("no boilerplates defined")
  end

  -- Keymaps
  start("Keymaps")
  local keymaps = require("clanger.keymaps").list(cfg)
  if #keymaps == 0 then
    info("no keymaps active (set `keymaps = { enabled = true }` to enable defaults)")
  else
    for _, km in ipairs(keymaps) do
      local mode = type(km.mode) == "table" and table.concat(km.mode, ",") or tostring(km.mode)
      local scope = km.buffer and "buffer-local (C/C++)" or "global"
      ok(("[%s] %s -> :%s  (%s)"):format(mode, km.lhs, km.resolved_cmd, scope))
    end
  end

  -- Include/source dirs exist?
  if cfg._project_root then
    start("Project directories")
    local utils = require("clanger.utils")
    local any = false
    for _, d in ipairs(cfg.include_dirs or {}) do
      local abs = utils.join(cfg._project_root, d)
      if utils.is_dir(abs) then
        any = true
        ok("include_dirs: " .. d .. "  (exists)")
      end
    end
    for _, d in ipairs(cfg.source_dirs or {}) do
      local abs = utils.join(cfg._project_root, d)
      if utils.is_dir(abs) then
        any = true
        ok("source_dirs:  " .. d .. "  (exists)")
      end
    end
    if not any then
      warn("none of the configured include/source dirs exist at the project root")
    end
  end
end

return M
