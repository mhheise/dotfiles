# shellcheck shell=bash
# Steps: homebrew, brew-bundle, manual-apps, mise.
#
# Installs everything listed in the Brewfile and setup.conf.

## homebrew

step_homebrew() {
    local installer
    local url=https://raw.githubusercontent.com/Homebrew/install
    url="$url/HEAD/install.sh"
    if have brew; then
        result homebrew Already "$(brew --version | head -1)"
    else
        need_sudo || { result homebrew FAILED "sudo refused"; return 1; }
        info "Installing Homebrew..."
        if ! installer="$(curl -fsSL "$url")"; then
            result homebrew FAILED "couldn't download the installer"; return 1
        fi
        if ! NONINTERACTIVE=1 /bin/bash -c "$installer"; then
            result homebrew FAILED "installer failed; see log"; return 1
        fi
        if ! load_brew; then
            result homebrew FAILED "brew not found after install"; return 1
        fi
        result homebrew Done "installed $(brew --version | head -1)"
    fi
    [ "$HOMEBREW_ANALYTICS" = "off" ] && brew analytics off >/dev/null 2>&1
    return 0
}

## brew-bundle

step_brew_bundle() {
    local missing
    if ! have brew; then
        result brew-bundle FAILED "Homebrew isn't installed"; return 1
    fi
    if brew bundle check --no-upgrade --file "$BREWFILE" >/dev/null 2>&1; then
        result brew-bundle Already "everything in the Brewfile is installed"
        return 0
    fi
    # Some casks (OrbStack, Wireshark...) install helpers with sudo.
    need_sudo
    if retry 2 brew bundle install --no-upgrade --file "$BREWFILE"; then
        # chezmoi's bat-cache script ran before bat existed, so build bat's
        # theme cache now (it reads the Norde themes chezmoi downloaded).
        have bat && bat cache --build >/dev/null 2>&1
        result brew-bundle Done "Brewfile installed"
        return 0
    fi
    missing="$(brew_missing)"
    result brew-bundle FAILED "some items didn't install:"$'\n'"$missing"
    if printf '%s' "$missing" | grep -q 'Xcode'; then
        remind "Xcode didn't install: sign in to the App Store app, then" \
            "run: setup.sh --only brew-bundle,xcode"
    fi
    return 1
}

## manual-apps

# Opens the download page of each MANUAL app that isn't installed yet.
step_manual_apps() {
    local line name url opened=""
    while IFS= read -r line; do
        name="${line%%|*}"; url="${line#*|}"
        app_installed "$name" && continue
        open "$url" 2>/dev/null
        opened="$opened, $name"
        remind "Install $name from the page that just opened ($url)"
    done <<EOF
$(list_items "$MANUAL")
EOF
    if [ -n "$opened" ]; then
        result manual-apps Done "opened download pages: ${opened#, }"
    else
        result manual-apps Already "all installed"
    fi
}

## mise

# mise_config_reminder: setup used to write the global tools into
# ~/.config/mise/config.toml, where they'd still override the repo's
# list. Points them out until they're removed.
mise_config_reminder() {
    local f="$HOME/.config/mise/config.toml"
    [ -f "$f" ] || return 0
    case "$(cat "$f")" in
        *"[tools]"*)
            # shellcheck disable=SC2088  # message text, not a path
            remind "~/.config/mise/config.toml has a [tools] list, which" \
                "overrides the repo's conf.d/dotfiles.toml. Keep only the" \
                "tools this Mac needs differently." ;;
    esac
}

step_mise() {
    local versions
    if ! have mise; then
        result mise FAILED "mise isn't installed (brew-bundle step)"
        return 1
    fi
    # The global tools are in ~/.config/mise/conf.d/dotfiles.toml (from
    # chezmoi). 'mise install' installs what's missing, in parallel; it
    # runs from ~ so no project's mise.toml joins in.
    if ! (cd "$HOME" && retry 2 mise install --yes); then
        result mise FAILED "mise install failed; see log"; return 1
    fi
    eval "$(mise env -s bash 2>/dev/null)"
    mise_config_reminder
    versions="$(mise ls --global --current 2>/dev/null \
        | awk '{printf "%s %s, ", $1, $2}' | sed 's/, $//')"
    result mise Done "$versions"
}
