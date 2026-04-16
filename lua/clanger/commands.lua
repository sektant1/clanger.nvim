---@mod clanger.commands User command handlers
---@brief [[
--- All :CreateClass, :CppSwitch, :GenerateImpl etc. dispatchers live
--- here. plugin/clanger.lua only creates stubs; this module has the
--- actual behavior.
---@brief ]]

local utils = require("clanger.utils")

local M = {}

---------------------------------------------------------------------------
-- Shared helpers
---------------------------------------------------------------------------

---@param msg string
---@param level? integer
local function notify(msg, level)
  vim.notify("[clanger] " .. msg, level or vim.log.levels.INFO)
end

---@param msg string
local function warn(msg)
  notify(msg, vim.log.levels.WARN)
end

---@param msg string
local function err(msg)
  notify(msg, vim.log.levels.ERROR)
end

---@return clanger.Config
local function get_cfg()
  return require("clanger").get_config()
end

--- Resolve {YEAR} placeholder.
---@param cfg clanger.Config
---@return string
local function resolve_year(cfg)
  if cfg.year == "auto" or cfg.year == "" or cfg.year == nil then
    return utils.current_year()
  end
  return tostring(cfg.year)
end

--- Ask the user for a class name if not provided.
---@param args_name string?
---@param prompt string
---@param callback fun(name: string|nil)
local function prompt_name(args_name, prompt, callback)
  if args_name and args_name ~= "" then
    callback(args_name)
    return
  end
  vim.ui.input({ prompt = prompt }, function(input)
    if not input or input == "" then
      callback(nil)
      return
    end
    callback(input)
  end)
end

--- Pick the include_dirs entry that contains the chosen target folder,
--- so we can compute correct #include paths.
---@param target_dir string  Absolute.
---@param cfg clanger.Config
---@return string?  Absolute path of the matched include root.
local function matching_include_root(target_dir, cfg)
  if not cfg._project_root then
    return nil
  end
  for _, d in ipairs(cfg.include_dirs or {}) do
    local abs = utils.join(cfg._project_root, d)
    if utils.is_dir(abs) then
      local rel = utils.relative_to(target_dir, abs)
      if rel then
        return abs
      end
    end
  end
  return nil
end

--- Core creation flow shared by CreateClass/Struct/Enum/Interface.
---@param kind string
---@param name string
---@param cfg clanger.Config
---@param picker_prefer "header"|"source"|"both"
local function create_with_boilerplate(kind, name, cfg, picker_prefer)
  if not utils.is_valid_identifier(name) then
    err(("%q is not a valid C++ identifier"):format(name))
    return
  end

  local root = cfg._project_root or utils.normalize(vim.uv.cwd() or vim.fn.getcwd())
  local picker = require("clanger.picker")

  picker.select_folder({
    root = root,
    cfg = cfg,
    prefer = picker_prefer,
    prompt = ("Create %s %s in..."):format(kind, name),
  }, function(target_dir)
    if not target_dir then
      return
    end

    local include_root = matching_include_root(target_dir, cfg)

    ---@type clanger.RenderContext
    local ctx = {
      class_name = name,
      namespace = cfg.default_namespace,
      year = resolve_year(cfg),
      author = cfg.author,
      guard_style = cfg.guard_style,
      header_extension = cfg.header_extension,
      source_extension = cfg.source_extension,
      indent = cfg.indent,
      target_dir = target_dir,
      project_root = cfg._project_root,
      include_root = include_root,
    }

    local ok, result = pcall(require("clanger.boilerplate").render, kind, cfg, ctx)
    if not ok then
      err(tostring(result))
      return
    end

    -- Check for existing files.
    if utils.is_file(result.header_path) then
      err(("header already exists: %s"):format(result.header_path))
      return
    end
    if result.source_path and utils.is_file(result.source_path) then
      err(("source already exists: %s"):format(result.source_path))
      return
    end

    local wok, werr = utils.write_file(result.header_path, result.header_content)
    if not wok then
      err("could not write header: " .. tostring(werr))
      return
    end

    if result.source_path and result.source_content then
      wok, werr = utils.write_file(result.source_path, result.source_content)
      if not wok then
        err("could not write source: " .. tostring(werr))
        return
      end
    end

    notify(("created %s %s"):format(kind, name))

    -- Open the files: source in the main window, header in a split.
    if result.source_path then
      vim.cmd.edit(vim.fn.fnameescape(result.source_path))
      vim.cmd("vsplit " .. vim.fn.fnameescape(result.header_path))
    else
      vim.cmd.edit(vim.fn.fnameescape(result.header_path))
    end
  end)
end

---------------------------------------------------------------------------
-- :CreateClass / :CreateStruct / :CreateEnum / :CreateInterface
---------------------------------------------------------------------------

