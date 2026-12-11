# shellcheck shell=bash
# Steps: homebrew, brew-bundle, manual-apps, mise, vite-plus.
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

# install_xcode_first: installs Xcode from the App Store before the rest
# of the Brewfile, if it's listed (and its group is on) but missing.
# Some formulae (swiftlint) won't install without it, and it's the
# biggest download.
install_xcode_first() {
    local id
    [ -d /Applications/Xcode.app ] && return 0
    have mas || return 0
    grep -qx 'Xcode' <<<"$(brew bundle list --mas 2>/dev/null)" || return 0
    id="$(sed -nE 's/^[[:space:]]*mas "Xcode", id: ([0-9]+).*/\1/p' \
        "$BREWFILE")"
    [ -n "$id" ] || return 0
    info "Installing Xcode from the App Store first. It's a large" \
        "download, and the App Store shows no progress here."
    heartbeat_start "downloading Xcode"
    mas install "$id" || warn "Xcode didn't install; brew bundle tries again."
    heartbeat_stop
}

# save_caveats <installed before>: writes Homebrew's caveats (setup
# notes) for Brewfile packages installed since, to a file next to the
# log, and adds a reminder that names them. brew prints them mid-run,
# where they scroll away.
save_caveats() {
    local before="$1" new names file
    have jq || return 0
    # comm needs both lists sorted.
    new="$(comm -13 <(sort <<<"$before") \
        <({ brew list -1 --formula; brew list -1 --cask; } | sort))"
    # Only what the Brewfile lists, not the dependencies it pulled in.
    new="$(grep -Fx -f <(brew bundle list --formula --cask 2>/dev/null) \
        <<<"$new")"
    # Leave out notes about what this repo already does or chose not to:
    # the GNU tools explain their g-prefixed names and gnubin folders
    # (macOS's own commands stay first on purpose), git-lfs asks for git
    # lfs install (the shared git config has its settings), and mise
    # notes that fish activates it (config.fish does).
    new="$(grep -vxE 'coreutils|gawk|git-lfs|gnu-sed|gnu-tar|make|mise' \
        <<<"$new")"
    [ -n "$new" ] || return 0
    file="${LOG%.log}-caveats.txt"
    # shellcheck disable=SC2086  # one argument per package name
    brew info --json=v2 $new 2>/dev/null | jq -r '
        (.formulae[] | {n: .name, c: .caveats}),
        (.casks[] | {n: .token, c: .caveats})
        | select((.c // "") != "") | "==> \(.n)\n\(.c)"' >"$file"
    names="$(sed -n 's/^==> //p' "$file" | tr '\n' ' ')"
    if [ -z "$names" ]; then rm -f "$file"; return 0; fi
    remind "Homebrew notes: read what these packages say about finishing" \
        "their setup: ${names% }. They're saved in $(tilde "$file")."
}

step_brew_bundle() {
    local missing before
    if ! have brew; then
        result brew-bundle FAILED "Homebrew isn't installed"; return 1
    fi
    if brew bundle check --no-upgrade >/dev/null 2>&1; then
        result brew-bundle Already "everything in the Brewfile is installed"
        return 0
    fi
    # Some casks (OrbStack, Wireshark...) install helpers with sudo.
    need_sudo
    before="$(brew list -1 --formula; brew list -1 --cask)"
    install_xcode_first
    missing="$(brew_missing)"
    info "To install: formulae $(grep -c '^ *Formula ' <<<"$missing")," \
        "casks $(grep -c '^ *Cask ' <<<"$missing"), App Store apps" \
        "$(grep -c '^ *App ' <<<"$missing"). On a new Mac this takes a" \
        "while."
    heartbeat_start "installing"
    if retry 2 brew bundle install --no-upgrade; then
        heartbeat_stop
        save_caveats "$before"
        # chezmoi's bat-cache script ran before bat existed, so build bat's
        # theme cache now (it reads the Norde themes chezmoi downloaded).
        have bat && bat cache --build >/dev/null 2>&1
        result brew-bundle Done "Brewfile installed"
        return 0
    fi
    heartbeat_stop
    save_caveats "$before"
    missing="$(brew_missing)"
    result brew-bundle FAILED "some items didn't install:"$'\n'"$missing"
    if grep -q 'Xcode' <<<"$missing"; then
        remind "Xcode didn't install: sign in to the App Store app, then" \
            "run: $SETUP_CMD --only brew-bundle,xcode"
    fi
    return 1
}

## manual-apps

# install_app <file>: copies the first .app in a .zip or .dmg into
# /Applications. Fails if there's none, or an app of that name is already
# there. The copy goes to a .partial name first, so a failed copy never
# looks installed.
install_app() {
    local file="$1" tmp app dst rc=1
    tmp="$(mktemp -d)" || return 1
    case "$file" in
        *.zip) ditto -x -k "$file" "$tmp/src" >/dev/null 2>&1 ;;
        *.dmg) hdiutil attach -quiet -nobrowse -readonly -noautoopen \
                   -mountpoint "$tmp/src" "$file" ;;
        *)     false ;;
    esac && for app in "$tmp"/src/*.app "$tmp"/src/*/*.app; do
        [ -d "$app" ] || continue
        dst="/Applications/${app##*/}"
        [ -e "$dst" ] && break
        if ditto "$app" "$dst.partial" && mv "$dst.partial" "$dst"; then
            rc=0
        else
            rm -rf "$dst.partial"
        fi
        break
    done
    case "$file" in *.dmg) hdiutil detach -quiet "$tmp/src" ;; esac
    rm -rf "$tmp"
    return "$rc"
}

