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
    brew bundle list "--$1" --file "$BREWFILE" | wc -l | tr -d ' '
}

mode_dry_run() {
    local problems=0 names json s kind n t latest
    step "Steps that would run"
    for s in $(list_items "$STEPS"); do selected "$s" && info "$s"; done

    step "Brewfile ($BREWFILE)"
    have brew || {
        warn "Homebrew isn't installed, so packages can't be checked."
        return 0
    }
    info "$(brew_count formula) formulae, $(brew_count cask) casks," \
        "$(brew_count mas) App Store apps (groups that are on)"
    for kind in formula cask; do
        names="$(brew bundle list --$kind --file "$BREWFILE" | tr '\n' ' ')"
        [ -z "$names" ] && continue
        for n in $names; do
            if ! json="$(brew info --json=v2 --$kind "$n" 2>/dev/null)"; then
                warn "$kind $n: NOT FOUND (renamed or removed?)"
                problems=$((problems + 1)); continue
            fi
            if printf '%s' "$json" | grep -q '"disabled": *true'; then
                warn "$kind $n: DISABLED by Homebrew: replace or remove it"
                problems=$((problems + 1))
            elif printf '%s' "$json" | grep -q '"deprecated": *true'; then
                warn "$kind $n: deprecated (still installs; plan a" \
                    "replacement)"
                problems=$((problems + 1))
            fi
        done
    done

    step "mise tools"
    if have mise; then
        for t in $(list_items "$MISE_TOOLS"); do
            latest="$(mise ls-remote "${t%@*}" 2>/dev/null | tail -1)"
            [ -n "$latest" ] && continue
            warn "$t: mise can't find this tool"; problems=$((problems + 1))
        done
        info "checked $(list_items "$MISE_TOOLS" | wc -l | tr -d ' ') tools"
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
    local listed p
    step "Listed but not installed"
    brew_missing || true
    brew bundle check --no-upgrade --file "$BREWFILE" >/dev/null 2>&1 \
        && info "(nothing)"

    step "Installed but not in the Brewfile (dependencies are hidden)"
    listed=" $(brew bundle list --formula --cask --file "$BREWFILE" \
        | sed 's#.*/##' | tr '\n' ' ') "
    { brew leaves --installed-on-request 2>/dev/null
      brew list --cask 2>/dev/null; } | sort -u | while read -r p; do
        case "$listed" in *" ${p##*/} "*) ;; *) info "$p" ;; esac
    done
    info "${C_DIM}Add the ones to keep to the Brewfile; remove the rest" \
        "with brew uninstall.${C_OFF}"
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
        local ids
        ids="$(mas outdated 2>/dev/null | awk '{print $1}')"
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
        if [ "$UPDATE_SKIP_XCODE" = "yes" ] \
            && mas outdated 2>/dev/null | grep -q '^497799835'; then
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