---@param info table
function M.create_class(info)
  local cfg = get_cfg()
  prompt_name(info.args, "Class name: ", function(name)
    if not name then
      return
    end
    create_with_boilerplate("class", name, cfg, "both")
  end)
end

---@param info table
function M.create_struct(info)
  local cfg = get_cfg()
  prompt_name(info.args, "Struct name: ", function(name)
    if not name then
      return
    end
    create_with_boilerplate("struct", name, cfg, "header")
  end)
end

---@param info table
function M.create_enum(info)
  local cfg = get_cfg()
  prompt_name(info.args, "Enum name: ", function(name)
    if not name then
      return
    end
    create_with_boilerplate("enum", name, cfg, "header")
  end)
end

---@param info table
function M.create_interface(info)
  local cfg = get_cfg()
  prompt_name(info.args, "Interface name: ", function(name)
    if not name then
      return
    end
    create_with_boilerplate("interface", name, cfg, "header")
  end)
end

---------------------------------------------------------------------------
-- :CppNewFile  (generic, kind picked via UI)
---------------------------------------------------------------------------

---@param info table
function M.new_file(info)
  local cfg = get_cfg()
  local kinds = {}
  for k in pairs(cfg.default_boilerplates or {}) do
    table.insert(kinds, k)
  end
  table.sort(kinds)
  if #kinds == 0 then
    err("no boilerplates configured")
    return
  end

  local function after_kind(kind)
    if not kind then
      return
    end
    prompt_name(info.args, ("%s name: "):format(kind), function(name)
      if not name then
        return
      end
      create_with_boilerplate(kind, name, cfg, "both")
    end)
  end

  vim.ui.select(kinds, { prompt = "Kind of file to create" }, after_kind)
end

---------------------------------------------------------------------------
-- :CppSwitch / :SwitchHeaderSource
---------------------------------------------------------------------------

function M.switch_header_source()
  local cfg = get_cfg()
  local current = vim.api.nvim_buf_get_name(0)
  if current == "" then
    err("current buffer has no file name")
    return
  end

  local cpp = require("clanger.cpp")
  local counterpart = cpp.find_counterpart(current, cfg)
  if not counterpart then
    -- Offer to create it.
    local kind = cpp.classify(current)
    local base = vim.fn.fnamemodify(current, ":t:r")
    local dir = vim.fn.fnamemodify(current, ":h")
    local want_ext = (kind == "header") and cfg.source_extension or cfg.header_extension
    local guess = utils.join(dir, base .. "." .. want_ext)

    vim.ui.select({ "Yes", "No" }, {
      prompt = ("No counterpart found. Create %s?"):format(guess),
    }, function(choice)
      if choice == "Yes" then
        utils.write_file(guess, "")
        vim.cmd.edit(vim.fn.fnameescape(guess))
      end
    end)
    return
  end
  vim.cmd.edit(vim.fn.fnameescape(counterpart))
end

---------------------------------------------------------------------------
-- :GenerateImpl
---------------------------------------------------------------------------

function M.generate_impl()
  local cfg = get_cfg()
  local cpp = require("clanger.cpp")

  local bufnr = vim.api.nvim_get_current_buf()
  local current = vim.api.nvim_buf_get_name(bufnr)
  if current == "" then
    err("current buffer has no file name")
    return
  end

  local kind = cpp.classify(current)
  if kind ~= "header" then
    warn("GenerateImpl works best on a header file")
  end

  local lnum = vim.api.nvim_win_get_cursor(0)[1]
  local decl, perr = cpp.parse_declaration(bufnr, lnum)
  if not decl then
    err("could not parse declaration: " .. tostring(perr))
    return
  end

  if decl.is_pure_virtual then
    err("pure virtual declarations don't need an implementation")
    return
  end

  local class_name = cpp.find_enclosing_class(bufnr, lnum)
  local def_lines = cpp.build_definition(decl, class_name)

  -- Find the counterpart source file.
  local source = cpp.find_counterpart(current, cfg)
  if not source then
    -- Offer to put the generated code on the clipboard.
    local text = table.concat(def_lines, "\n")
    vim.fn.setreg("+", text)
    vim.fn.setreg('"', text)
    notify("no source file found; definition copied to clipboard")
    return
  end

  -- Append to the source file and open it.
  local existing = utils.read_file(source) or ""
  if not existing:match("\n$") and existing ~= "" then
    existing = existing .. "\n"
  end
  local to_append = "\n" .. table.concat(def_lines, "\n")
  local ok, werr = utils.write_file(source, existing .. to_append)
  if not ok then
    err("could not append to source: " .. tostring(werr))
    return
  end

  vim.cmd.edit(vim.fn.fnameescape(source))
  vim.cmd("normal! G")
  notify(("appended %s::%s to %s"):format(class_name or "?", decl.name, source))
end

