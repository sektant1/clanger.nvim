---@mod clanger.cpp C++-specific logic
---@brief [[
--- Header/source switching, declaration parsing for :GenerateImpl,
--- include-guard generation, and the rename logic.
---
--- The parser is deliberately line-based (no Treesitter dependency) but
--- handles the common declaration shapes you'd find in a class header.
---@brief ]]

local utils = require("clanger.utils")

local M = {}

---@type table<string,string>  header ext -> source ext (and reverse).
local HEADER_EXTS = { h = true, hpp = true, hxx = true, ["h++"] = true, hh = true }
local SOURCE_EXTS = { c = true, cpp = true, cxx = true, ["c++"] = true, cc = true }

---@param path string
---@return "header"|"source"|"unknown", string
function M.classify(path)
  local ext = path:match("%.([%w+]+)$")
  if not ext then
    return "unknown", ""
  end
  ext = ext:lower()
  if HEADER_EXTS[ext] then
    return "header", ext
  elseif SOURCE_EXTS[ext] then
    return "source", ext
  end
  return "unknown", ext
end

---------------------------------------------------------------------------
-- Header ↔ source switching
---------------------------------------------------------------------------

---@param cfg clanger.Config
---@param kind "header"|"source"
---@return string[]
local function candidate_exts(cfg, kind)
  if kind == "header" then
    -- Prefer configured header ext, then common alternatives.
    local exts = { cfg.header_extension }
    for e in pairs(HEADER_EXTS) do
      if e ~= cfg.header_extension then
        table.insert(exts, e)
      end
    end
    return exts
  else
    local exts = { cfg.source_extension }
    for e in pairs(SOURCE_EXTS) do
      if e ~= cfg.source_extension then
        table.insert(exts, e)
      end
    end
    return exts
  end
end

--- Find the counterpart file to the given path.
---@param current string  Absolute path.
---@param cfg clanger.Config
---@return string? path  Absolute path of the counterpart or nil.
function M.find_counterpart(current, cfg)
  local kind, _ = M.classify(current)
  if kind == "unknown" then
    return nil
  end

  local dir = vim.fn.fnamemodify(current, ":h")
  local base = vim.fn.fnamemodify(current, ":t:r")
  local target_kind = (kind == "header") and "source" or "header"
  local exts = candidate_exts(cfg, target_kind)

  -- 1) Sibling lookup.
  for _, e in ipairs(exts) do
    local candidate = utils.join(dir, base .. "." .. e)
    if utils.is_file(candidate) then
      return candidate
    end
  end

  -- 2) Search via project root + include_dirs / source_dirs.
  local root = cfg._project_root or require("clanger.config").detect_root(current)
  if not root then
    return nil
  end

  local search_dirs = (target_kind == "header") and cfg.include_dirs or cfg.source_dirs
  for _, rel in ipairs(search_dirs or {}) do
    local abs_dir = utils.join(root, rel)
    if utils.is_dir(abs_dir) then
      local found = M._find_recursive(abs_dir, base, exts)
      if found then
        return found
      end
    end
  end

  return nil
end

--- Recursively search for `base.ext` under `dir`.
--- Stops after the first hit. Skips hidden directories and common junk.
---@param dir string
---@param base string
---@param exts string[]
---@return string?
function M._find_recursive(dir, base, exts)
  local stack = { dir }
  local SKIP = { build = true, [".git"] = true, node_modules = true, out = true, dist = true }
  while #stack > 0 do
    local cur = table.remove(stack)
    local iter = vim.uv.fs_scandir(cur)
    if iter then
      while true do
        local name, typ = vim.uv.fs_scandir_next(iter)
        if not name then
          break
        end
        if typ == "file" then
          for _, e in ipairs(exts) do
            if name == (base .. "." .. e) then
              return utils.join(cur, name)
            end
          end
        elseif typ == "directory" and not name:match("^%.") and not SKIP[name] then
          table.insert(stack, utils.join(cur, name))
        end
      end
    end
  end
  return nil
end

---------------------------------------------------------------------------
-- Include guard generation
---------------------------------------------------------------------------

---@param filepath string
---@param cfg clanger.Config
---@return string[] lines_to_prepend, string[] lines_to_append
function M.build_guard(filepath, cfg)
  if cfg.guard_style == "pragma" then
    return { "#pragma once", "" }, {}
  end

  local filename = vim.fn.fnamemodify(filepath, ":t:r")
  local ext = vim.fn.fnamemodify(filepath, ":e")
  local raw = cfg.default_namespace .. "_" .. filename .. "_" .. ext .. "_"
  local guard = (cfg.guard_style == "lower") and utils.lower_snake(raw) or utils.upper_snake(raw)
  return {
    ("#ifndef %s"):format(guard),
    ("#define %s"):format(guard),
    "",
  }, {
    "",
    ("#endif  // %s"):format(guard),
  }
end

