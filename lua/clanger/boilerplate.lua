---@mod clanger.boilerplate Template engine + boilerplate rendering
---@brief [[
--- Renders C++ boilerplate from templates using {KEY} placeholder
--- replacement. The engine is intentionally simple - just key/value
--- substitution - but we precompute a rich set of keys derived from
--- the class name, config, and project context.
---@brief ]]

local utils = require("clanger.utils")

local M = {}

---@class clanger.RenderContext
---@field class_name string       The C++ identifier (e.g. "MyWidget").
---@field namespace string
---@field year string
---@field author string
---@field guard_style "upper"|"lower"|"pragma"
---@field header_extension string
---@field source_extension string
---@field indent string
---@field target_dir string       Directory where the files will land.
---@field project_root? string
---@field include_root? string    The include_dirs entry under which the header lives.

---@class clanger.RenderResult
---@field header_path string
---@field source_path? string
---@field header_content string
---@field source_content? string

--- Build the full keyword table used for placeholder expansion.
---@param kind string  "class"|"struct"|"enum"|"interface"|...
---@param ctx clanger.RenderContext
---@return table<string,string>
local function build_keys(kind, ctx)
  local class_name = ctx.class_name
  local filename = class_name
  local header_file = filename .. "." .. ctx.header_extension
  local source_file = filename .. "." .. ctx.source_extension

  local guard_raw
  if ctx.guard_style == "lower" then
    guard_raw =
      utils.lower_snake(ctx.namespace .. "_" .. class_name .. "_" .. ctx.header_extension .. "_")
  else
    guard_raw =
      utils.upper_snake(ctx.namespace .. "_" .. class_name .. "_" .. ctx.header_extension .. "_")
  end

  local guard_open, guard_close
  if ctx.guard_style == "pragma" then
    guard_open = "#pragma once"
    guard_close = ""
  else
    guard_open = ("#ifndef %s\n#define %s"):format(guard_raw, guard_raw)
    guard_close = ("#endif  // %s"):format(guard_raw)
  end

  -- Compute relative header path for #include directives in .cpp.
  local header_path = header_file
  if ctx.include_root and ctx.target_dir then
    local rel = utils.relative_to(utils.join(ctx.target_dir, header_file), ctx.include_root)
    if rel then
      header_path = rel
    end
  end

  return {
    CLASS_NAME = class_name,
    STRUCT_NAME = class_name,
    ENUM_NAME = class_name,
    INTERFACE_NAME = class_name,
    NAMESPACE = ctx.namespace,
    NS = ctx.namespace,
    YEAR = ctx.year,
    DATE = utils.current_date(),
    AUTHOR = ctx.author,
    FILENAME = filename,
    HEADER_FILE = header_file,
    SOURCE_FILE = source_file,
    HEADER_PATH = header_path,
    HEADER_EXT = ctx.header_extension,
    SOURCE_EXT = ctx.source_extension,
    GUARD = guard_raw,
    GUARD_OPEN = guard_open,
    GUARD_CLOSE = guard_close,
    INDENT = ctx.indent,
    KIND = kind,
  }
end

--- Expand {KEY} placeholders in a template string.
--- Unknown placeholders are left intact so the user can spot typos.
---@param template string
---@param keys table<string,string>
---@return string
function M.render_template(template, keys)
  if not template or template == "" then
    return ""
  end
  -- Two passes: first expand composites like {GUARD_OPEN} which themselves
  -- may contain {GUARD}-like content already (they don't, but it's cheap).
  local function expand(s)
    return (
      s:gsub("{([A-Z_][A-Z0-9_]*)}", function(name)
        local v = keys[name]
        if v == nil then
          return "{" .. name .. "}"
        end
        return v
      end)
    )
  end
  local out = expand(template)
  -- One more pass in case a replacement introduced placeholders.
  if out:find("{[A-Z_]") then
    out = expand(out)
  end
  -- Normalize trailing newlines to exactly one.
  out = out:gsub("\n*$", "\n")
  return out
end

--- Render a full kind (class/struct/enum/...) into header + optional source.
---@param kind string
---@param cfg clanger.Config
---@param ctx clanger.RenderContext
---@return clanger.RenderResult
function M.render(kind, cfg, ctx)
  local boilerplates = cfg.default_boilerplates or {}
  local set = boilerplates[kind]
  if not set or type(set) ~= "table" then
    error(
      ("[clanger] no boilerplate defined for kind %q - add one to default_boilerplates or .clanger"):format(
        kind
      ),
      0
    )
  end
  if type(set.header) ~= "string" or set.header == "" then
    error(("[clanger] boilerplate %q is missing a 'header' template"):format(kind), 0)
  end

  local keys = build_keys(kind, ctx)
  local header_content = M.render_template(set.header, keys)
  local source_content = nil
  if type(set.cpp) == "string" and set.cpp ~= "" then
    source_content = M.render_template(set.cpp, keys)
  end

  local header_path = utils.join(ctx.target_dir, ctx.class_name .. "." .. ctx.header_extension)
  local source_path = nil
  if source_content then
    source_path = utils.join(ctx.target_dir, ctx.class_name .. "." .. ctx.source_extension)
  end

  return {
    header_path = header_path,
    source_path = source_path,
    header_content = header_content,
    source_content = source_content,
  }
end

return M
