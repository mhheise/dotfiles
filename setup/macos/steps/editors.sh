# shellcheck shell=bash
# Steps: dev-folders, fonts.
#
# Zed installs dev extensions only by hand (Install Dev Extension), so this
# puts their folders in place and reminds you to finish in Zed. It also
# copies private folders from Proton Drive, such as licensed fonts, which
# the fonts step then installs.

## dev-folders

# copy_tree <from> <to>: cp -R that prints only cp's first three errors
# and a count of the rest. When Proton Drive hasn't downloaded a folder,
# cp fails on every file in it, which once put 16,000 lines in the log.
copy_tree() {
    local errs count status=0
    errs="$(cp -R "$1" "$2" 2>&1 >/dev/null)" || status=1
    if [ -n "$errs" ]; then
        count="$(printf '%s\n' "$errs" | wc -l | tr -d ' ')"
        printf '%s\n' "$errs" | sed -n '1,3p' >&2
        [ "$count" -gt 3 ] \
            && echo "cp: ... and $((count - 3)) more errors like these" >&2
    fi
    return $status
}

step_dev_folders() {
    local dir="$NORDE_DIR" repo="$NORDE_REPO"
    local ext="$HOME/Library/Application Support/Zed/extensions/installed"
    local code="$CODE_DIR" dev="$PROTON_DEV"
    local got="" missing="" skipped="" todo="" pd="" item rel copied=0
    local loose=""
    local fdir fid
    if [ -z "$code" ] || [ -z "$dev" ] || [ -z "$dir" ]; then
        result dev-folders FAILED \
            "set CODE_DIR, PROTON_DEV, and NORDE_DIR in setup.conf"
        return 1
    fi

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
    # folders are left alone, so a git repo is never touched. Each copy goes
    # to a .partial folder first and is renamed only once it's complete, so
    # a failed copy is retried next time instead of left half done.
    pd="$(proton_dir "$dev")"
    if [ -n "$pd" ]; then
        for item in "$pd"/*/*/; do
            [ -d "$item" ] || continue
            rel="${item#"$pd"/}"; rel="${rel%/}"
            [ -e "$code/$rel" ] && continue
            rm -rf "$code/$rel.partial"
            if mkdir -p "$code/$rel.partial" \
                && copy_tree "$item." "$code/$rel.partial/" \
                && mv "$code/$rel.partial" "$code/$rel"; then
                copied=$((copied + 1))
            else
                rm -rf "$code/$rel.partial"
                missing="${missing:+$missing, }$rel (copy failed)"
            fi
        done
        # Files right in Developer or a group folder aren't copied, only
        # folders. List them, so they can be moved into one.
        for item in "$pd"/* "$pd"/*/*; do
            [ -f "$item" ] && loose="${loose:+$loose, }${item#"$pd"/}"
        done
        [ -n "$loose" ] && remind "Proton Drive: only folders in" \
            "$dev/<group> are copied, so these files weren't; move each" \
            "into a folder: $loose"
    fi
    [ "$copied" -gt 0 ] && got="$got, $copied from Proton Drive"

    # Flow Icons: comes from Proton Drive, copied above.
    fdir="$FLOW_ICONS_DIR"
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
            "$dev/extensions/flow-icons-zed and let it sync. The" \
            "next 'chezmoi apply' finishes this step."
    fi

    [ -n "$todo" ] \
        && remind "Zed: 'zed: extensions' > Install Dev Extension > $todo"
    if [ -n "$missing" ]; then
        result dev-folders FAILED \
            "${got#, }${got:+; }missing: $missing"
        return 1
    fi
    if [ -n "$skipped" ]; then
        result dev-folders Skipped "${got#, }${got:+; }$skipped"
        return 0
    fi
    result dev-folders Done "${got#, } ready"
}

## fonts

# Installs the font files under FONTS_DIR (any folder depth) for this
# user, copying each one to ~/Library/Fonts if it's missing or different.
# ~/Library/Fonts is one folder, so of two files with the same name in
# different subfolders, only the first is installed.
step_fonts() {
    local dir="$FONTS_DIR" lib="$HOME/Library/Fonts"
    local f name dest added=0 total=0 seen="/" dups=""
    if [ -z "$dir" ]; then
        result fonts FAILED "set FONTS_DIR in setup.conf"; return 1
    fi
    if [ ! -d "$dir" ]; then
        result fonts Skipped "no $(tilde "$dir") folder"; return 0
    fi
    mkdir -p "$lib"
    while IFS= read -r f; do
        name="$(basename "$f")"
        case "$seen" in
            */"$name"/*) dups="$dups $(tilde "$f")"; continue ;;
        esac
        seen="$seen$name/"
        total=$((total + 1))
        dest="$lib/$name"
        cmp -s "$f" "$dest" && continue
        cp "$f" "$dest" && added=$((added + 1))
    done < <(find "$dir" -type f \( -iname '*.otf' -o -iname '*.otc' \
        -o -iname '*.ttc' -o -iname '*.ttf' \) | sort)
    [ -n "$dups" ] && remind "Fonts: these share a file name with another" \
        "font, so they weren't installed; rename them:$dups"

    if [ "$total" -eq 0 ]; then
        result fonts Skipped "no font files in $(tilde "$dir")"
    elif [ "$added" -eq 0 ]; then
        result fonts Already "$total fonts installed"
    else
        result fonts Done "installed $added of $total fonts"
        remind "Fonts: restart apps that were open to see the new fonts"
    fi
}
