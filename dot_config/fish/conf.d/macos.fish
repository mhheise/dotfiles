# macOS shell environment: Homebrew, app-provided tools, and editors.
#
# fish runs conf.d/ files before config.fish, so PATH is ready before
# config.fish starts the tools that need it. These settings apply to
# scripts too, not just interactive shells.

## Homebrew

if test -x /opt/homebrew/bin/brew
    /opt/homebrew/bin/brew shellenv fish | source
end
set -gx HOMEBREW_NO_ANALYTICS 1
set -gx HOMEBREW_NO_ENV_HINTS 1
# libpq (psql, pg_dump) is keg-only: Homebrew leaves it off PATH so it
# can't clash with a full PostgreSQL install.
fish_add_path -g /opt/homebrew/opt/libpq/bin

## SSH

# Use 1Password's SSH agent (~/.1password/agent.sock links to its socket).
# In an SSH session into this Mac, keep the forwarded agent instead.
if not set -q SSH_CONNECTION
    set -gx SSH_AUTH_SOCK ~/.1password/agent.sock
end

## App-provided tools

# Android SDK, which setup installs (the android step) and Android Studio
# shares. adb comes from its platform-tools. fish_add_path skips folders
# that don't exist yet.
set -gx ANDROID_HOME ~/Library/Android/sdk
fish_add_path -g $ANDROID_HOME/platform-tools $ANDROID_HOME/emulator \
    $ANDROID_HOME/cmdline-tools/latest/bin

# OrbStack's docker and orb commands.
fish_add_path -g ~/.orbstack/bin

# Homebrew doesn't auto-update its Claude Code cask; this lets Claude Code
# run `brew upgrade claude-code` itself.
set -gx CLAUDE_CODE_PACKAGE_MANAGER_AUTO_UPDATE 1

## Editors

# hx-auto (~/.local/bin) starts Helix with the light or dark Norde theme,
# whichever matches the system's appearance.
set -gx EDITOR hx-auto
set -gx VISUAL "zed --wait"

## Limits

# Dev servers and file watchers open many files; macOS's default limit is
# 256. Falls back to 10240 where the hard limit is lower.
ulimit -n 65536 2>/dev/null; or ulimit -n 10240 2>/dev/null
