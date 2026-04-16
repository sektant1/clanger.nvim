---@mod clanger.picker Picker abstraction (telescope/fzf-lua/snacks/mini/native)
---@brief [[
--- Soft dependency on every picker plugin. We probe for their presence
--- lazily and fall back to vim.ui.select if none is available.
---
--- All pickers are async and expose the same simple signature:
---   select_folder(opts, callback)
---   select_item(opts, callback)
---@brief ]]

local utils = require("clanger.utils")

local M = {}

---@class clanger.PickerOpts
---@field prompt? string
---@field items string[]|table[]  Flat list; if table, `display` is used for UI and `value` for callback.
---@field display_fn? fun(item:any):string
---@field format_item? fun(item:any):string  Alias for display_fn for vim.ui.select compat.

---@alias clanger.PickerCb fun(choice:any, idx:integer?)

---------------------------------------------------------------------------
-- Detection
---------------------------------------------------------------------------

---@return boolean
local function has_telescope()
  return pcall(require, "telescope")
end

---@return boolean
local function has_fzf_lua()
  return pcall(require, "fzf-lua")
end

---@return boolean
local function has_snacks()
  local ok, snacks = pcall(require, "snacks")
  return ok and snacks ~= nil and type(snacks.picker) == "table"
end

---@return boolean
local function has_mini_pick()
  return pcall(require, "mini.pick")
end

--- Return the picker name we'll actually use, resolving "auto".
---@param preference string
---@return "telescope"|"fzf-lua"|"snacks"|"mini"|"native"
function M.resolve(preference)
  if preference == "auto" then
    if has_snacks() then
      return "snacks"
    elseif has_fzf_lua() then
      return "fzf-lua"
    elseif has_telescope() then
      return "telescope"
    elseif has_mini_pick() then
      return "mini"
    else
      return "native"
    end
  end
  -- Explicit preferences: use them if available, else fall back.
  if preference == "telescope" and has_telescope() then
    return "telescope"
  end
  if preference == "fzf-lua" and has_fzf_lua() then
    return "fzf-lua"
  end
  if preference == "snacks" and has_snacks() then
    return "snacks"
  end
  if preference == "mini" and has_mini_pick() then
    return "mini"
  end
  return "native"
end

---------------------------------------------------------------------------
-- Detection helpers (exposed for :checkhealth)
---------------------------------------------------------------------------

M._has = {
  telescope = has_telescope,
  ["fzf-lua"] = has_fzf_lua,
  snacks = has_snacks,
  mini = has_mini_pick,
}

---------------------------------------------------------------------------
-- Native picker (always works)
---------------------------------------------------------------------------

---@param opts clanger.PickerOpts
---@param cb clanger.PickerCb
local function pick_native(opts, cb)
  local format = opts.format_item or opts.display_fn or tostring
  vim.ui.select(opts.items, {
    prompt = opts.prompt or "Select:",
    format_item = format,
  }, function(choice, idx)
    cb(choice, idx)
  end)
end

---------------------------------------------------------------------------
-- Telescope
---------------------------------------------------------------------------

---@param opts clanger.PickerOpts
---@param cb clanger.PickerCb
local function pick_telescope(opts, cb)
  local pickers = require("telescope.pickers")
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")

  local format = opts.display_fn or opts.format_item or tostring

  pickers
    .new({}, {
      prompt_title = opts.prompt or "Select",
      finder = finders.new_table({
        results = opts.items,
        entry_maker = function(entry)
          local display = format(entry)
          return {
            value = entry,
            display = display,
            ordinal = display,
          }
        end,
      }),
      sorter = conf.generic_sorter({}),
      attach_mappings = function(prompt_bufnr)
        actions.select_default:replace(function()
          local entry = action_state.get_selected_entry()
          actions.close(prompt_bufnr)
          if entry then
            cb(entry.value, nil)
          else
            cb(nil, nil)
          end
        end)
        return true
      end,
    })
    :find()
end

---------------------------------------------------------------------------
-- fzf-lua
---------------------------------------------------------------------------

---@param opts clanger.PickerOpts
---@param cb clanger.PickerCb
local function pick_fzf_lua(opts, cb)
  local fzf = require("fzf-lua")
  local format = opts.display_fn or opts.format_item or tostring

  -- We use display strings and map back to the source item.
  local items_by_display = {}
  local display_list = {}
  for _, item in ipairs(opts.items) do
    local d = format(item)
    items_by_display[d] = item
    table.insert(display_list, d)
  end

  fzf.fzf_exec(display_list, {
    prompt = (opts.prompt or "Select") .. "> ",
    actions = {
      ["default"] = function(selected)
        if not selected or #selected == 0 then
          cb(nil, nil)
          return
        end
        cb(items_by_display[selected[1]], nil)
      end,
    },
  })
