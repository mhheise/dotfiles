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

step_mise() {
    local failed="" t versions
    if ! have mise; then
        result mise FAILED "mise isn't installed (brew-bundle step)"
        return 1
    fi
    # 'mise use -g' installs what's missing, in parallel, and records the
    # tools in ~/.config/mise/config.toml. If the one call fails, each
    # tool is tried on its own so the summary can name the ones that
    # failed.
    # shellcheck disable=SC2046  # one argument per tool
    if ! mise use -g --quiet $(list_items "$MISE_TOOLS") >/dev/null 2>&1
    then
        for t in $(list_items "$MISE_TOOLS" | tr '\n' ' '); do
            retry 2 mise use -g --quiet "$t" || failed="$failed $t"
        done
    fi
    for t in $MISE_IDIOMATIC; do
        mise settings add idiomatic_version_file_enable_tools "$t" \
            >/dev/null 2>&1
    done
    eval "$(mise env -s bash 2>/dev/null)"
    if [ -n "$failed" ]; then
        result mise FAILED "couldn't install:$failed"; return 1
    fi
    versions="$(mise ls --global --current 2>/dev/null \
        | awk '{printf "%s %s, ", $1, $2}' | sed 's/, $//')"
    result mise Done "$versions"
}
