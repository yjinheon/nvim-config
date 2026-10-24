# Context

## Domain Terms

- Neovim configuration: the user-owned editor setup loaded from `init.lua` and `lua/config`.
- Plugin spec Adapter: a file under `lua/plugins` that describes how Lazy should load and configure plugins.
- Language Module: a file under `lua/lang` that owns one language's editor behavior, such as LSP settings, formatter selection, linter settings, DAP settings, and run commands.
- LSP Core Module: `lua/lsp/core.lua`, which owns shared LSP attach behavior, server registration, capabilities, and Mason package mapping.
- Terminal runner: `lua/util/terminal_runner.lua`, which owns opening a split terminal and running a file command.

## Placement Rules

- Put language-specific development behavior in a Language Module first.
- Keep `lua/plugins` files focused on Lazy plugin spec Adapter code.
- Keep cross-language editor behavior in a shared Module such as `lua/lsp/core.lua` or `lua/util`.
- Avoid global run functions in `lua/config/keymaps.lua`; call a Language Module or shared Module instead.
