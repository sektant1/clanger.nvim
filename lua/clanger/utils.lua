---@mod clanger.utils Utility helpers shared across clanger modules.
---@brief [[
--- Pure helpers - no side effects beyond filesystem probing.
--- All path operations are normalized to forward-slash form.
---@brief ]]

local M = {}

---@type string "/" on Unix, "\\" on Windows.
M.sep = package.config:sub(1, 1)

---@param path string
---@return string
function M.normalize(path)
  if not path or path == "" then
    return ""
  end
  path = path:gsub("\\", "/")
  -- Remove trailing slashes (but keep root "/").
  if #path > 1 then
    path = path:gsub("/+$", "")
  end
  return path
end

---@param ... string
---@return string
function M.join(...)
  local parts = { ... }
  local out = {}
  for i, p in ipairs(parts) do
    if p and p ~= "" then
      p = M.normalize(p)
      if i > 1 then
        p = p:gsub("^/+", "")
      end
      if out[#out] and not out[#out]:match("/$") then
        table.insert(out, "/")
      end
      table.insert(out, p)
    end
  end
  return table.concat(out)
end

---@param path string
---@return boolean
function M.exists(path)
  return vim.uv.fs_stat(path) ~= nil
end

---@param path string
---@return boolean
function M.is_dir(path)
  local s = vim.uv.fs_stat(path)
  return s ~= nil and s.type == "directory"
end

---@param path string
---@return boolean
function M.is_file(path)
  local s = vim.uv.fs_stat(path)
  return s ~= nil and s.type == "file"
end

--- Create directory and all parents. Returns true if it existed or was created.
---@param path string
---@return boolean ok, string? err
function M.mkdirp(path)
  if M.is_dir(path) then
    return true, nil
  end
  local ok, err = pcall(vim.fn.mkdir, path, "p")
  if not ok then
    return false, tostring(err)
  end
  return true, nil
end

--- Write a string to a file. Parent directory is created if missing.
---@param path string
---@param content string
---@return boolean ok, string? err
function M.write_file(path, content)
  local dir = vim.fn.fnamemodify(path, ":h")
  local ok, err = M.mkdirp(dir)
  if not ok then
    return false, err
  end

  local fd, open_err = vim.uv.fs_open(path, "w", 420) -- 0644
  if not fd then
    return false, ("could not open %s for writing: %s"):format(path, open_err or "?")
  end
  local write_ok, write_err = pcall(vim.uv.fs_write, fd, content, 0)
  vim.uv.fs_close(fd)
  if not write_ok then
    return false, tostring(write_err)
  end
  return true, nil
end

--- Read the full contents of a file.
---@param path string
---@return string? content, string? err
function M.read_file(path)
  local fd, open_err = vim.uv.fs_open(path, "r", 438)
  if not fd then
    return nil, open_err
  end
  local stat = vim.uv.fs_fstat(fd)
  if not stat then
    vim.uv.fs_close(fd)
    return nil, "stat failed"
  end
  local data = vim.uv.fs_read(fd, stat.size, 0)
  vim.uv.fs_close(fd)
  return data, nil
end

--- Convert a string to UPPER_SNAKE_CASE, splitting CamelCase too.
--- "MyWidget" -> "MY_WIDGET", "my-widget" -> "MY_WIDGET"
---@param s string
---@return string
function M.upper_snake(s)
  if not s or s == "" then
    return ""
  end
  -- Insert underscore between lower->Upper transitions.
  s = s:gsub("([a-z0-9])([A-Z])", "%1_%2")
  -- Replace non-word characters with underscores.
  s = s:gsub("[^%w]+", "_")
  s = s:upper()
  -- Collapse double underscores, strip leading/trailing.
  s = s:gsub("_+", "_"):gsub("^_", ""):gsub("_$", "")
  return s
end

---@param s string
---@return string
function M.lower_snake(s)
  return M.upper_snake(s):lower()
end

--- Relative path from base to target, or nil if target is not under base.
---@param target string
---@param base string
---@return string?
function M.relative_to(target, base)
  target = M.normalize(target)
  base = M.normalize(base)
  if target == base then
    return "."
  end
  local prefix = base .. "/"
  if target:sub(1, #prefix) == prefix then
    return target:sub(#prefix + 1)
  end
  return nil
end

--- Return the list of candidate folders inside `root` that match any of
--- the patterns in `dirs`. Used by the folder picker.
---@param root string
---@param dirs string[]
---@return string[]  absolute paths
function M.resolve_candidate_dirs(root, dirs)
  local results = {}
  local seen = {}
  for _, d in ipairs(dirs) do
    local abs = M.join(root, d)
    if M.is_dir(abs) and not seen[abs] then
      seen[abs] = true
      table.insert(results, abs)
      -- Also include immediate subdirectories to help with big projects.
      local iter = vim.uv.fs_scandir(abs)
      if iter then
        while true do
          local name, typ = vim.uv.fs_scandir_next(iter)
          if not name then
            break
          end
          if typ == "directory" and not name:match("^%.") then
            local sub = M.join(abs, name)
            if not seen[sub] then
              seen[sub] = true
              table.insert(results, sub)
            end
          end
        end
      end
    end
  end
  if #results == 0 then
    results = { root }
  end
  return results
end

--- Sanity-check that a string is a valid C++ identifier (class/struct name).
---@param s string
---@return boolean
function M.is_valid_identifier(s)
  if not s or s == "" then
    return false
  end
  return s:match("^[A-Za-z_][A-Za-z0-9_]*$") ~= nil
end

--- Escape Lua pattern magic characters.
---@param s string
---@return string
function M.pat_escape(s)
  return (s:gsub("([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"))
end

--- Return `YYYY` for {YEAR}.
---@return string
function M.current_year()
  return tostring(os.date("%Y"))
end

---@return string
function M.current_date()
  return tostring(os.date("%Y-%m-%d"))
end

return M