# Installs each MANUAL app that isn't installed yet from its .zip or .dmg
# in Proton Drive's PROTON_APPS folder (a file whose name starts with the
# app's, with or without its spaces). An app with no file there, or one
# that won't install, gets its download page opened instead.
step_manual_apps() {
    local line name url src="" file installed="" opened=""
    if [ -n "$PROTON_APPS" ]; then
        if ! src="$(proton_dir "$PROTON_APPS")"; then
            # Not a failure: Proton Drive usually hasn't synced yet on a
            # new Mac. Once the folder syncs, the next apply runs setup
            # again.
            result manual-apps Skipped \
                "Proton Drive/$PROTON_APPS hasn't synced yet"
            remind "Manual apps: once Proton Drive syncs $PROTON_APPS," \
                "run 'chezmoi apply' (or $SETUP_CMD --only manual-apps)."
            return 0
        fi
    fi
    while IFS= read -r line; do
        name="${line%%|*}"; url="${line#*|}"
        app_installed "$name" && continue
        file=""
        if [ -n "$src" ]; then
            # The file may drop the name's spaces (DefaultBrowser-1.2.zip).
            for file in "$src/$name"*.zip "$src/$name"*.dmg \
                "$src/${name// /}"*.zip "$src/${name// /}"*.dmg ""; do
                [ -f "$file" ] && break
            done
        fi
        if [ -n "$file" ] && install_app "$file"; then
            installed="$installed, $name"; continue
        fi
        open "$url" 2>/dev/null
        opened="$opened, $name"
        if [ -n "$file" ]; then
            remind "$name: it didn't install from $(tilde "$file");" \
                "install it from the page that just opened ($url)"
        else
            remind "$name: install it from the page that just opened" \
                "($url)"
        fi
    done <<EOF
$(list_items "$MANUAL")
EOF
    installed="${installed#, }"; opened="${opened#, }"
    if [ -n "$installed" ] && [ -n "$opened" ]; then
        result manual-apps Done \
            "installed $installed; opened download pages: $opened"
    elif [ -n "$installed" ]; then
        result manual-apps Done "installed $installed"
    elif [ -n "$opened" ]; then
        result manual-apps Done "opened download pages: $opened"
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
            remind "mise: ~/.config/mise/config.toml has a [tools] list," \
                "which overrides the repo's conf.d/dotfiles.toml. Keep" \
                "only the tools this Mac needs differently." ;;
    esac
}

