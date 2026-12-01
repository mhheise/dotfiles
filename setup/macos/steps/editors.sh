# shellcheck shell=bash
# Step: zed-extensions.
#
# Zed installs dev extensions only by hand (Install Dev Extension), so this
# puts their folders in place and reminds you to finish in Zed.

## zed-extensions

step_zed_extensions() {
    local dir="${NORDE_DIR:-$HOME/Developer/themes/norde}"
    local repo="${NORDE_REPO:-https://github.com/mhheise/norde.git}"
    local ext="$HOME/Library/Application Support/Zed/extensions/installed"
    local code="${CODE_DIR:-$HOME/Developer}" dev="${PROTON_DEV:-Developer}"
    local got="" missing="" skipped="" todo="" pd="" item rel copied=0
    local d fdir fid

    # Norde: the theme repo (the other Norde themes come from
    # .chezmoiexternal).
    if [ -d "$dir/.git" ]; then
        got="Norde"
    elif git clone -q "$repo" "$dir" 2>/dev/null; then
        got="Norde (cloned)"
    else
        missing="Norde (couldn't clone)"
    fi
    [ -d "$ext/norde" ] || todo="$(tilde "$dir")/extras/zed"

    # Private folders from Proton Drive/Developer, copied to the same place
    # under ~/Developer (two levels: Developer/<group>/<item>). Existing
    # folders are left alone, so a git repo is never touched.
    for d in "$HOME"/Library/CloudStorage/ProtonDrive-*; do
        [ -d "$d/$dev" ] && pd="$d/$dev" && break
    done
    if [ -n "$pd" ]; then
        for item in "$pd"/*/*/; do
            [ -d "$item" ] || continue
            rel="${item#"$pd"/}"; rel="${rel%/}"
            [ -e "$code/$rel" ] && continue
            mkdir -p "$code/$rel" && cp -R "$item." "$code/$rel/" \
                && copied=$((copied + 1))
        done
    fi
    [ "$copied" -gt 0 ] && got="$got, $copied from Proton Drive"

    # Flow Icons: comes from Proton Drive, copied above.
    fdir="${FLOW_ICONS_DIR:-$code/themes/flow-icons}"
    if [ -f "$fdir/extension.toml" ]; then
        got="$got, Flow Icons"
        fid="$(sed -n 's/^id *= *"\(.*\)"/\1/p' "$fdir/extension.toml" \
            | head -1)"
        [ -d "$ext/${fid:-flow-icons}" ] \
            || todo="${todo:+$todo and }$(tilde "$fdir")"
    else
        # Not a failure: Proton Drive usually hasn't synced yet on a new
        # Mac, and a failure would rerun all of setup on every apply.
        skipped="Flow Icons isn't in Proton Drive yet"
        remind "Flow Icons: put it in Proton Drive at" \
            "$dev/themes/flow-icons and let it sync. The next" \
            "'chezmoi apply' finishes this step."
    fi

    [ -n "$todo" ] \
        && remind "Zed: 'zed: extensions' > Install Dev Extension > $todo"
    if [ -n "$missing" ]; then
        result zed-extensions FAILED \
            "${got#, }${got:+; }missing: $missing"
        return 1
    fi
    if [ -n "$skipped" ]; then
        result zed-extensions Skipped "${got#, }${got:+; }$skipped"
        return 0
    fi
    result zed-extensions Done "${got#, } ready"
}
