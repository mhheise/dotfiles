# shellcheck shell=bash
# Steps: xcode, android, flutter, orbstack.
#
# First-run setup for toolchains that need their app opened or licenses
# accepted.

## xcode

step_xcode() {
    local xc=/Applications/Xcode.app notes failed="" out status=Already
    local mcp_dir
    if [ ! -d "$xc" ]; then
        result xcode Skipped "Xcode isn't installed yet"
        remind "Xcode: install it (App Store, or turn on xcodes in the" \
            "Brewfile), then run: $SETUP_CMD --only xcode"
        return 0
    fi
    # Each check runs without sudo; sudo is asked for only when one fails.
    if [ "$(xcode-select -p 2>/dev/null)" != "$xc/Contents/Developer" ]; then
        need_sudo || { result xcode FAILED "sudo refused"; return 1; }
        status=Done
        sudo xcode-select -s "$xc/Contents/Developer" \
            || failed="$failed, xcode-select"
    fi
    if ! xcodebuild -license check >/dev/null 2>&1; then
        need_sudo || { result xcode FAILED "sudo refused"; return 1; }
        status=Done
        sudo xcodebuild -license accept 2>/dev/null \
            || failed="$failed, license"
    fi
    if ! xcodebuild -checkFirstLaunchStatus 2>/dev/null; then
        need_sudo || { result xcode FAILED "sudo refused"; return 1; }
        status=Done
        # It prints its progress itself.
        step_header
        sudo xcodebuild -runFirstLaunch || failed="$failed, first launch"
    fi
    # "disabled" contains "enabled", so match the whole phrase.
    case "$(DevToolsSecurity -status 2>/dev/null)" in
        *"currently enabled"*) ;;
        *)
            need_sudo || { result xcode FAILED "sudo refused"; return 1; }
            status=Done
            sudo DevToolsSecurity -enable >/dev/null \
                || failed="$failed, DevToolsSecurity"
            ;;
    esac
    # Xcode's MCP server (xcode in MCP_SERVERS) needs headless mode, which
    # is off until enabled, and serves only folders you allow. CODE_DIR is
    # allowed once (a marker records it), so agents can build any project
    # there. Older Xcodes have no mcp-server, and skip this.
    if xcrun --find mcp-server >/dev/null 2>&1; then
        case "$(xcrun mcp-server status 2>/dev/null)" in
            *"Permission: disabled"*)
                need_sudo || { result xcode FAILED "sudo refused"; return 1; }
                status=Done
                # shellcheck disable=SC2024  # the log is yours, not root's
                sudo xcrun mcp-server enable >>"$LOG" 2>&1 \
                    || failed="$failed, MCP server"
                ;;
        esac
        mcp_dir="$STATE_DIR/xcode-mcp-folder"
        if [ -d "$CODE_DIR" ] \
            && [ "$(cat "$mcp_dir" 2>/dev/null)" != "$CODE_DIR" ]; then
            need_sudo || { result xcode FAILED "sudo refused"; return 1; }
            status=Done
            # --always: for good, not just 24 hours. Its output goes to the
            # log, in case it fails.
            # shellcheck disable=SC2024  # the log is yours, not root's
            if sudo xcrun mcp-server allow-folder "$CODE_DIR" --always \
                >>"$LOG" 2>&1; then
                mkdir -p "$STATE_DIR"; printf '%s\n' "$CODE_DIR" >"$mcp_dir"
            else
                failed="$failed, MCP folder"
            fi
        fi
    fi
    if [ -n "$failed" ]; then
        result xcode FAILED "couldn't finish: ${failed#, }"
        return 1
    fi

    notes="license accepted, first-launch done"
    [ -f "$STATE_DIR/xcode-mcp-folder" ] \
        && notes="$notes, MCP server on for $(tilde "$CODE_DIR")"
    out="$(xcrun simctl list runtimes 2>/dev/null)"
    if ! grep -q '^iOS' <<<"$out"; then
        if [ "$XCODE_IOS_PLATFORM" != "yes" ]; then
            remind "No iOS simulator runtime: Xcode > Settings >" \
                "Components, or xcodebuild -downloadPlatform iOS"
        else
            info "Downloading the iOS simulator runtime (large; several" \
                "minutes)..."
            if xcodebuild -downloadPlatform iOS; then
                notes="$notes, iOS simulator installed"
                status=Done
            else
                notes="$notes, iOS simulator download FAILED"
                remind "Retry: xcodebuild -downloadPlatform iOS"
            fi
        fi
    fi
    result xcode "$status" \
        "$notes ($(xcodebuild -version 2>/dev/null | head -1))"
}

## android

