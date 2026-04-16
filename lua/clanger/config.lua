---@mod clanger.config Configuration loading and merging
---@brief [[
--- Handles three layers of configuration, merged in this order (later wins):
---   1. Built-in defaults
---   2. User config passed to require("clanger").setup({...})
---   3. Project-local .clanger JSON file (located via root markers)
---
--- The merged result is cached per project root. Call invalidate_cache()
--- to force a re-read of the .clanger file.
---@brief ]]

local M = {}

---@class clanger.BoilerplateSet
---@field header? string Header-file template with {PLACEHOLDER}s.
---@field cpp? string Source-file template. If nil, no .cpp is created.

---@class clanger.Boilerplates
---@field class? clanger.BoilerplateSet
---@field struct? clanger.BoilerplateSet
---@field enum? clanger.BoilerplateSet
---@field interface? clanger.BoilerplateSet
---@field [string] clanger.BoilerplateSet

---@class clanger.CommandNames
---@field CreateClass? string|false
---@field CreateStruct? string|false
---@field CreateEnum? string|false
---@field CreateInterface? string|false
---@field CppSwitch? string|false
---@field SwitchHeaderSource? string|false
---@field GenerateImpl? string|false
---@field CppAddGuard? string|false
---@field CppProjectInfo? string|false
---@field CppNewFile? string|false
---@field CppRenameSymbol? string|false

--- A keymap spec. Either a plain string (lhs) with defaults, or a table
--- with extra options.
---@class clanger.KeymapSpec
---@field [1] string                         Left-hand side, e.g. "<leader>cc".
---@field mode? string|string[]              Defaults to "n".
---@field desc? string                       Auto-generated if omitted.
---@field buffer? boolean|integer            If true, buffer-local to C/C++ buffers.
---@field silent? boolean                    Defaults to true.
---@field noremap? boolean                   Defaults to true.

---@alias clanger.KeymapValue string|clanger.KeymapSpec|false

---@class clanger.Keymaps
---@field enabled? boolean                   Master switch. Defaults to false.
---@field prefix? string                     Prefix applied to all default keys (e.g. "<leader>c").
---@field CreateClass? clanger.KeymapValue
---@field CreateStruct? clanger.KeymapValue
---@field CreateEnum? clanger.KeymapValue
---@field CreateInterface? clanger.KeymapValue
---@field CppSwitch? clanger.KeymapValue
---@field GenerateImpl? clanger.KeymapValue
---@field CppAddGuard? clanger.KeymapValue
---@field CppProjectInfo? clanger.KeymapValue
---@field CppNewFile? clanger.KeymapValue
---@field CppRenameSymbol? clanger.KeymapValue

---@class clanger.UserConfig
---@field picker? "auto"|"telescope"|"fzf-lua"|"snacks"|"mini"|"native"
---@field author? string
---@field default_namespace? string
---@field year? string|"auto"
---@field guard_style? "upper"|"lower"|"pragma"
---@field header_extension? string
---@field source_extension? string
---@field indent? string
---@field include_dirs? string[]
---@field source_dirs? string[]
---@field root_markers? string[]
---@field default_boilerplates? clanger.Boilerplates
---@field commands? clanger.CommandNames
---@field keymaps? clanger.Keymaps

---@class clanger.Config : clanger.UserConfig
---@field picker "auto"|"telescope"|"fzf-lua"|"snacks"|"mini"|"native"
---@field author string
---@field default_namespace string
---@field year string
---@field guard_style "upper"|"lower"|"pragma"
---@field header_extension string
---@field source_extension string
---@field indent string
---@field include_dirs string[]
---@field source_dirs string[]
---@field root_markers string[]
---@field default_boilerplates clanger.Boilerplates
---@field commands clanger.CommandNames
---@field keymaps clanger.Keymaps
---@field _project_root? string Detected project root (set at resolution time).
---@field _project_file_loaded? boolean True if a .clanger file was found and parsed.
---@field _project_file_path? string Absolute path of the loaded .clanger file, if any.
---@field _project_file_error? string Parse error message, if the .clanger file failed to load.

---------------------------------------------------------------------------
-- Defaults
---------------------------------------------------------------------------

