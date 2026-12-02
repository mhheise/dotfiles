# shellcheck shell=bash
# Steps: macos-defaults, hostname, dock.
#
# Finder, Dock, and keyboard settings, the computer name, and the Dock's
# apps.

## macos-defaults

step_macos_defaults() {
    if /bin/bash "$SETUP_DIR/defaults.sh"; then
        result macos-defaults Done \
            "see defaults.sh; some need a logout to apply"
    else
        result macos-defaults FAILED "defaults.sh reported errors; see log"
        return 1
    fi
}

## hostname

step_hostname() {
    local local_name
    if [ -z "$COMPUTER_NAME" ]; then
        result hostname Skipped "COMPUTER_NAME is empty"; return 0
    fi
    # The network name: spaces become dashes, other symbols are dropped.
    local_name="$(printf '%s' "$COMPUTER_NAME" | tr ' ' '-' \
        | tr -cd 'A-Za-z0-9-')"
    if [ "$(scutil --get ComputerName 2>/dev/null)" = "$COMPUTER_NAME" ] \
        && [ "$(scutil --get LocalHostName 2>/dev/null)" = "$local_name" ]
    then
        result hostname Already "$COMPUTER_NAME ($local_name.local)"
        return 0
    fi
    need_sudo || { result hostname FAILED "sudo refused"; return 1; }
    if sudo scutil --set ComputerName "$COMPUTER_NAME" \
        && sudo scutil --set HostName "$local_name" \
        && sudo scutil --set LocalHostName "$local_name"; then
        result hostname Done "$COMPUTER_NAME ($local_name.local)"
    else
        result hostname FAILED "scutil couldn't set the name"
        return 1
    fi
}

## dock

# Sets the Dock once, on the first run where every app is installed. After
# that it's yours to change.
step_dock() {
    local marker="$STATE_DIR/dock-done" app added=0 missing=0 detail
    if [ -f "$marker" ]; then
        result dock Already "set on first run; yours to change now"
        return 0
    fi
    if ! have dockutil; then
        result dock FAILED "dockutil isn't installed"; return 1
    fi
    dockutil --remove all --no-restart >/dev/null 2>&1
    while IFS= read -r app; do
        # shellcheck disable=SC2088  # literal "~/" from setup.conf
        case "$app" in "~/"*) app="$HOME/${app#\~/}" ;; esac
        if [ ! -d "$app" ]; then
            warn "Not installed, skipped in Dock: $app"
            missing=$((missing + 1)); continue
        fi
        dockutil --add "$app" --no-restart >/dev/null 2>&1 \
            && added=$((added + 1))
    done <<EOF
$(list_items "$DOCK_APPS")
EOF
    dockutil --add "$HOME/Downloads" --view grid --display stack \
        --section others --no-restart >/dev/null 2>&1
    killall Dock 2>/dev/null
    if [ "$missing" -gt 0 ]; then
        detail="$added apps + Downloads; $missing not installed yet,"
        result dock Done "$detail so the Dock is set again next run"
    else
        mkdir -p "$STATE_DIR"; date >"$marker"
        result dock Done "$added apps + Downloads"
    fi
}
