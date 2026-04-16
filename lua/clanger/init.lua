---@mod clanger Main entry point for clanger.nvim
---@brief [[
--- clanger.nvim - A Visual Studio-style C++ class wizard for Neovim.
---
--- Public API:
---   require("clanger").setup(opts)   -- configure the plugin
---   require("clanger").config        -- read the active merged config
---   require("clanger").reload()      -- re-read .clanger from disk
---@brief ]]

local M = {}

---@type clanger.Config|nil
M.config = nil

---@type boolean
local did_setup = false

--- Configure clanger.nvim.
--- Call this once from your init.lua (or let lazy.nvim do it via `opts`).
--- Safe to call multiple times; each call re-merges with defaults.
---@param opts? clanger.UserConfig
function M.setup(opts)
  local config = require("clanger.config")
  M.config = config.setup(opts)
  did_setup = true

  -- Rebuild user commands if the user renamed any of them.
  require("clanger.commands").rebuild_user_commands(M.config)

  -- Apply keymaps (may be a no-op if keymaps.enabled is false and no
  -- explicit table specs were given).
  require("clanger.keymaps").apply(M.config)
end

--- Force a reload of the project-local .clanger file from disk.
--- Useful after you edit `.clanger` in another buffer.
---@return clanger.Config
function M.reload()
  if not did_setup then
    M.setup({})
  end
  local config = require("clanger.config")
  config.invalidate_cache()
  M.config = config.get()
  return M.config
end

--- Get the current merged configuration (global + .clanger).
--- Loads defaults lazily on first access so that consumers can use
--- `require("clanger").get_config()` without a prior `setup()` call.
---@return clanger.Config
function M.get_config()
  if not did_setup then
    M.setup({})
  end
  return require("clanger.config").get()
end

return M