---@type clanger.Boilerplates
local DEFAULT_BOILERPLATES = {
  class = {
    header = table.concat({
      "// {FILENAME}.{HEADER_EXT}",
      "// Copyright (c) {YEAR} {AUTHOR}",
      "",
      "{GUARD_OPEN}",
      "namespace {NAMESPACE} {",
      "",
      "class {CLASS_NAME} {",
      " public:",
      "{INDENT}{CLASS_NAME}();",
      "{INDENT}~{CLASS_NAME}();",
      "",
      "{INDENT}{CLASS_NAME}(const {CLASS_NAME}&) = delete;",
      "{INDENT}{CLASS_NAME}& operator=(const {CLASS_NAME}&) = delete;",
      "",
      " private:",
      "};",
      "",
      "}  // namespace {NAMESPACE}",
      "{GUARD_CLOSE}",
    }, "\n"),
    cpp = table.concat({
      "// {FILENAME}.{SOURCE_EXT}",
      "// Copyright (c) {YEAR} {AUTHOR}",
      "",
      '#include "{HEADER_FILE}"',
      "",
      "namespace {NAMESPACE} {",
      "",
      "{CLASS_NAME}::{CLASS_NAME}() = default;",
      "{CLASS_NAME}::~{CLASS_NAME}() = default;",
      "",
      "}  // namespace {NAMESPACE}",
      "",
    }, "\n"),
  },

  struct = {
    header = table.concat({
      "// {FILENAME}.{HEADER_EXT}",
      "// Copyright (c) {YEAR} {AUTHOR}",
      "",
      "{GUARD_OPEN}",
      "namespace {NAMESPACE} {",
      "",
      "struct {CLASS_NAME} {",
      "};",
      "",
      "}  // namespace {NAMESPACE}",
      "{GUARD_CLOSE}",
    }, "\n"),
  },

  enum = {
    header = table.concat({
      "// {FILENAME}.{HEADER_EXT}",
      "// Copyright (c) {YEAR} {AUTHOR}",
      "",
      "{GUARD_OPEN}",
      "#include <cstdint>",
      "",
      "namespace {NAMESPACE} {",
      "",
      "enum class {CLASS_NAME} : std::uint32_t {",
      "{INDENT}None = 0,",
      "};",
      "",
      "}  // namespace {NAMESPACE}",
      "{GUARD_CLOSE}",
    }, "\n"),
  },

  interface = {
    header = table.concat({
      "// {FILENAME}.{HEADER_EXT}",
      "// Copyright (c) {YEAR} {AUTHOR}",
      "",
      "{GUARD_OPEN}",
      "namespace {NAMESPACE} {",
      "",
      "class {CLASS_NAME} {",
      " public:",
      "{INDENT}virtual ~{CLASS_NAME}() = default;",
      "",
      "{INDENT}{CLASS_NAME}(const {CLASS_NAME}&) = delete;",
      "{INDENT}{CLASS_NAME}& operator=(const {CLASS_NAME}&) = delete;",
      "",
      " protected:",
      "{INDENT}{CLASS_NAME}() = default;",
      "};",
      "",
      "}  // namespace {NAMESPACE}",
      "{GUARD_CLOSE}",
    }, "\n"),
  },
}

---@type clanger.Config
local DEFAULTS = {
  picker = "auto",
  author = vim.env.USER or vim.env.USERNAME or "Anonymous",
  default_namespace = "MyProject",
  year = "auto",
  guard_style = "upper",
  header_extension = "h",
  source_extension = "cpp",
  indent = "  ",
  include_dirs = { "include", "src", "lib", "inc", "headers" },
  source_dirs = { "src", "app", "lib", "source", "sources" },
  root_markers = {
    ".clanger",
    "compile_commands.json",
    "CMakeLists.txt",
    "meson.build",
    "conanfile.txt",
    "conanfile.py",
    "Makefile",
    "build.ninja",
    ".git",
  },
  default_boilerplates = DEFAULT_BOILERPLATES,
  commands = {
    CreateClass = "CreateClass",
    CreateStruct = "CreateStruct",
    CreateEnum = "CreateEnum",
    CreateInterface = "CreateInterface",
    CppSwitch = "CppSwitch",
    SwitchHeaderSource = "SwitchHeaderSource",
    GenerateImpl = "GenerateImpl",
    CppAddGuard = "CppAddGuard",
    CppProjectInfo = "CppProjectInfo",
    CppNewFile = "CppNewFile",
    CppRenameSymbol = "CppRenameSymbol",
  },
  keymaps = {
    -- Off by default. Users opt in with `keymaps = { enabled = true }`
    -- or by setting individual lhs values.
    enabled = false,
    -- Prefix is prepended to any string-form lhs when `enabled = true`.
    -- Set to "" to disable the prefix and specify full lhs values yourself.
    prefix = "<leader>c",
    -- Default suffixes (appended to `prefix`). Set to `false` to skip one.
    CreateClass = "c",
    CreateStruct = "s",
    CreateEnum = "e",
    CreateInterface = "i",
    CppSwitch = "o", -- "o" for "other file"
    GenerateImpl = "g",
    CppAddGuard = "h",
    CppProjectInfo = "p",
    CppNewFile = "n",
    CppRenameSymbol = "r",
  },
}

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------

