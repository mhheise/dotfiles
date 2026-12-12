# shellcheck shell=bash
# Steps: preflight, touchid-sudo, security, time-machine.
#
# Checks the Mac can be set up, then the system-level security settings.

## preflight

step_preflight() {
    local ver arch major
    if [ "$(uname -s)" != "Darwin" ]; then
        result preflight FAILED "not macOS"; return 1
    fi
    if [ "$(id -u)" = "0" ]; then
        result preflight FAILED "don't run as root or with sudo"; return 1
    fi
    ver="$(sw_vers -productVersion)"; arch="$(uname -m)"; major="${ver%%.*}"
    if [ "$major" -lt 15 ]; then
        result preflight FAILED \
            "macOS $ver is too old; update to 15 or later first"
        return 1
    fi
    [ "$arch" != "arm64" ] && remind "Intel Mac: Homebrew stopped" \
        "building for Intel in Sept 2026, so some packages will build" \
        "from source."
    if ! curl -fsSI --max-time 10 https://github.com >/dev/null; then
        result preflight FAILED "can't reach github.com"; return 1
    fi
    result preflight Done "macOS $ver, $arch"
}

## touchid-sudo

step_touchid_sudo() {
    local f=/etc/pam.d/sudo_local tmpl=/etc/pam.d/sudo_local.template
    local tid='auth[[:space:]]+sufficient[[:space:]]+pam_tid\.so'
    if grep -qE "^[[:space:]]*$tid" "$f" 2>/dev/null; then
        result touchid-sudo Already "Touch ID works for sudo"; return 0
    fi
    if [ ! -f "$tmpl" ]; then
        result touchid-sudo Skipped "no sudo_local.template on this macOS"
        return 0
    fi
    need_sudo || { result touchid-sudo FAILED "sudo refused"; return 1; }
    # sudo_local survives macOS updates; /etc/pam.d/sudo doesn't. Copy
    # Apple's template with its Touch ID line uncommented.
    if sed -E "s/^#[[:space:]]*($tid)/\1/" "$tmpl" | sudo tee "$f" >/dev/null \
        && grep -q '^auth.*pam_tid' "$f"; then
        result touchid-sudo Done "Touch ID (or Apple Watch) now approves sudo"
    else
        result touchid-sudo FAILED "couldn't write $f"; return 1
    fi
}

## security

step_security() {
    local fw=/usr/libexec/ApplicationFirewall/socketfilterfw
    local notes="" changed=0 k
    # Reading these needs no sudo, so only ask for it when something differs.
    if ! grep -q 'enabled' <<<"$("$fw" --getglobalstate 2>/dev/null)"; then
        need_sudo || { result security FAILED "sudo refused"; return 1; }
        sudo "$fw" --setglobalstate on >/dev/null && changed=$((changed + 1))
    fi
    # Built-in and downloaded signed apps may accept connections.
    if [ "$("$fw" --getallowsigned 2>/dev/null | grep -c 'ENABLED')" -lt 2 ]
    then
        need_sudo || { result security FAILED "sudo refused"; return 1; }
        sudo "$fw" --setallowsigned on >/dev/null
        sudo "$fw" --setallowsignedapp on >/dev/null \
            && changed=$((changed + 1))
    fi
    if ! grep -q "is $FIREWALL_STEALTH" \
        <<<"$("$fw" --getstealthmode 2>/dev/null)"; then
        need_sudo || { result security FAILED "sudo refused"; return 1; }
        sudo "$fw" --setstealthmode "$FIREWALL_STEALTH" >/dev/null \
            && changed=$((changed + 1))
    fi
    notes="firewall on (stealth $FIREWALL_STEALTH)"

    # Check for and download updates; install security responses and data
    # files automatically. macOS upgrades themselves stay your call.
    local su=/Library/Preferences/com.apple.SoftwareUpdate
    for k in AutomaticCheckEnabled AutomaticDownload CriticalUpdateInstall \
        ConfigDataInstall; do
        [ "$(defaults read "$su" "$k" 2>/dev/null)" = "1" ] && continue
        need_sudo || { result security FAILED "sudo refused"; return 1; }
        sudo defaults write "$su" "$k" -bool true && changed=$((changed + 1))
    done
    notes="$notes; auto security updates"
    [ "$changed" -gt 0 ] && notes="$notes; $changed setting(s) changed"

    if grep -q 'On' <<<"$(fdesetup status 2>/dev/null)"; then
        notes="$notes; FileVault on"
    else
        notes="$notes; FileVault OFF"
        remind "Turn on FileVault: System Settings > Privacy & Security >" \
            "FileVault. Store the recovery key in 1Password, not in iCloud" \
            "if you'd rather Apple not hold it."
    fi
    grep -q 'enabled' <<<"$(csrutil status 2>/dev/null)" \
        || remind "SIP: System Integrity Protection is off. Turn it back" \
            "on from Recovery unless you need it off."
    grep -q 'enabled' <<<"$(spctl --status 2>/dev/null)" \
        || remind "Gatekeeper: it's off. Turn it back on:" \
            "sudo spctl --global-enable"

    # sysadminctl reads the delay (it needs your password to change it).
    case "$(sysadminctl -screenLock status 2>&1)" in
        *"immediate"*|*" 0 seconds"*) notes="$notes; screen locks at once" ;;
        *) remind "Lock screen: System Settings > Lock Screen >" \
               "'Require password after screen saver begins or display" \
               "is turned off' = Immediately" ;;
    esac
    # macOS keeps this list where setup can't read it, so say it once.
    remind_once developer-tools \
        "Developer Tools: System Settings > Privacy & Security >" \
        "Developer Tools, turn on each terminal you build from, such as" \
        "Ghostty. Builds run faster because macOS skips its malware scan" \
        "for programs started from that terminal; only do it for" \
        "terminals you trust."
    if [ "$changed" -gt 0 ]; then
        result security Done "$notes"
    else
        result security Already "$notes"
    fi
}

