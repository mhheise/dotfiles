# shellcheck shell=bash
# The --list, --dry-run, --diff, and --update modes of setup.sh.
#
# Each runs instead of the normal steps; see the usage in setup.sh.

## --list

mode_list() {
    list_items "$STEPS"
}

## --dry-run

# brew_count <kind>: how many Brewfile entries of that kind are turned on.
brew_count() {
    brew bundle list "--$1" | wc -l | tr -d ' '
}

# count_lines <text>: how many non-empty lines it has.
count_lines() {
    printf '%s\n' "$1" | grep -c .
}

# brew_problem <kind> <json file> <index> [name]: warns and returns 0 if
# that entry of brew info's JSON is disabled or deprecated. plutil reads
# the JSON without starting another Homebrew.
brew_problem() {
    local kind="$1" file="$2" key name="$4"
    key="formulae.$3"; [ "$kind" = cask ] && key="casks.$3"
    [ -n "$name" ] || name="$(plutil -extract "$key.full_name" raw -o - \
        "$file" 2>/dev/null || plutil -extract "$key.full_token" raw -o - \
        "$file" 2>/dev/null)"
    if [ "$(plutil -extract "$key.disabled" raw -o - "$file" \
        2>/dev/null)" = true ]; then
        warn "$kind $name: DISABLED by Homebrew: replace or remove it"
    elif [ "$(plutil -extract "$key.deprecated" raw -o - "$file" \
        2>/dev/null)" = true ]; then
        warn "$kind $name: deprecated (still installs; plan a replacement)"
    else
        return 1
    fi
}

# brew_tap_of <kind> <name>: prints owner/tap if the Brewfile lists the
# entry with its tap ("owner/tap/name"). brew bundle list prints only
# the short name.
brew_tap_of() {
    local word=brew
    [ "$1" = cask ] && word=cask
    sed -nE "s|^[[:space:]]*$word \"([^\"/]+/[^\"/]+)/([^\"/]+)\".*|\2 \1|p" \
        "$BREWFILE" | awk -v n="$2" '$1 == n {print $2; exit}'
}

mode_dry_run() {
    local problems=0 names json s kind n formulae casks i top tap
    step "Steps that would run"
    for s in $(list_items "$STEPS"); do selected "$s" && info "$s"; done

    step "Brewfile ($BREWFILE)"
    have brew || {
        warn "Homebrew isn't installed, so packages can't be checked."
        return 0
    }
    formulae="$(brew bundle list --formula)"
    casks="$(brew bundle list --cask)"
    info "$(count_lines "$formulae") formulae," \
        "$(count_lines "$casks") casks, $(brew_count mas) App Store apps" \
        "(groups that are on)"
    json="$(mktemp)"
    for kind in formula cask; do
        names="$formulae"; [ "$kind" = cask ] && names="$casks"
        names="$(printf '%s' "$names" | tr '\n' ' ')"
        [ -z "${names// /}" ] && continue
        # One brew info for the whole list. It fails if any name is
        # unknown; then each is looked up on its own to find which.
        # shellcheck disable=SC2086  # one argument per name
        if brew info --json=v2 --$kind $names >"$json" 2>/dev/null; then
            top=formulae; [ "$kind" = cask ] && top=casks
            n="$(plutil -extract "$top" raw -o - "$json" 2>/dev/null)"
            i=0
            while [ "$i" -lt "${n:-0}" ]; do
                brew_problem "$kind" "$json" "$i" \
                    && problems=$((problems + 1))
                i=$((i + 1))
            done
            continue
        fi
        for n in $names; do
            if ! brew info --json=v2 --$kind "$n" >"$json" 2>/dev/null; then
                # On a new Mac, third-party taps aren't added yet;
                # brew bundle adds them before it installs.
                tap="$(brew_tap_of "$kind" "$n")"
                if [ -n "$tap" ] && ! grep -qxF "$tap" <<<"$(brew tap)"
                then
                    info "$kind $n: in $tap, which isn't added yet" \
                        "(brew bundle adds it), so not checked"
                    continue
                fi
                warn "$kind $n: NOT FOUND (renamed or removed?)"
                problems=$((problems + 1)); continue
            fi
            brew_problem "$kind" "$json" 0 "$n" && problems=$((problems + 1))
        done
    done
    rm -f "$json"

    step "mise tools"
    if have mise; then
        # What 'mise install' would add from the global config.
        if ! (cd "$HOME" && mise install --dry-run 2>&1) | sed 's/^/    /'
        then
            warn "mise can't read its config or find a tool (see above)"
            problems=$((problems + 1))
        fi
    else
        info "mise isn't installed yet"
    fi

    printf '\n'
    if [ "$problems" -gt 0 ]; then
        warn "$problems problem(s) flagged above."
    else
        printf '    %sEvery package and tool was found.%s\n' "$C_OK" "$C_OFF"
    fi
}