---------------------------------------------------------------------------
-- :CppAddGuard
---------------------------------------------------------------------------

function M.add_guard()
  local cfg = get_cfg()
  local cpp = require("clanger.cpp")

  local bufnr = vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(bufnr)
  if path == "" then
    err("buffer has no file name - save it first")
    return
  end

  local kind = cpp.classify(path)
  if kind ~= "header" then
    warn("this doesn't look like a header file")
  end

  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  -- Already guarded?
  for _, ln in ipairs(lines) do
    if ln:match("^%s*#pragma%s+once") then
      warn("file already has #pragma once")
      return
    end
    if ln:match("^%s*#ifndef%s") then
      warn("file already has an #ifndef guard")
      return
    end
  end

  local prepend, append = cpp.build_guard(path, cfg)
  local new_lines = {}
  vim.list_extend(new_lines, prepend)
  vim.list_extend(new_lines, lines)
  vim.list_extend(new_lines, append)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, new_lines)
  notify("added include guard")
end

---------------------------------------------------------------------------
-- :CppProjectInfo
---------------------------------------------------------------------------

function M.project_info()
  local cfg = get_cfg()
  local picker = require("clanger.picker")

  local lines = {}
  local function add(s)
    table.insert(lines, s)
  end

  add("# clanger project info")
  add("")
  add("Project root: " .. tostring(cfg._project_root or "(none detected)"))
  if cfg._project_file_loaded then
    add("Config file:  " .. tostring(cfg._project_file_path))
  elseif cfg._project_file_error then
    add("Config file:  (error) " .. tostring(cfg._project_file_error))
  else
    add("Config file:  (none - using global defaults)")
  end
  add("")
  add("Active picker: " .. picker.resolve(cfg.picker) .. "  (requested: " .. cfg.picker .. ")")
  add("Author:        " .. cfg.author)
  add("Namespace:     " .. cfg.default_namespace)
  add("Year:          " .. resolve_year(cfg))
  add("Guard style:   " .. cfg.guard_style)
  add("Header ext:    ." .. cfg.header_extension)
  add("Source ext:    ." .. cfg.source_extension)
  add("Include dirs:  " .. table.concat(cfg.include_dirs, ", "))
  add("Source dirs:   " .. table.concat(cfg.source_dirs, ", "))
  local kinds = {}
  for k in pairs(cfg.default_boilerplates or {}) do
    table.insert(kinds, k)
  end
  table.sort(kinds)
  add("Boilerplates:  " .. table.concat(kinds, ", "))

  -- Keymaps
  local keymaps = require("clanger.keymaps").list(cfg)
  if #keymaps > 0 then
    add("")
    add("## Keymaps")
    for _, km in ipairs(keymaps) do
      local mode = type(km.mode) == "table" and table.concat(km.mode, ",") or tostring(km.mode)
      local scope = km.buffer and "buffer" or "global"
      add(("  [%s] %-20s -> :%s   (%s)"):format(mode, km.lhs, km.resolved_cmd, scope))
    end
  else
    add("")
    add("Keymaps: none (set `keymaps = { enabled = true }` in setup to enable defaults)")
  end

  -- Show in a scratch buffer.
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.bo[bufnr].filetype = "markdown"
  vim.bo[bufnr].modifiable = false
  vim.bo[bufnr].buftype = "nofile"
  vim.bo[bufnr].bufhidden = "wipe"

  local width = math.min(80, vim.o.columns - 8)
  local height = math.min(#lines + 2, vim.o.lines - 6)
  vim.api.nvim_open_win(bufnr, true, {
    relative = "editor",
    style = "minimal",
    border = "rounded",
    title = " clanger ",
    title_pos = "center",
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2),
    col = math.floor((vim.o.columns - width) / 2),
  })
  vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = bufnr, nowait = true, silent = true })
  vim.keymap.set("n", "<esc>", "<cmd>close<cr>", { buffer = bufnr, nowait = true, silent = true })
end

---------------------------------------------------------------------------
-- :CppRenameSymbol
---------------------------------------------------------------------------