# mise_install: runs 'mise install' from ~, so no project's mise.toml
# joins in. When its output isn't a terminal, mise reprints its whole
# progress display every few seconds, so the full output goes to the
# log and the screen gets one line per tool installed, plus errors.
mise_install() {
    # Turns "mise ✓ go@1.27.4   14.8s   go1.27.4.darwin-arm64.tar.gz"
    # into "✓ go@1.27.4 (14.8s)".
    local ok='s/^mise ✓ ([^ ]+) +([0-9.]+[a-z]+).*/    ✓ \1 (\2)/p'
    (cd "$HOME" && mise install --yes 2>&1) | tee -a "$LOG" \
        | sed -l -nE -e "$ok" -e 's/^mise (ERROR.*)/    \1/p'
    return "${PIPESTATUS[0]}"
}

step_mise() {
    local versions status=Already
    if ! have mise; then
        result mise FAILED "mise isn't installed (brew-bundle step)"
        return 1
    fi
    # The global tools are in ~/.config/mise/conf.d/dotfiles.toml (from
    # chezmoi). 'mise install' installs what's missing, in parallel; with
    # nothing missing, it's skipped.
    if [ -n "$(cd "$HOME" && mise ls --missing 2>/dev/null)" ]; then
        info "Installing what's missing (mise's full output is in the log)"
        if ! retry 2 mise_install; then
            result mise FAILED "mise install failed; see log"; return 1
        fi
        status=Done
    fi
    eval "$(mise env -s bash 2>/dev/null)"
    mise_config_reminder
    versions="$(mise ls --global --current 2>/dev/null \
        | awk '{printf "%s@%s, ", $1, $2}' | sed 's/, $//')"
    result mise "$status" "$versions"
}

## vite-plus

# Vite+'s global vp command (viteplus.dev), which runs each Vite+
# project's own vite-plus package. It isn't in mise's list: mise's vp
# entry is that npm package, whose vp has no 'vp env' and can't run a
# project's tests. The installer comes from the release's own tag, so
# what runs here is what was reviewed.
# renovate: datasource=github-releases depName=voidzero-dev/vite-plus
VITE_PLUS_VERSION="v1.9.0"

# vite_plus_install <home>: runs Vite+'s installer for the pinned
# version. VP_HOME keeps everything in one folder, and VP_NODE_MANAGER=no
# leaves node, npm, and the package managers to mise.
vite_plus_install() {
    local home="$1" script status=0
    local url="https://raw.githubusercontent.com/voidzero-dev/vite-plus"
    url="$url/$VITE_PLUS_VERSION/packages/cli/install.sh"
    script="$(mktemp)" || return 1
    if curl -fsSL "$url" -o "$script"; then
        VP_VERSION="${VITE_PLUS_VERSION#v}" VP_HOME="$home" \
            VP_NODE_MANAGER=no bash "$script" >>"$LOG" 2>&1 || status=1
    else
        status=1
    fi
    rm -f "$script"
    return $status
}

step_vite_plus() {
    local home="$HOME/.vite-plus" want="${VITE_PLUS_VERSION#v}"
    local vp node status=Already
    vp="$home/bin/vp"
    case "$("$vp" --version 2>/dev/null)" in
        *"$want"*) ;;
        *)
            info "Installing vp $want (the installer's output is in the log)"
            if ! retry 2 vite_plus_install "$home"; then
                result vite-plus FAILED "vp $want didn't install; see log"
                return 1
            fi
            status=Done ;;
    esac
    # An earlier 'npm install -g vite-plus' leaves the package's own vp
    # in a node's bin folder, which mise puts ahead of this one on PATH.
    # Each node mise installed has its own global packages, so look in
    # them all (the short names beside them, like 24, are links).
    for node in "${MISE_DATA_DIR:-$HOME/.local/share/mise}"/installs/node/*
    do
        [ -L "$node" ] && continue
        [ -d "$node/lib/node_modules/vite-plus" ] || continue
        if ! PATH="$node/bin:$PATH" npm uninstall -g vite-plus \
            >>"$LOG" 2>&1; then
            result vite-plus FAILED "npm's global vite-plus is still there"
            return 1
        fi
        status=Done
    done
    result vite-plus "$status" "vp $want in $(tilde "$home/bin")"
}