## --diff

mode_diff() {
    have brew || { echo "Homebrew isn't installed."; return 1; }
    step "Listed but not installed"
    brew_missing || true
    brew bundle check --no-upgrade >/dev/null 2>&1 && info "(nothing)"

    step "Installed but not in the Brewfile (dependencies are hidden)"
    # Without --force, cleanup only lists what it would remove. It exits 1
    # when it finds something.
    brew bundle cleanup || true
    info "${C_DIM}Add the ones to keep to the Brewfile; remove the rest" \
        "with brew uninstall (brew untap for taps).${C_OFF}"
}

## --update

mode_update() {
    if have brew; then
        step "Update: Homebrew"
        if brew update && brew upgrade; then
            result update-brew Done \
                "formulae and casks upgraded (self-updating apps skipped)"
        else
            result update-brew FAILED "see log"
        fi
        brew cleanup --prune=30 >/dev/null 2>&1
    fi

    if have mas; then
        step "Update: App Store"
        local ids xcode=""
        ids="$(mas outdated 2>/dev/null | awk '{print $1}')"
        # Xcode's App Store id, looked up in the same list.
        case " $(printf '%s' "$ids" | tr '\n' ' ') " in
            *" 497799835 "*) xcode=yes ;;
        esac
        [ "$UPDATE_SKIP_XCODE" = "yes" ] \
            && ids="$(printf '%s\n' "$ids" | grep -vx 497799835)"
        # shellcheck disable=SC2086  # $ids: one argument per app id
        if [ -z "$ids" ]; then
            result update-mas Already "nothing to update"
        elif mas upgrade $ids; then
            result update-mas Done "apps updated"
        else
            result update-mas FAILED "see log"
        fi
        if [ "$UPDATE_SKIP_XCODE" = "yes" ] && [ -n "$xcode" ]; then
            remind "An Xcode update is waiting. Install it when convenient:" \
                "mas upgrade 497799835"
        fi
    fi

    if have mise; then
        step "Update: mise"
        if mise upgrade --yes; then
            result update-mise Done \
                "runtimes upgraded (within the versions you pinned)"
        else
            result update-mise FAILED "see log"
        fi
    fi

    if have_fisher; then
        step "Update: fish plugins"
        if fish -c 'fisher update' >/dev/null 2>&1; then
            result update-fish Done "plugins updated"
        else
            result update-fish FAILED "fisher update failed"
        fi
    fi

    if have gh && gh auth status >/dev/null 2>&1; then
        step "Update: gh extensions"
        gh extension upgrade --all >/dev/null 2>&1
        result update-gh Done "extensions upgraded"
    fi

    step "macOS updates"
    local su; su="$(softwareupdate --list 2>&1)"
    if printf '%s' "$su" | grep -q '\* Label'; then
        printf '%s\n' "$su" | grep -A1 '\* Label' | sed 's/^/    /'
        remind "macOS updates are waiting:" \
            "System Settings > General > Software Update"
        result update-macos Done "updates available (not installed)"
    else
        result update-macos Already "macOS is up to date"
    fi
}
