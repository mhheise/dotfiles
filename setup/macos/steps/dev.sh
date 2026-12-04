# shellcheck shell=bash
# Steps: xcode, android, flutter, orbstack.
#
# First-run setup for toolchains that need their app opened or licenses
# accepted.

## xcode

step_xcode() {
    local xc=/Applications/Xcode.app notes failed="" out
    if [ ! -d "$xc" ]; then
        result xcode Skipped "Xcode isn't installed yet"
        remind "Xcode: install it (App Store, or turn on xcodes in the" \
            "Brewfile), then run: $SETUP_CMD --only xcode"
        return 0
    fi
    # Each check runs without sudo; sudo is asked for only when one fails.
    if [ "$(xcode-select -p 2>/dev/null)" != "$xc/Contents/Developer" ]; then
        need_sudo || { result xcode FAILED "sudo refused"; return 1; }
        sudo xcode-select -s "$xc/Contents/Developer" \
            || failed="$failed, xcode-select"
    fi
    if ! xcodebuild -license check >/dev/null 2>&1; then
        need_sudo || { result xcode FAILED "sudo refused"; return 1; }
        sudo xcodebuild -license accept 2>/dev/null \
            || failed="$failed, license"
    fi
    if ! xcodebuild -checkFirstLaunchStatus 2>/dev/null; then
        need_sudo || { result xcode FAILED "sudo refused"; return 1; }
        sudo xcodebuild -runFirstLaunch || failed="$failed, first launch"
    fi
    # "disabled" contains "enabled", so match the whole phrase.
    case "$(DevToolsSecurity -status 2>/dev/null)" in
        *"currently enabled"*) ;;
        *)
            need_sudo || { result xcode FAILED "sudo refused"; return 1; }
            sudo DevToolsSecurity -enable >/dev/null \
                || failed="$failed, DevToolsSecurity"
            ;;
    esac
    if [ -n "$failed" ]; then
        result xcode FAILED "couldn't finish: ${failed#, }"
        return 1
    fi

    notes="license accepted, first-launch done"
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
            else
                notes="$notes, iOS simulator download FAILED"
                remind "Retry: xcodebuild -downloadPlatform iOS"
            fi
        fi
    fi
    result xcode Done "$notes ($(xcodebuild -version 2>/dev/null | head -1))"
}

## android

step_android() {
    local sdk="$HOME/Library/Android/sdk" sm
    local tools="Android Studio > Settings > Languages & Frameworks >"
    tools="$tools Android SDK > SDK Tools"
    sm="$sdk/cmdline-tools/latest/bin/sdkmanager"
    if [ ! -d "$sdk" ]; then
        result android Skipped "no SDK yet"
        remind "Android Studio: open it once and finish its setup wizard" \
            "(it installs the SDK). In $tools, also tick 'Android SDK" \
            "Command-line Tools'. Then run: $SETUP_CMD --only android,flutter"
        return 0
    fi
    if [ ! -x "$sm" ]; then
        result android Skipped "SDK found, but no command-line tools"
        remind "Android SDK: in $tools, tick 'Android SDK Command-line" \
            "Tools', then run: $SETUP_CMD --only android,flutter"
        return 0
    fi
    # The pipeline's own status is useless here: yes always dies of SIGPIPE
    # once sdkmanager stops reading, so check sdkmanager's alone.
    yes | ANDROID_HOME="$sdk" "$sm" --licenses >/dev/null 2>&1
    local rc="${PIPESTATUS[1]}"
    if [ "$rc" -ne 0 ]; then
        result android FAILED "sdkmanager --licenses exited $rc"
        return 1
    fi
    result android Done "SDK licenses accepted ($sdk)"
}

## flutter

step_flutter() {
    local out
    if ! have flutter; then
        result flutter Skipped "flutter isn't in mise's tools"; return 0
    fi
    flutter config --no-analytics >/dev/null 2>&1
    dart --disable-analytics >/dev/null 2>&1
    flutter config --no-cli-animations >/dev/null 2>&1
    info "flutter doctor:"
    out="$(flutter doctor 2>&1)"
    printf '%s\n' "$out" | sed 's/^/      /'
    if grep -qE '^\[(!|✗)\]' <<<"$out"; then
        result flutter Done \
            "analytics off; flutter doctor lists issues (see above)"
        remind "Flutter: fix what 'flutter doctor' flags. Most clear up" \
            "after the xcode and android steps."
    else
        result flutter Done "analytics off; flutter doctor is clean"
    fi
}

## orbstack

step_orbstack() {
    if [ ! -d /Applications/OrbStack.app ]; then
        result orbstack Skipped "OrbStack isn't installed"; return 0
    fi
    if have docker && docker info >/dev/null 2>&1; then
        result orbstack Already "Docker engine is running"; return 0
    fi
    if ! open -a OrbStack 2>/dev/null; then
        result orbstack FAILED "couldn't open OrbStack; open it yourself"
        return 1
    fi
    result orbstack Done "opened OrbStack"
    remind "OrbStack: finish its first-run window (choose Docker). In" \
        "Settings, turn on 'Start at login' if you want containers" \
        "available right away."
}
