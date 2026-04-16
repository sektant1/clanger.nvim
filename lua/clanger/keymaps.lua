---@mod clanger.keymaps Keymap setup
---@brief [[
--- Translates `cfg.keymaps` into real |vim.keymap.set| calls.
---
--- Two layers:
---   1. Global keymaps — set once, apply in normal mode everywhere.
---      Used for "entry point" commands like :CreateClass.
---   2. Buffer-local keymaps — attached via a FileType autocmd to
---      C/C++ buffers. Used for buffer-centric commands like
---      :CppSwitch and :GenerateImpl, so they don't pollute your
---      leader space when you're editing Python.
---
--- Each entry in `cfg.keymaps` can be:
---   * a string            → used as a suffix (if `prefix` is set) or
---                           as the full lhs (if `prefix` is "")
---   * a table {lhs, mode=, desc=, buffer=, ...}
---   * `false`             → skip this mapping
---   * `nil`               → skip this mapping
---@brief ]]

local M = {}

--- Which default commands live as buffer-local keymaps (attached on
--- C/C++ filetypes) vs global.
local BUFFER_LOCAL = {
  CppSwitch = true,
  GenerateImpl = true,
  CppAddGuard = true,
}

---@type string[]  Filetypes we'll attach buffer-local keymaps to.
local CPP_FILETYPES = { "c", "cpp", "cxx", "cc", "objc", "objcpp", "h", "hpp" }

---@type integer?  Autocmd group id, set on first apply().
local augroup = nil

---------------------------------------------------------------------------
-- Spec resolution
---------------------------------------------------------------------------

---@class clanger.ResolvedKeymap
---@field lhs string
---@field command_name string   Command to look up in cfg.commands (e.g. "CreateClass").
---@field resolved_cmd string   Actual :CommandName (after rename).
---@field mode string|string[]
---@field desc string
---@field buffer boolean        True if buffer-local to C/C++ buffers.
---@field silent boolean
---@field noremap boolean

---@param cmd_key string
---@param value clanger.KeymapValue
---@param prefix string
---@param enabled boolean
---@return string?  lhs or nil if this mapping is disabled
---@return table    extra opts (mode, desc, buffer, etc.)
local function resolve_lhs(cmd_key, value, prefix, enabled)
  local opts = {}

  if value == false or value == nil then
    return nil, opts
  end

  if type(value) == "string" then
    if value == "" then
      return nil, opts
    end
    -- If the user set an explicit table spec elsewhere, or if enabled=false
    -- and the value is just a default suffix, skip.
    if not enabled then
      return nil, opts
    end
    -- String form: apply prefix unless it's already a full mapping (starts
    -- with "<" or looks absolute). We define "looks absolute" as containing
    -- "<" — covers <leader>, <C-x>, <M-k>, etc.
    if value:find("^<") or prefix == "" then
      return value, opts
    end
    return prefix .. value, opts
  end

  if type(value) == "table" then
    local lhs = value[1]
    if type(lhs) ~= "string" or lhs == "" then
      return nil, opts
    end
    opts.mode = value.mode
    opts.desc = value.desc
    opts.buffer = value.buffer
    opts.silent = value.silent
    opts.noremap = value.noremap
    return lhs, opts
  end

  return nil, opts
end

---@param cmd_key string  e.g. "CreateClass"
---@return string  Human-readable description for which-key etc.
local function default_desc(cmd_key)
  local DESCS = {
    CreateClass = "clanger: create C++ class",
    CreateStruct = "clanger: create C++ struct",
    CreateEnum = "clanger: create C++ enum",
    CreateInterface = "clanger: create C++ interface",
    CppSwitch = "clanger: switch header/source",
    GenerateImpl = "clanger: generate impl under cursor",
    CppAddGuard = "clanger: add include guard",
    CppProjectInfo = "clanger: project info",
    CppNewFile = "clanger: new C++ file",
    CppRenameSymbol = "clanger: rename class/symbol",
  }
  return DESCS[cmd_key] or ("clanger: " .. cmd_key)
end