---@type clanger.Config|nil  The user+defaults merged config (no project layer yet).
local user_config = nil

---@type table<string, clanger.Config>  project_root -> merged config cache.
local project_cache = {}

---------------------------------------------------------------------------
-- Validation
---------------------------------------------------------------------------

---@param cfg table
---@return boolean ok, string? err
local function validate(cfg)
  local ok, err = pcall(vim.validate, {
    picker = { cfg.picker, "string" },
    author = { cfg.author, "string" },
    default_namespace = { cfg.default_namespace, "string" },
    year = { cfg.year, { "string", "number" } },
    guard_style = { cfg.guard_style, "string" },
    header_extension = { cfg.header_extension, "string" },
    source_extension = { cfg.source_extension, "string" },
    indent = { cfg.indent, "string" },
    include_dirs = { cfg.include_dirs, "table" },
    source_dirs = { cfg.source_dirs, "table" },
    root_markers = { cfg.root_markers, "table" },
    default_boilerplates = { cfg.default_boilerplates, "table" },
    commands = { cfg.commands, "table" },
    keymaps = { cfg.keymaps, "table" },
  })
  if not ok then
    return false, err
  end

  local valid_pickers =
    { auto = true, telescope = true, ["fzf-lua"] = true, snacks = true, mini = true, native = true }
  if not valid_pickers[cfg.picker] then
    return false,
      ("picker must be one of auto|telescope|fzf-lua|snacks|mini|native, got %q"):format(cfg.picker)
  end

  local valid_guards = { upper = true, lower = true, pragma = true }
  if not valid_guards[cfg.guard_style] then
    return false, ("guard_style must be upper|lower|pragma, got %q"):format(cfg.guard_style)
  end

  return true, nil
end

---------------------------------------------------------------------------
-- Project root detection + .clanger loading
---------------------------------------------------------------------------

--- Detect the project root for a given start path.
---@param start? string  Start path, defaults to current buffer or CWD.
---@param markers string[]
---@return string? root  Absolute path or nil if no marker found.
local function detect_root(start, markers)
  start = start or vim.api.nvim_buf_get_name(0)
  if start == "" then
    start = vim.uv.cwd() or vim.fn.getcwd()
  end

  -- vim.fs.root is the canonical modern API (Neovim 0.10+).
  if vim.fs and vim.fs.root then
    local ok, root = pcall(vim.fs.root, start, markers)
    if ok and root and root ~= "" then
      return root
    end
  end

  -- Fallback: walk upwards manually.
  local dir = vim.fn.fnamemodify(start, ":p:h")
  while dir and dir ~= "" and dir ~= "/" do
    for _, marker in ipairs(markers) do
      local candidate = dir .. "/" .. marker
      if vim.uv.fs_stat(candidate) then
        return dir
      end
    end
    local parent = vim.fn.fnamemodify(dir, ":h")
    if parent == dir then
      break
    end
    dir = parent
  end
  return nil
end