## time-machine

step_time_machine() {
    local dest n=0 denied=0 p out notes app fda status=Done
    dest="$(tmutil destinationinfo 2>/dev/null)"
    if grep -q '^Name' <<<"$dest"; then
        notes="backing up to $(printf '%s' "$dest" \
            | awk -F' : ' '/^Name/ {print $2; exit}')"
    else
        notes="no backup destination yet"
        remind "Time Machine: plug in a backup drive, or on a network drive" \
            "make a private SMB share with Time Machine support turned on" \
            "and a size limit. Then System Settings > General > Time" \
            "Machine > Add Backup Disk, pick it, turn on 'Encrypt backup'," \
            "and save the password in 1Password."
    fi

    # sudo is only asked for once a folder needs excluding.
    while IFS= read -r p; do
        # shellcheck disable=SC2088  # matching a literal "~/" from setup.conf
        case "$p" in "~/"*) p="$HOME/${p#\~/}" ;; esac
        [ -e "$p" ] || continue
        case "$(tmutil isexcluded "$p" 2>/dev/null)" in
            *"[Excluded]"*) continue ;;
        esac
        need_sudo || { result time-machine FAILED "sudo refused"; return 1; }
        if out="$(sudo tmutil addexclusion -p "$p" 2>&1)"; then
            n=$((n + 1))
        elif grep -q 'Full Disk Access' <<<"$out"; then
            # Even with sudo, tmutil needs the terminal app that runs
            # setup to have Full Disk Access.
            denied=$((denied + 1))
        else
            warn "Couldn't exclude $(tilde "$p"): $out"
        fi
    done <<EOF
$(list_items "$TM_EXCLUDE")
EOF
    notes="$notes; $n new exclusion(s)"
    if [ "$denied" -gt 0 ]; then
        # Skipped, not FAILED: rerunning setup can't grant the access.
        status=Skipped
        notes="$notes; $denied need Full Disk Access"
        case "$TERM_PROGRAM" in
            Apple_Terminal) app="Terminal" ;;
            ghostty)        app="Ghostty" ;;
            zed)            app="Zed" ;;
            *)              app="your terminal app" ;;
        esac
        # The link opens that page in System Settings directly.
        fda="x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
        remind "Time Machine: $denied folder(s) couldn't be excluded from" \
            "backups until $app has Full Disk Access. Open System" \
            "Settings > Privacy & Security > Full Disk Access (or run:" \
            "open '$fda'), click +, add $app, and turn it on. macOS" \
            "applies it once $app restarts, so quit and reopen it, then" \
            "run: $SETUP_CMD --only time-machine"
    fi

    if have asimov; then
        # asimov runs on a daily timer, so brew lists it as scheduled.
        grep -qE '^asimov +(started|scheduled)' \
            <<<"$(brew services list 2>/dev/null)" \
            || brew services start asimov >/dev/null 2>&1
        notes="$notes; asimov runs daily"
    fi
    result time-machine "$status" "$notes"
}