---@param cfg clanger.Config
---@return clanger.ResolvedKeymap[]
local function resolve_all(cfg)
  local km = cfg.keymaps or {}
  local enabled = km.enabled == true
  local prefix = km.prefix or ""

  local result = {}
  -- Iterate the known command set so we ignore stray keys.
  local known = {
    "CreateClass",
    "CreateStruct",
    "CreateEnum",
    "CreateInterface",
    "CppSwitch",
    "GenerateImpl",
    "CppAddGuard",
    "CppProjectInfo",
    "CppNewFile",
    "CppRenameSymbol",
  }

  for _, cmd_key in ipairs(known) do
    local value = km[cmd_key]
    -- If the user passed an explicit table, treat that as opt-in even
    -- when `enabled = false`. This lets people set one or two keys
    -- without turning on all ten defaults.
    local user_explicit = (type(value) == "table")

    -- When not enabled globally and the value is a bare string (default
    -- suffix), skip. That's how the master switch works.
    local effective_enabled = enabled or user_explicit

    local lhs, opts = resolve_lhs(cmd_key, value, prefix, effective_enabled)
    if lhs then
      -- Look up the actual command name after rename.
      local resolved_cmd = cfg.commands[cmd_key]
      if type(resolved_cmd) ~= "string" or resolved_cmd == "" then
        -- The user disabled the command itself; skip this keymap.
      else
        local mode = opts.mode or "n"
        local desc = opts.desc or default_desc(cmd_key)
        local buffer = opts.buffer
        if buffer == nil then
          buffer = BUFFER_LOCAL[cmd_key] == true
        end
        local silent = opts.silent
        if silent == nil then
          silent = true
        end
        local noremap = opts.noremap
        if noremap == nil then
          noremap = true
        end

        table.insert(result, {
          lhs = lhs,
          command_name = cmd_key,
          resolved_cmd = resolved_cmd,
          mode = mode,
          desc = desc,
          buffer = buffer == true,
          silent = silent,
          noremap = noremap,
        })
      end
    end
  end

  return result
end

---------------------------------------------------------------------------
-- Application
---------------------------------------------------------------------------

---@type clanger.ResolvedKeymap[]  Currently-installed global keymaps, for cleanup.
local installed_global = {}

---@type clanger.ResolvedKeymap[]  Buffer-local keymap specs, for lazy attachment.
local buffer_local_specs = {}

--- Remove all keymaps previously installed by this module.
local function clear_global()
  for _, km in ipairs(installed_global) do
    pcall(vim.keymap.del, km.mode, km.lhs)
  end
  installed_global = {}
end

---@param km clanger.ResolvedKeymap
---@param bufnr? integer
local function install_one(km, bufnr)
  local rhs = ("<cmd>%s<cr>"):format(km.resolved_cmd)
  ---@type vim.keymap.set.Opts
  local opts = {
    desc = km.desc,
    silent = km.silent,
    noremap = km.noremap,
  }
  if bufnr then
    opts.buffer = bufnr
  end
  vim.keymap.set(km.mode, km.lhs, rhs, opts)
end

---@param bufnr integer
local function attach_buffer_local(bufnr)
  for _, km in ipairs(buffer_local_specs) do
    install_one(km, bufnr)
  end
end

--- (Re)apply keymaps from the given config.
--- Safe to call multiple times — previous global keymaps are cleared.
---@param cfg clanger.Config
function M.apply(cfg)
  clear_global()
  buffer_local_specs = {}

  local resolved = resolve_all(cfg)
  if #resolved == 0 then
    return
  end

  for _, km in ipairs(resolved) do
    if km.buffer then
      table.insert(buffer_local_specs, km)
    else
      install_one(km, nil)
      table.insert(installed_global, km)
    end
  end

  -- Set up the autocmd once for buffer-local attachment.
  if #buffer_local_specs > 0 then
    if augroup then
      vim.api.nvim_clear_autocmds({ group = augroup })
    else
      augroup = vim.api.nvim_create_augroup("clanger_keymaps", { clear = true })
    end

    vim.api.nvim_create_autocmd("FileType", {
      group = augroup,
      pattern = CPP_FILETYPES,
      callback = function(args)
        attach_buffer_local(args.buf)
      end,
      desc = "clanger: attach buffer-local keymaps to C/C++ buffers",
    })

    -- Also attach to any currently-open matching buffers.
    for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
      if vim.api.nvim_buf_is_loaded(bufnr) then
        local ft = vim.bo[bufnr].filetype
        for _, want in ipairs(CPP_FILETYPES) do
          if ft == want then
            attach_buffer_local(bufnr)
            break
          end
        end
      end
    end
  elseif augroup then
    vim.api.nvim_clear_autocmds({ group = augroup })
  end
end

--- Expose resolved keymaps (used by :CppProjectInfo and :checkhealth).
---@param cfg clanger.Config
---@return clanger.ResolvedKeymap[]
function M.list(cfg)
  return resolve_all(cfg)
end

return M
