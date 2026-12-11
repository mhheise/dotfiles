# fish shell setup shared by every machine.
#
# fish runs conf.d/*.fish before this file, so machine-specific PATH and
# environment settings there are already in place. Each tool is checked
# for first, so a fresh machine has a working shell before its tools are
# installed.

## Environment (scripts too)

# Commands installed by uv, pipx, and many install scripts.
fish_add_path -g ~/.local/bin
# Vite+'s vp command, which setup installs (the vite-plus step). Only vp
# lives here; node and the package managers still come from mise.
fish_add_path -g ~/.vite-plus/bin
# OrbStack's command-line tools, such as orb. OrbStack added a line like
# this itself, and won't add it again now that it's gone.
test -f ~/.orbstack/shell/init2.fish; and source ~/.orbstack/shell/init2.fish

# File-name colors for eza, fd, ls, and others. There's no automatic
# light/dark switch for these, so they stay on the dark palette.
test -f ~/.config/norde/ls-colors.sh; and source ~/.config/norde/ls-colors.sh

if not status is-interactive
    # Scripts and editors that start fish non-interactively still see the
    # tools mise manages. Nothing below applies to them. (On Windows, the
    # setup script puts mise's shims on PATH instead; see below.)
    command -q mise; and not set -q MSYSTEM
    and mise activate fish --shims | source
    return
end

## Shell

# No "Welcome to fish" banner.
set -g fish_greeting

## Abbreviations

# These expand as you type, so history shows the full command, and scripts
# and pasted commands still get the real `ls` and `cat`.
abbr -a g git
command -q lazygit; and abbr -a lg lazygit
command -q docker; and abbr -a dc 'docker compose'
if command -q eza
    abbr -a ls eza
    abbr -a ll 'eza -l --git'
    abbr -a la 'eza -la --git'
    abbr -a lt 'eza --tree --level 2'
end
if command -q bat
    abbr -a cat bat
    # `cmd --help` becomes colored, paged help.
    abbr -a --position anywhere -- --help '--help | bat -plhelp'
end

## Colors

# fish 4.3+ switches between the theme's dark and light colors to match
# the terminal.
if test -f $__fish_config_dir/themes/norde.theme
    fish_config theme choose norde
end

## fzf.fish

# Key bindings (from the plugin): ctrl+alt+f files, ctrl+alt+l git log,
# ctrl+alt+s git status. ctrl+r goes to Atuin instead when it's installed.
# Find hidden files too (but not inside .git), and preview folders with
# eza.
set -g fzf_fd_opts --hidden --exclude .git
command -q eza; and set -g fzf_preview_dir_cmd eza --all --color=always

## Tools

# On Windows, mise is a Windows program and its hook would add C:\ paths
# that MSYS2's fish can't use; the shims on PATH stand in.
command -q mise; and not set -q MSYSTEM; and mise activate fish | source
# Atuin: searchable, synced shell history on ctrl+r. The up arrow keeps
# fish's own prefix search, and `?` stays a plain character instead of
# opening Atuin AI.
if command -q atuin
    functions -q fzf_configure_bindings; and fzf_configure_bindings --history=
    atuin init fish --disable-up-arrow --disable-ai | source
end
# --print-full-init skips the second starship run and temp file that
# plain `starship init fish` uses.
command -q starship; and starship init fish --print-full-init | source
# zoxide asks to be initialized last.
command -q zoxide; and zoxide init fish | source