--- Read and parse the .clanger JSON file.
---@param path string
---@return table? parsed, string? error
local function read_clanger_file(path)
  local fd, open_err = vim.uv.fs_open(path, "r", 438)
  if not fd then
    return nil, ("could not open %s: %s"):format(path, open_err or "unknown error")
  end
  local stat = vim.uv.fs_fstat(fd)
  if not stat then
    vim.uv.fs_close(fd)
    return nil, ("could not stat %s"):format(path)
  end
  local data = vim.uv.fs_read(fd, stat.size, 0)
  vim.uv.fs_close(fd)
  if not data then
    return nil, ("could not read %s"):format(path)
  end

  local ok, parsed = pcall(vim.json.decode, data, { luanil = { object = true, array = true } })
  if not ok then
    return nil, ("invalid JSON in %s: %s"):format(path, parsed)
  end
  if type(parsed) ~= "table" then
    return nil, ("expected a JSON object at the top level of %s"):format(path)
  end
  return parsed, nil
end

---------------------------------------------------------------------------
-- Merging
---------------------------------------------------------------------------

--- Deep-merge table `override` into `base`. Arrays in `override` replace
--- arrays in `base` (we don't want `include_dirs` to accumulate forever).
---@param base table
---@param override table
---@return table
local function deep_merge(base, override)
  local result = vim.deepcopy(base)
  for k, v in pairs(override) do
    if
      type(v) == "table"
      and not vim.islist(v)
      and type(result[k]) == "table"
      and not vim.islist(result[k])
    then
      result[k] = deep_merge(result[k], v)
    else
      result[k] = vim.deepcopy(v)
    end
  end
  return result
end

---------------------------------------------------------------------------
-- Public API
---------------------------------------------------------------------------

--- Initialize the config system with a user override.
---@param opts? clanger.UserConfig
---@return clanger.Config
function M.setup(opts)
  opts = opts or {}
  local merged = deep_merge(DEFAULTS, opts)
  local ok, err = validate(merged)
  if not ok then
    vim.notify("[clanger] invalid setup() config: " .. tostring(err), vim.log.levels.ERROR)
    merged = vim.deepcopy(DEFAULTS)
  end
  user_config = merged
  project_cache = {} -- invalidate project cache on re-setup
  return merged
end

--- Invalidate the cached per-project merged configs.
--- Call this after editing .clanger.
function M.invalidate_cache()
  project_cache = {}
end

--- Get the current config, resolving project-local .clanger if possible.
---@param start_path? string  Optional buffer path to resolve root from.
---@return clanger.Config
function M.get(start_path)
  if not user_config then
    M.setup({})
  end
  assert(user_config, "user_config must be set after M.setup()")

  local root = detect_root(start_path, user_config.root_markers)

  -- No root found: return user/default config, untouched.
  if not root then
    local cfg = vim.deepcopy(user_config)
    cfg._project_root = nil
    cfg._project_file_loaded = false
    return cfg
  end

  -- Cached? Return it.
  if project_cache[root] then
    return project_cache[root]
  end

  local cfg = vim.deepcopy(user_config)
  cfg._project_root = root

  local clanger_path = root .. "/.clanger"
  local stat = vim.uv.fs_stat(clanger_path)
  if stat and stat.type == "file" then
    local parsed, err = read_clanger_file(clanger_path)
    if parsed then
      -- Project file layer
      cfg = deep_merge(cfg, parsed)
      local ok, verr = validate(cfg)
      if not ok then
        cfg._project_file_loaded = false
        cfg._project_file_error = verr
        vim.notify(
          ("[clanger] .clanger at %s has invalid values: %s"):format(clanger_path, verr),
          vim.log.levels.WARN
        )
        cfg = vim.deepcopy(user_config)
        cfg._project_root = root
      else
        cfg._project_file_loaded = true
        cfg._project_file_path = clanger_path
      end
    else
      cfg._project_file_loaded = false
      cfg._project_file_error = err
      vim.notify("[clanger] " .. tostring(err), vim.log.levels.WARN)
    end
  else
    cfg._project_file_loaded = false
  end

  project_cache[root] = cfg
  return cfg
end

--- Expose raw defaults (used by :checkhealth).
---@return clanger.Config
function M.defaults()
  return vim.deepcopy(DEFAULTS)
end

--- Expose the underlying root detector (used by :checkhealth and commands).
---@param start? string
---@param markers? string[]
---@return string?
function M.detect_root(start, markers)
  if not user_config then
    M.setup({})
  end
  assert(user_config, "user_config must be set after M.setup()")
  return detect_root(start, markers or user_config.root_markers)
end

return M
