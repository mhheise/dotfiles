# shellcheck shell=bash
# Steps: macos-defaults, hostname, dock.
#
# Finder, Dock, and keyboard settings, the computer name, and the Dock's
# apps.

## macos-defaults

step_macos_defaults() {
    local out rc n
    # defaults.sh lists what it changes, then "defaults.sh: N setting(s)
    # changed". It prints nothing when every setting is already right.
    out="$(mktemp)"
    /bin/bash "$SETUP_DIR/defaults.sh" >"$out" 2>&1
    rc=$?
    show_output <"$out"
    n="$(sed -nE 's/.*defaults\.sh: ([0-9]+) setting.*/\1/p' "$out")"
    rm -f "$out"
    if [ "$rc" -ne 0 ]; then
        result macos-defaults FAILED "defaults.sh reported errors; see log"
        return 1
    fi
    if [ "${n:-0}" -eq 0 ]; then
        result macos-defaults Already "every setting in defaults.sh is set"
    else
        result macos-defaults Done \
            "$n setting(s) changed (listed above); some need a logout"
    fi
}

## hostname

# save_local <comment> <name> <value>: adds a setting to this Mac's
# setup.local.conf (not in git), creating the file if needed. %q quotes
# the value for bash, so a name like Matt's MacBook stays one value.
save_local() {
    local f="$LOCAL_DIR/setup.local.conf"
    if [ ! -f "$f" ]; then
        printf '%s\n' "# This Mac's settings for setup.sh. It reads them" \
            "# after setup.conf, so they win. Not in git." >"$f"
    fi
    printf '\n# %s\n%s=%q\n' "$1" "$2" "$3" >>"$f"
}

step_hostname() {
    local local_name
    if [ -z "$COMPUTER_NAME" ]; then
        # Ask once, offering the current name, and keep the answer.
        if [ "$INTERACTIVE" = "yes" ]; then
            ask 'Name for this Mac:' "$(scutil --get ComputerName 2>/dev/null)"
            COMPUTER_NAME="$ANSWER"
        fi
        if [ -z "$COMPUTER_NAME" ]; then
            result hostname Skipped "COMPUTER_NAME is empty"; return 0
        fi
        save_local "This Mac's name (hostname step)." \
            COMPUTER_NAME "$COMPUTER_NAME"
        info "Saved in $(tilde "$LOCAL_DIR/setup.local.conf")."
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

# Sets the Dock once, on the first run. Apps that weren't installed yet
# are added to the end once they are, so the Dock is never reset after
# that and your own changes stay.
step_dock() {
    local marker="$STATE_DIR/dock-done" pending="$STATE_DIR/dock-pending"
    local app path added=0 left="" detail wanted
    if ! have dockutil; then
        result dock FAILED "dockutil isn't installed"; return 1
    fi
    mkdir -p "$STATE_DIR"
    if [ -f "$marker" ]; then
        if [ ! -s "$pending" ]; then
            result dock Already "set on first run; yours to change now"
            return 0
        fi
    else
        dockutil --remove all --no-restart >/dev/null 2>&1
        list_items "$DOCK_APPS" >"$pending"
        dockutil --add "$HOME/Downloads" --view grid --display stack \
            --section others --no-restart >/dev/null 2>&1
        date >"$marker"
    fi

    wanted="$(list_items "$DOCK_APPS")"
    while IFS= read -r app; do
        # Drops apps you've since taken out of DOCK_APPS.
        if [ -z "$app" ] || ! grep -qxF -- "$app" <<<"$wanted"; then
            continue
        fi
        path="$app"
        # shellcheck disable=SC2088  # literal "~/" from setup.conf
        case "$app" in "~/"*) path="$HOME/${app#\~/}" ;; esac
        if [ -d "$path" ] \
            && dockutil --add "$path" --no-restart >/dev/null 2>&1; then
            added=$((added + 1))
        else
            left="$left$app
"
        fi
    done <"$pending"
    printf '%s' "$left" >"$pending"
    [ "$added" -gt 0 ] && killall Dock 2>/dev/null

    detail="$added apps added"
    if [ -n "$left" ]; then
        result dock Skipped \
            "$detail; $(printf '%s' "$left" | grep -c .) not installed yet"
        remind "Dock: these get added once they're installed:" \
            "$(printf '%s' "$left" | tr '\n' ',' | sed 's/,$//; s/,/, /g')"
    elif [ "$added" -gt 0 ]; then
        result dock Done "$detail"
    else
        result dock Already "set on first run; yours to change now"
    fi
}
