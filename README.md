# clanger.nvim

> A Visual Studio–style C++ class wizard for Neovim. Deeply integrated. Zero startup cost. Pure Lua.

`clanger.nvim` gives you the *"right-click → Add Class"* experience from Visual Studio Community, but built from the ground up for modern Neovim (0.12+). Generate classes, structs, enums, and interfaces with project-aware boilerplate, switch between header/source files instantly, and stub out implementations from declarations — all driven by a single, simple `.clanger` JSON file in your project root.

---

## ✨ Features

- 🧙 **Class wizards** — `:CreateClass`, `:CreateStruct`, `:CreateEnum`, `:CreateInterface` with folder pickers scoped to your project.
- 📁 **Project-local config** — a single `.clanger` JSON file controls include dirs, source dirs, boilerplates, namespace, guard style, and author.
- 🔀 **Smart header ↔ source switching** — respects `include_dirs` / `source_dirs`, not just filename matching.
- 🏗️ **Implementation generator** — put the cursor on a declaration in a header, run `:GenerateImpl`, get a full stub in the matching `.cpp`.
- 🎯 **Picker-agnostic** — auto-detects snacks.picker, fzf-lua, telescope, mini.pick, or falls back to `vim.ui.select`. No hard dependencies.
- 📝 **Template engine** — `{CLASS_NAME}`, `{NAMESPACE}`, `{GUARD}`, `{YEAR}`, `{DATE}`, `{AUTHOR}`, `{FILENAME}` and more.
- 🧪 **`:checkhealth clanger`** — tells you exactly what's wrong with your config.
- ⚡ **Zero startup cost** — `plugin/clanger.lua` only registers command stubs. Real code loads on first use.
- 📚 **Full LuaCATS annotations** everywhere + vimdoc.

---

## 📦 Installation

### [lazy.nvim](https://github.com/folke/lazy.nvim)

```lua
{
  "yourname/clanger.nvim",
  ft = { "cpp", "c", "cxx", "hpp", "h" },
  cmd = {
    "CreateClass", "CreateStruct", "CreateEnum", "CreateInterface",
    "CppSwitch", "SwitchHeaderSource", "GenerateImpl",
    "CppAddGuard", "CppProjectInfo", "CppNewFile", "CppRenameSymbol",
  },
  opts = {
    picker = "auto",
    author = "Your Name",
    default_namespace = "MyProject",
  },
}
```

### [vim.pack](https://neovim.io/doc/user/pack.html) (Neovim 0.12+)

```lua
vim.pack.add({
  { src = "https://github.com/yourname/clanger.nvim" },
})
require("clanger").setup({})
```

### [mini.deps](https://github.com/echasnovski/mini.deps)

```lua
require("mini.deps").add({ source = "yourname/clanger.nvim" })
require("clanger").setup({})
```

---

## 🚀 Quick Start

1. `cd` into a C++ project.
2. Create a `.clanger` file in the project root (see below) — or skip this, the defaults are great.
3. Run `:CreateClass MyWidget` and pick a folder.
4. Done. Header and source file are created, opened, and ready to edit.

---

## 🧭 Commands

| Command | Description |
|---|---|
| `:CreateClass <Name>` | Create `Name.h` + `Name.cpp` from the `class` boilerplate. |
| `:CreateStruct <Name>` | Same, using the `struct` boilerplate. |
| `:CreateEnum <Name>` | Generate a scoped `enum class` in a header. |
| `:CreateInterface <Name>` | Generate a pure-virtual interface header. |
| `:CppSwitch` / `:SwitchHeaderSource` | Toggle between header and source, respecting `include_dirs`/`source_dirs`. |
| `:GenerateImpl` | Generate the implementation for the declaration under the cursor. |
| `:CppAddGuard` | Add `#pragma once` or an `#ifndef` guard to the current file. |
| `:CppProjectInfo` | Show detected project root, loaded `.clanger`, and active config. |
| `:CppNewFile <Name>` | Create a blank header/source pair with boilerplate. |
| `:CppRenameSymbol <Old> <New>` | Rename a class: both files on disk + `#include` fixups. |

All commands support completion where it makes sense (folders, file types, existing classes).

---

## ⚙️ `.clanger` — Project Configuration

Place a file named exactly `.clanger` (no extension) in your project root. It's JSON. Example:

```json
{
  "include_dirs": ["include", "src", "lib"],
  "source_dirs": ["src", "app"],
  "default_namespace": "MyProject",
  "author": "Jane Developer",
  "year": "auto",
  "guard_style": "upper",
  "header_extension": "h",
  "source_extension": "cpp",
  "indent": "    ",
  "boilerplates": {
    "class": {
      "header": "// Copyright {YEAR} {AUTHOR}\n#ifndef {GUARD}\n#define {GUARD}\n\nnamespace {NAMESPACE} {\n\nclass {CLASS_NAME} {\npublic:\n    {CLASS_NAME}();\n    ~{CLASS_NAME}();\n\n    {CLASS_NAME}(const {CLASS_NAME}&) = delete;\n    {CLASS_NAME}& operator=(const {CLASS_NAME}&) = delete;\n\nprivate:\n};\n\n}  // namespace {NAMESPACE}\n\n#endif  // {GUARD}\n",
      "cpp":    "// Copyright {YEAR} {AUTHOR}\n#include \"{HEADER_FILE}\"\n\nnamespace {NAMESPACE} {\n\n{CLASS_NAME}::{CLASS_NAME}() = default;\n{CLASS_NAME}::~{CLASS_NAME}() = default;\n\n}  // namespace {NAMESPACE}\n"
    },
    "struct": {
      "header": "#pragma once\n\nnamespace {NAMESPACE} {\n\nstruct {CLASS_NAME} {\n};\n\n}  // namespace {NAMESPACE}\n"
    },
    "enum": {
      "header": "#pragma once\n\nnamespace {NAMESPACE} {\n\nenum class {CLASS_NAME} {\n    None = 0,\n};\n\n}  // namespace {NAMESPACE}\n"
    },
    "interface": {
      "header": "#pragma once\n\nnamespace {NAMESPACE} {\n\nclass {CLASS_NAME} {\npublic:\n    virtual ~{CLASS_NAME}() = default;\n};\n\n}  // namespace {NAMESPACE}\n"
    }
  }
}
```