---------------------------------------------------------------------------
-- Declaration parsing for :GenerateImpl
---------------------------------------------------------------------------

---@class clanger.ParsedDecl
---@field full string            The reconstructed declaration (normalized).
---@field return_type string
---@field name string            Method or function name.
---@field params string          Parameter list (without parentheses).
---@field is_const boolean
---@field is_static boolean
---@field is_virtual boolean
---@field is_pure_virtual boolean
---@field is_override boolean
---@field is_noexcept boolean
---@field is_constexpr boolean
---@field is_explicit boolean
---@field trailing_return? string  If there's a `-> T` trailing return.

--- Gather the enclosing class/struct name by walking upward.
---@param bufnr integer
---@param lnum integer  1-based.
---@return string?
function M.find_enclosing_class(bufnr, lnum)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, lnum, false)
  -- Walk backwards; stop at the first class/struct declaration whose body
  -- encloses the current line. This isn't perfect (nested classes, etc.)
  -- but it covers the >95% case.
  local stack = {}
  for i = #lines, 1, -1 do
    local ln = lines[i]
    -- Count braces on this line to approximate depth.
    local open = select(2, ln:gsub("{", ""))
    local close = select(2, ln:gsub("}", ""))
    -- We're walking backwards, so "open" unclosed-above reduces depth.
    for _ = 1, close do
      table.insert(stack, "}")
    end
    for _ = 1, open do
      if #stack > 0 then
        table.remove(stack)
      else
        -- This opening brace has no matching close before our cursor.
        -- Look at the same line (or a few above) for a class declaration.
        local search = ln
        if not search:match("class%s+[%w_]+") and not search:match("struct%s+[%w_]+") then
          -- Check the line itself and above for a class/struct header
          -- that this brace belongs to.
          for j = i, math.max(1, i - 3), -1 do
            local s = lines[j]
            local name = s:match("class%s+([%w_]+)") or s:match("struct%s+([%w_]+)")
            if name then
              return name
            end
          end
          return nil
        end
        local name = search:match("class%s+([%w_]+)") or search:match("struct%s+([%w_]+)")
        if name then
          return name
        end
        return nil
      end
    end
  end
  return nil
end