---@param info table
function M.rename_symbol(info)
  local cfg = get_cfg()
  local args = vim.split(info.args or "", "%s+", { trimempty = true })

  local function do_rename(old, new)
    if not utils.is_valid_identifier(old) or not utils.is_valid_identifier(new) then
      err("both old and new names must be valid C++ identifiers")
      return
    end
    if old == new then
      warn("old and new names are the same")
      return
    end

    local root = cfg._project_root
    if not root then
      err("no project root detected - set up .clanger or CWD inside a C++ project")
      return
    end

    -- Collect all .h/.hpp/.cpp/... files under the root.
    local targets = {}
    local function scan(dir)
      local SKIP = { build = true, [".git"] = true, node_modules = true, out = true }
      local iter = vim.uv.fs_scandir(dir)
      if not iter then
        return
      end
      while true do
        local nm, typ = vim.uv.fs_scandir_next(iter)
        if not nm then
          break
        end
        local abs = utils.join(dir, nm)
        if typ == "directory" and not nm:match("^%.") and not SKIP[nm] then
          scan(abs)
        elseif typ == "file" then
          local ext = nm:match("%.([%w+]+)$")
          if ext then
            ext = ext:lower()
            local cpp = require("clanger.cpp")
            local kind = cpp.classify(abs)
            if kind ~= "unknown" then
              table.insert(targets, abs)
            end
          end
        end
      end
    end
    scan(root)

    local word_pat = "%f[%w_]" .. utils.pat_escape(old) .. "%f[^%w_]"
    local files_changed = 0
    local occurrences = 0
    local rename_ops = {}

    for _, path in ipairs(targets) do
      local content = utils.read_file(path)
      if content then
        local new_content, n = content:gsub(word_pat, new)
        if n > 0 then
          occurrences = occurrences + n
          files_changed = files_changed + 1
          utils.write_file(path, new_content)
          vim.cmd(("silent! checktime %s"):format(vim.fn.fnameescape(path)))
        end

        -- Also rename files whose basename is the old class name.
        local base = vim.fn.fnamemodify(path, ":t:r")
        if base == old then
          local dir = vim.fn.fnamemodify(path, ":h")
          local ext = vim.fn.fnamemodify(path, ":e")
          local new_path = utils.join(dir, new .. "." .. ext)
          if not utils.is_file(new_path) then
            table.insert(rename_ops, { from = path, to = new_path })
          end
        end
      end
    end

    for _, op in ipairs(rename_ops) do
      vim.uv.fs_rename(op.from, op.to)
    end

    notify(
      ("renamed %s -> %s: %d occurrences in %d files, %d file(s) renamed"):format(
        old,
        new,
        occurrences,
        files_changed,
        #rename_ops
      )
    )
  end

  local function prompt_new(old)
    vim.ui.input({ prompt = ("New name (was %s): "):format(old) }, function(new)
      if not new or new == "" then
        return
      end
      vim.ui.select({ "Yes", "No" }, {
        prompt = ("Rename %s to %s across the project?"):format(old, new),
      }, function(choice)
        if choice == "Yes" then
          do_rename(old, new)
        end
      end)
    end)
  end

  if #args >= 2 then
    do_rename(args[1], args[2])
  elseif #args == 1 then
    prompt_new(args[1])
  else
    vim.ui.input({ prompt = "Old name: " }, function(old)
      if not old or old == "" then
        return
      end
      prompt_new(old)
    end)
  end
end

---------------------------------------------------------------------------
-- Command (re)creation for setup()
---------------------------------------------------------------------------

---@type table<string, {handler: string, opts: table}>
local COMMAND_TABLE = {
  CreateClass = { handler = "create_class", opts = { nargs = "?", desc = "Create a C++ class" } },
  CreateStruct = { handler = "create_struct", opts = { nargs = "?", desc = "Create a C++ struct" } },
  CreateEnum = {
    handler = "create_enum",
    opts = { nargs = "?", desc = "Create a C++ scoped enum" },
  },
  CreateInterface = {
    handler = "create_interface",
    opts = { nargs = "?", desc = "Create a C++ interface" },
  },
  CppSwitch = { handler = "switch_header_source", opts = { desc = "Switch header/source" } },
  SwitchHeaderSource = {
    handler = "switch_header_source",
    opts = { desc = "Switch header/source (alias)" },
  },
  GenerateImpl = { handler = "generate_impl", opts = { desc = "Generate impl stub" } },
  CppAddGuard = { handler = "add_guard", opts = { desc = "Add include guard" } },
  CppProjectInfo = { handler = "project_info", opts = { desc = "Show clanger project info" } },
  CppNewFile = {
    handler = "new_file",
    opts = { nargs = "?", desc = "Create a new C++ file with boilerplate" },
  },
  CppRenameSymbol = {
    handler = "rename_symbol",
    opts = { nargs = "*", desc = "Rename a class across the project" },
  },
}

--- Re-create user commands, honouring the user's `commands` overrides.
--- Called from setup(). The plugin/clanger.lua stubs are deleted and
--- replaced with renamed versions if requested.
---@param cfg clanger.Config
function M.rebuild_user_commands(cfg)
  local overrides = cfg.commands or {}
  for default_name, spec in pairs(COMMAND_TABLE) do
    local rename = overrides[default_name]
    -- Delete the existing command if it exists.
    pcall(vim.api.nvim_del_user_command, default_name)

    if rename ~= false then
      local name = (type(rename) == "string" and rename ~= "") and rename or default_name
      vim.api.nvim_create_user_command(name, function(info)
        M[spec.handler](info)
      end, spec.opts)
    end
  end
end

return M