### Supported placeholders

| Placeholder | Expands to |
|---|---|
| `{CLASS_NAME}` | The name you passed to the command. |
| `{NAMESPACE}` | `default_namespace` from config. |
| `{GUARD}` | Include guard (e.g. `MYPROJECT_FOO_H_`). |
| `{YEAR}` | Current year, or value from config. |
| `{DATE}` | `YYYY-MM-DD`. |
| `{AUTHOR}` | `author` from config. |
| `{FILENAME}` | File name without extension. |
| `{HEADER_FILE}` | Header filename with extension (useful in `.cpp` templates). |
| `{HEADER_PATH}` | Header path relative to nearest `include_dirs` entry. |

### Guard styles

- `"upper"` (default) → `MY_PROJECT_WIDGET_H_`
- `"lower"` → `my_project_widget_h_`
- `"pragma"` → emits `#pragma once` and drops the `#ifndef`/`#define`/`#endif` scaffolding entirely.

---

---

## ⌨️ Keymaps

Keymaps are **off by default**. Turn them on with a single line:

```lua
require("clanger").setup({
  keymaps = { enabled = true },  -- enables all defaults under <leader>c
})
```

### Defaults (when `enabled = true`)

| Key | Command | Scope |
|---|---|---|
| `<leader>cc` | `:CreateClass` | global |
| `<leader>cs` | `:CreateStruct` | global |
| `<leader>ce` | `:CreateEnum` | global |
| `<leader>ci` | `:CreateInterface` | global |
| `<leader>cn` | `:CppNewFile` | global |
| `<leader>cp` | `:CppProjectInfo` | global |
| `<leader>cr` | `:CppRenameSymbol` | global |
| `<leader>co` | `:CppSwitch` | buffer-local (C/C++ only) |
| `<leader>cg` | `:GenerateImpl` | buffer-local (C/C++ only) |
| `<leader>ch` | `:CppAddGuard` | buffer-local (C/C++ only) |

Buffer-local keys are attached via a `FileType` autocmd to `c`/`cpp`/`cxx`/`cc`/`h`/`hpp`/`objc`/`objcpp` buffers, so they don't clutter your `<leader>` map when editing Python or Markdown.

### Customizing

Every entry in the `keymaps` table can be:

- **a string** — used as a suffix after `prefix`, or as a full lhs if it starts with `<`
- **a table** — `{ lhs, mode = ..., desc = ..., buffer = ..., silent = ..., noremap = ... }`
- **`false`** — skip this mapping entirely

```lua
require("clanger").setup({
  keymaps = {
    enabled = true,
    prefix = "<leader>C",                             -- change the group prefix
    CreateClass = "C",                                -- now <leader>CC
    GenerateImpl = { "<M-i>", mode = { "n", "v" } },  -- full table spec
    CppRenameSymbol = false,                          -- disable this one
  },
})
```

Or skip the prefix system entirely and specify full lhs values — any key that starts with `<` is used verbatim:

```lua
require("clanger").setup({
  keymaps = {
    CreateClass = "<leader>nc",          -- treated as full lhs
    CppSwitch   = "<M-o>",               -- treated as full lhs
    -- Even with `enabled = false`, explicit table specs still apply:
    GenerateImpl = { "<F5>", desc = "stub method" },
  },
})
```

You can see exactly what's bound with `:CppProjectInfo` or `:checkhealth clanger`.

---

## 🔧 `setup()` — Global Configuration

Everything in `.clanger` can also be set globally. `.clanger` always wins when present.

```lua
require("clanger").setup({
  picker = "auto", -- "telescope" | "fzf-lua" | "snacks" | "mini" | "native" | "auto"
  author = "Your Name",
  default_namespace = "MyProject",
  year = "auto",
  guard_style = "upper",
  header_extension = "h",
  source_extension = "cpp",
  indent = "    ",
  include_dirs = { "include", "src", "lib" },
  source_dirs = { "src", "app" },
  root_markers = {
    "compile_commands.json", "CMakeLists.txt", "meson.build",
    "conanfile.txt", ".clanger", ".git",
  },
  default_boilerplates = {
    -- Override the built-in templates here, as Lua tables.
  },
  commands = {
    -- Rename any command. Set to false to disable.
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
    enabled = false,        -- set to true to enable the default set below
    prefix = "<leader>c",
    CreateClass = "c",      -- -> <leader>cc
    CreateStruct = "s",     -- -> <leader>cs
    CreateEnum = "e",
    CreateInterface = "i",
    CppSwitch = "o",        -- buffer-local
    GenerateImpl = "g",     -- buffer-local
    CppAddGuard = "h",      -- buffer-local
    CppProjectInfo = "p",
    CppNewFile = "n",
    CppRenameSymbol = "r",
  },
})
```

---

## 💡 Tips

- Run `:checkhealth clanger` after setup. It'll tell you which pickers were detected, whether your `.clanger` parses cleanly, and whether the detected root looks like a C++ project.
- The folder picker is scoped to directories that match your `source_dirs` / `include_dirs` — so you never accidentally drop a class into `build/`.
- `:GenerateImpl` works on the declaration under the cursor. Put your cursor on `void foo() const;` in a header and run it.

---

## 📜 License

MIT.
