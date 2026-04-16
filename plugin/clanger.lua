-- clanger.nvim - lazy entry point.
-- This file is sourced by Neovim at startup. It MUST stay cheap:
-- only user command stubs are registered here. The real plugin code
-- is loaded on first invocation via `require("clanger")`.

if vim.g.loaded_clanger == 1 then
  return
end
vim.g.loaded_clanger = 1

-- Neovim 0.12+ check (we don't want to crash old versions hard, just warn).
if vim.fn.has("nvim-0.10") == 0 then
  vim.notify("clanger.nvim requires Neovim 0.10+ (0.12+ recommended)", vim.log.levels.ERROR)
  return
end

---@param name string
---@param handler_name string
---@param opts? table
local function defcmd(name, handler_name, opts)
  opts = opts or {}
  vim.api.nvim_create_user_command(name, function(info)
    require("clanger.commands")[handler_name](info)
  end, opts)
end

-- Each command is a thin stub. Typing `:CreateClass Foo<Tab>` does NOT
-- require any clanger Lua module. Only *running* the command does.

defcmd("CreateClass", "create_class", {
  nargs = "?",
  desc = "Create a C++ class (header + source) with boilerplate",
})

defcmd("CreateStruct", "create_struct", {
  nargs = "?",
  desc = "Create a C++ struct with boilerplate",
})

defcmd("CreateEnum", "create_enum", {
  nargs = "?",
  desc = "Create a C++ scoped enum header",
})

defcmd("CreateInterface", "create_interface", {
  nargs = "?",
  desc = "Create a C++ pure-virtual interface header",
})

defcmd("CppSwitch", "switch_header_source", {
  desc = "Switch between header and source file",
})

defcmd("SwitchHeaderSource", "switch_header_source", {
  desc = "Switch between header and source file (alias of :CppSwitch)",
})

defcmd("GenerateImpl", "generate_impl", {
  desc = "Generate implementation for the declaration under the cursor",
})

defcmd("CppAddGuard", "add_guard", {
  desc = "Add include guard or #pragma once to current file",
})

defcmd("CppProjectInfo", "project_info", {
  desc = "Show detected project root and loaded .clanger config",
})

defcmd("CppNewFile", "new_file", {
  nargs = "?",
  desc = "Create a new header/source pair with a chosen boilerplate kind",
})

defcmd("CppRenameSymbol", "rename_symbol", {
  nargs = "*",
  desc = "Rename a class: rename files on disk and update #includes",
})