end

---------------------------------------------------------------------------
-- snacks.picker
---------------------------------------------------------------------------

---@param opts clanger.PickerOpts
---@param cb clanger.PickerCb
local function pick_snacks(opts, cb)
  local snacks = require("snacks")
  local format = opts.display_fn or opts.format_item or tostring

  local items = {}
  for idx, item in ipairs(opts.items) do
    table.insert(items, {
      idx = idx,
      text = format(item),
      value = item,
    })
  end

  snacks.picker.pick({
    source = "clanger",
    title = opts.prompt or "Select",
    items = items,
    format = "text",
    confirm = function(picker, item)
      picker:close()
      if item and item.value ~= nil then
        cb(item.value, item.idx)
      else
        cb(nil, nil)
      end
    end,
  })
end

---------------------------------------------------------------------------
-- mini.pick
---------------------------------------------------------------------------

---@param opts clanger.PickerOpts
---@param cb clanger.PickerCb
local function pick_mini(opts, cb)
  local mini_pick = require("mini.pick")
  local format = opts.display_fn or opts.format_item or tostring

  local display_list = {}
  local display_to_item = {}
  for _, item in ipairs(opts.items) do
    local d = format(item)
    table.insert(display_list, d)
    display_to_item[d] = item
  end

  local chosen = mini_pick.start({
    source = {
      items = display_list,
      name = opts.prompt or "clanger",
    },
  })

  if chosen then
    cb(display_to_item[chosen], nil)
  else
    cb(nil, nil)
  end
end

---------------------------------------------------------------------------
-- Dispatcher
---------------------------------------------------------------------------

---@param picker_name string
---@param opts clanger.PickerOpts
---@param cb clanger.PickerCb
function M.select(picker_name, opts, cb)
  if not opts.items or #opts.items == 0 then
    vim.notify("[clanger] nothing to pick", vim.log.levels.WARN)
    cb(nil, nil)
    return
  end

  -- Shortcut: if only one item, skip UI.
  if #opts.items == 1 then
    cb(opts.items[1], 1)
    return
  end

  if picker_name == "telescope" then
    return pick_telescope(opts, cb)
  elseif picker_name == "fzf-lua" then
    return pick_fzf_lua(opts, cb)
  elseif picker_name == "snacks" then
    return pick_snacks(opts, cb)
  elseif picker_name == "mini" then
    return pick_mini(opts, cb)
  else
    return pick_native(opts, cb)
  end
end

---------------------------------------------------------------------------
-- Folder picker
---------------------------------------------------------------------------

---@class clanger.FolderPickerOpts
---@field root string  Project root.
---@field cfg clanger.Config
---@field prompt? string
---@field extra_dirs? string[]  Extra dir patterns to merge with include_dirs/source_dirs.
---@field prefer "header"|"source"|"both"

--- Present a folder picker scoped to project source/include dirs.
---@param opts clanger.FolderPickerOpts
---@param callback fun(absolute_folder: string|nil)
function M.select_folder(opts, callback)
  local cfg = opts.cfg
  local root = opts.root

  local patterns = {}
  local function add(list)
    if not list then
      return
    end
    for _, d in ipairs(list) do
      table.insert(patterns, d)
    end
  end

  if opts.prefer == "header" or opts.prefer == "both" then
    add(cfg.include_dirs)
  end
  if opts.prefer == "source" or opts.prefer == "both" then
    add(cfg.source_dirs)
  end
  add(opts.extra_dirs)

  if #patterns == 0 then
    patterns = { "." }
  end

  local candidates = utils.resolve_candidate_dirs(root, patterns)
  -- Always include the root itself, at the bottom.
  local has_root = false
  for _, c in ipairs(candidates) do
    if c == root then
      has_root = true
      break
    end
  end
  if not has_root then
    table.insert(candidates, root)
  end

  local picker_name = M.resolve(cfg.picker)

  M.select(picker_name, {
    prompt = opts.prompt or "Select target folder",
    items = candidates,
    display_fn = function(abs)
      local rel = utils.relative_to(abs, root)
      if not rel or rel == "." then
        return "./  (project root)"
      end
      return rel .. "/"
    end,
  }, function(choice)
    callback(choice)
  end)
end

return M