--- Parse a single-line or multi-line declaration under cursor.
---@param bufnr integer
---@param lnum integer  1-based.
---@return clanger.ParsedDecl?, string? err
function M.parse_declaration(bufnr, lnum)
  local total = vim.api.nvim_buf_line_count(bufnr)
  local start_lnum = lnum
  local lines = vim.api.nvim_buf_get_lines(bufnr, start_lnum - 1, total, false)

  -- Collect lines until we see a `;` at matching paren depth 0.
  local buf = {}
  local paren_depth = 0
  local done = false
  for _, ln in ipairs(lines) do
    table.insert(buf, ln)
    for i = 1, #ln do
      local ch = ln:sub(i, i)
      if ch == "(" then
        paren_depth = paren_depth + 1
      elseif ch == ")" then
        paren_depth = paren_depth - 1
      elseif ch == ";" and paren_depth <= 0 then
        done = true
        break
      elseif ch == "{" and paren_depth <= 0 then
        -- An inline-defined method - nothing to generate.
        return nil, "declaration already has an inline definition"
      end
    end
    if done then
      break
    end
  end

  if not done then
    return nil, "could not find end of declaration (missing semicolon?)"
  end

  -- Flatten and normalize whitespace.
  local raw = table.concat(buf, " ")
  raw = raw:match("^%s*(.-)%s*;") or raw
  raw = raw:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")

  -- Skip if it's clearly not a function (friend decls, typedefs, etc).
  if raw:match("^typedef") or raw:match("^using ") or raw:match("^friend ") then
    return nil, "not a function declaration"
  end

  -- Strip trailing cvref-qualifiers / specifiers so we can find the ( of params.
  -- We find the *outermost* parenthesized group in the declaration.
  local paren_start, paren_end
  do
    local depth = 0
    local first_open
    for i = 1, #raw do
      local ch = raw:sub(i, i)
      if ch == "(" then
        if depth == 0 then
          first_open = i
        end
        depth = depth + 1
      elseif ch == ")" then
        depth = depth - 1
        if depth == 0 then
          paren_start = first_open
          paren_end = i
          break
        end
      end
    end
  end

  if not paren_start then
    return nil, "no parameter list found"
  end

  local before = raw:sub(1, paren_start - 1):gsub("%s+$", "")
  local params = raw:sub(paren_start + 1, paren_end - 1):gsub("^%s+", ""):gsub("%s+$", "")
  local after = raw:sub(paren_end + 1):gsub("^%s+", ""):gsub("%s+$", "")

  -- Parse the tail for qualifiers.
  local is_const = after:match("%f[%a]const%f[%A]") ~= nil
  local is_override = after:match("%f[%a]override%f[%A]") ~= nil
  local is_noexcept = after:match("%f[%a]noexcept%f[%A]") ~= nil
  local is_pure = after:match("=%s*0") ~= nil or after:match("=%s*delete") ~= nil
  local trailing_return = after:match("%->%s*(.-)%s*$")
  -- Cut trailing_return's text off what would otherwise look like part of `after`.
  if trailing_return then
    trailing_return = trailing_return:gsub("%s*override%s*", ""):gsub("%s*noexcept.*$", "")
  end

  -- Parse `before` into [specifiers...] [return type...] name
  -- Strip default argument "= x" fragments? They live inside params, not before.
  local is_static = before:match("%f[%a]static%f[%A]") ~= nil
  local is_virtual = before:match("%f[%a]virtual%f[%A]") ~= nil
  local is_explicit = before:match("%f[%a]explicit%f[%A]") ~= nil
  local is_constexpr = before:match("%f[%a]constexpr%f[%A]") ~= nil

  -- Remove keywords that don't belong in the out-of-line definition.
  local cleaned = before
  for _, kw in ipairs({ "virtual", "static", "explicit", "inline" }) do
    cleaned = cleaned:gsub("%f[%a]" .. kw .. "%f[%A]", "")
  end
  cleaned = cleaned:gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")

  -- The last identifier before the `(` is the function name. Handle
  -- operator overloads and destructors.
  local name, return_type
  do
    -- Destructor: "~Name"
    local dtor = cleaned:match("(~[%w_]+)$")
    if dtor then
      name = dtor
      return_type = cleaned:sub(1, #cleaned - #dtor):gsub("%s+$", "")
    else
      -- operator overload: everything after the 'operator' keyword
      local op_pos = cleaned:find("operator")
      if op_pos then
        -- Everything from 'operator' onwards is the name.
        name = cleaned:sub(op_pos):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
        return_type = cleaned:sub(1, op_pos - 1):gsub("%s+$", "")
      else
        -- Normal case: last bare identifier.
        local ret, nm = cleaned:match("^(.-)%s+([%w_]+)$")
        if not nm then
          -- Single-token: likely a constructor ("Name")
          name = cleaned
          return_type = ""
        else
          name = nm
          return_type = ret
        end
      end
    end
  end

  return {
    full = raw,
    return_type = return_type or "",
    name = name,
    params = params,
    is_const = is_const,
    is_static = is_static,
    is_virtual = is_virtual,
    is_pure_virtual = is_pure,
    is_override = is_override,
    is_noexcept = is_noexcept,
    is_constexpr = is_constexpr,
    is_explicit = is_explicit,
    trailing_return = trailing_return,
  },
    nil
end

--- Strip default arguments from a parameter list so the definition compiles.
--- "int x = 0, std::string s = \"hi\"" -> "int x, std::string s"
---@param params string
---@return string
local function strip_defaults(params)
  if params == "" then
    return ""
  end
  local out = {}
  local depth = 0
  local buf = {}
  local skip = false
  local function flush()
    local p = table.concat(buf):gsub("^%s+", ""):gsub("%s+$", "")
    if p ~= "" then
      table.insert(out, p)
    end
    buf = {}
    skip = false
  end
  for i = 1, #params do
    local ch = params:sub(i, i)
    if ch == "<" or ch == "(" or ch == "[" then
      depth = depth + 1
      if not skip then
        table.insert(buf, ch)
      end
    elseif ch == ">" or ch == ")" or ch == "]" then
      depth = depth - 1
      if not skip then
        table.insert(buf, ch)
      end
    elseif ch == "," and depth == 0 then
      flush()
      table.insert(out, ", ")
    elseif ch == "=" and depth == 0 then
      skip = true
      -- Trim trailing space before the =.
      while #buf > 0 and buf[#buf]:match("%s") do
        table.remove(buf)
      end
    elseif not skip then
      table.insert(buf, ch)
    end
  end
  flush()
  return table.concat(out)
end

--- Build the out-of-line definition for a parsed declaration.
---@param decl clanger.ParsedDecl
---@param class_name string?
---@return string[]
function M.build_definition(decl, class_name)
  local qualified_name
  if class_name and class_name ~= "" then
    qualified_name = class_name .. "::" .. decl.name
  else
    qualified_name = decl.name
  end

  local params = strip_defaults(decl.params)

  local parts = {}
  if decl.is_constexpr then
    table.insert(parts, "constexpr")
  end
  if decl.return_type ~= "" then
    table.insert(parts, decl.return_type)
  end
  local signature = table.concat(parts, " ")
  if signature ~= "" then
    signature = signature .. " "
  end
  signature = signature .. qualified_name .. "(" .. params .. ")"
  if decl.is_const then
    signature = signature .. " const"
  end
  if decl.is_noexcept then
    signature = signature .. " noexcept"
  end
  if decl.trailing_return then
    signature = signature .. " -> " .. decl.trailing_return
  end

  return {
    signature .. " {",
    "  // TODO: implement " .. decl.name,
    "}",
    "",
  }
end

return M