# sdk_install <android> <sdk> <package...>: installs SDK packages with the
# android command (which accepts their licenses), its progress bars going
# to the log only. It exits 0 even when a package isn't found, so check
# that each package's folder is there instead.
sdk_install() {
    local cli="$1" sdk="$2" pkg
    shift 2
    "$cli" --sdk="$sdk" sdk install "$@" </dev/null >>"$LOG" 2>&1
    for pkg in "$@"; do
        [ -d "$sdk/$pkg" ] || return 1
    done
}

# Installs the Android SDK where Android Studio and Flutter look for it,
# without Android Studio's setup wizard: the command-line tools (Flutter
# wants them, and they bring the SDK's own android command) and
# ANDROID_PACKAGES. A package's name is also its folder in the SDK.
step_android() {
    local sdk="$HOME/Library/Android/sdk" cli pkg missing="" cask="" rc
    for pkg in cmdline-tools/latest $(list_items "$ANDROID_PACKAGES"); do
        [ -d "$sdk/$pkg" ] || missing="$missing $pkg"
    done
    if [ -z "$missing" ]; then
        result android Already "every package is in $(tilde "$sdk")"
        return 0
    fi
    cli="$sdk/cmdline-tools/latest/bin/android"
    if [ ! -x "$cli" ]; then
        # A new SDK: the android-cli cask's copy installs it, then comes
        # off again if setup added it, so the SDK's copy is the only one
        # on PATH.
        if ! brew list --cask android-cli >/dev/null 2>&1; then
            if ! brew install --cask android-cli >>"$LOG" 2>&1; then
                result android FAILED "couldn't install the android-cli cask"
                return 1
            fi
            cask=android-cli
        fi
        cli="$(brew --prefix)/bin/android"
    fi
    info "Installing into $(tilde "$sdk"):$missing" \
        "(the android command's output is in the log)"
    # shellcheck disable=SC2086  # one argument per package
    sdk_install "$cli" "$sdk" $missing; rc=$?
    [ -n "$cask" ] && brew uninstall --cask "$cask" >>"$LOG" 2>&1
    if [ "$rc" -ne 0 ]; then
        result android FAILED "some SDK packages didn't install; see log"
        return 1
    fi
    missing="$(sed 's/^ //; s/ /, /g' <<<"$missing")"
    result android Done "installed $missing ($(tilde "$sdk"))"
}

## flutter

step_flutter() {
    local out files before status=Done
    if ! have flutter; then
        result flutter Skipped "flutter isn't in mise's tools"; return 0
    fi
    # Already, unless these change Flutter's or Dart's settings.
    files="$HOME/.config/flutter/settings"
    files="$files $HOME/.dart-tool/dart-flutter-telemetry.config"
    # shellcheck disable=SC2086  # two paths without spaces
    before="$(files_sum $files)"
    flutter config --no-analytics >/dev/null 2>&1
    dart --disable-analytics >/dev/null 2>&1
    flutter config --no-cli-animations >/dev/null 2>&1
    # shellcheck disable=SC2086
    [ "$(files_sum $files)" = "$before" ] && status=Already
    out="$(flutter doctor 2>&1)"
    # The report shows only when it flags something.
    if grep -qE '^\[(!|✗)\]' <<<"$out"; then
        info "flutter doctor:"
        printf '%s\n' "$out" | sed 's/^/      /'
        result flutter "$status" \
            "analytics off; flutter doctor lists issues (see above)"
        remind "Flutter: fix what 'flutter doctor' flags. Most clear up" \
            "after the xcode and android steps."
    else
        result flutter "$status" "analytics off; flutter doctor is clean"
    fi
}

## orbstack

# Opens OrbStack once, so its first-run window (where you choose Docker)
# is waiting. It opens in the background, behind the terminal, and never
# again once OrbStack has run (it then has ~/.orbstack).
step_orbstack() {
    if [ ! -d /Applications/OrbStack.app ]; then
        result orbstack Skipped "OrbStack isn't installed"; return 0
    fi
    if have docker && docker info >/dev/null 2>&1; then
        result orbstack Already "Docker engine is running"; return 0
    fi
    if [ -d "$HOME/.orbstack" ]; then
        result orbstack Already "set up; open it when you need Docker"
        return 0
    fi
    if ! open -g -a OrbStack 2>/dev/null; then
        result orbstack FAILED "couldn't open OrbStack; open it yourself"
        return 1
    fi
    result orbstack Done "opened OrbStack in the background"
    remind "OrbStack: finish its first-run window, behind this one (choose" \
        "Docker). In Settings, turn on 'Start at login' if you want" \
        "containers available right away."
}
