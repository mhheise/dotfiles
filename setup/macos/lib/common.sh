# shellcheck shell=bash
# Helpers shared by setup.sh, its steps, and its modes.
#
# Sourced, not run. Nothing here does anything until a step calls it,
# except setting the output colors.

## Config lists

# Prints the items of a setup.conf list, without comments or blank lines.
list_items() {
    printf '%s\n' "$1" | sed -e 's/[[:space:]]#.*$//' -e 's/^#.*$//' \
        -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | grep -v '^$'
}

## Output

# shellcheck disable=SC2034  # the other colors are used in lib/modes.sh
if [ -t 1 ]; then
    C_STEP=$'\033[1;36m'; C_OK=$'\033[32m'; C_WARN=$'\033[33m'
    C_ERR=$'\033[31m'; C_DIM=$'\033[2m'; C_OFF=$'\033[0m'
else
    C_STEP=""; C_OK=""; C_WARN=""; C_ERR=""; C_DIM=""; C_OFF=""
fi
INTERACTIVE="no"; [ -t 0 ] && INTERACTIVE="yes"

step()  { printf '\n%s==> %s%s\n' "$C_STEP" "$*" "$C_OFF"; }
info()  { printf '    %s\n' "$*"; }
warn()  { printf '    %s%s%s\n' "$C_WARN" "$*" "$C_OFF"; }

## Results

R_NAME=(); R_STATUS=(); R_DETAIL=(); REMINDERS=()
# result <step> <Done|Skipped|Already|FAILED> <detail>
result() { R_NAME+=("$1"); R_STATUS+=("$2"); R_DETAIL+=("$3"); }
# remind <text...>: a to-do for the summary. Words are joined with spaces,
# so a long reminder can be split across several quoted strings.
remind() { REMINDERS+=("$*"); }

## Prompts and retries

# ask <question> <default>: prints the answer, or the default when no one
# is at the keyboard.
ask() {
    local reply=""
    if [ "$INTERACTIVE" = "yes" ]; then
        read -r -p "    $1 ${2:+[$2] }" reply </dev/tty
    fi
    printf '%s' "${reply:-$2}"
}

# retry <tries> <command...>: waits 5s, then 10s... between attempts.
retry() {
    local n="$1" i=1; shift
    while :; do
        "$@" && return 0
        [ "$i" -ge "$n" ] && return 1
        warn "Attempt $i failed; retrying in $((i * 5))s..."
        sleep $((i * 5)); i=$((i + 1))
    done
}

## Checks

have() { command -v "$1" >/dev/null 2>&1; }
# fisher is a fish function, not a command on PATH, so ask fish.
have_fisher() { have fish && fish -c 'type -q fisher' >/dev/null 2>&1; }

# app_installed <name>: any /Applications/<name>*.app, or the same in
# ~/Applications.
app_installed() {
    local d
    for d in /Applications "$HOME/Applications"; do
        compgen -G "$d/$1*.app" >/dev/null && return 0
    done
    return 1
}

## Files

# proton_dir <folder>: prints the path of <folder> in Proton Drive. Fails
# if Proton Drive isn't signed in or hasn't synced the folder yet.
proton_dir() {
    local d
    [ -n "$1" ] || return 1
    for d in "$HOME"/Library/CloudStorage/ProtonDrive-*; do
        [ -d "$d/$1" ] && { printf '%s' "$d/$1"; return 0; }
    done
    return 1
}

# tilde <path>: the path with your home folder written as ~, for messages
# and for files that expand ~ themselves.
tilde() {
    # shellcheck disable=SC2088  # a literal ~ is the point
    case "$1" in
        "$HOME"/*) printf '~/%s' "${1#"$HOME"/}" ;;
        *)         printf '%s' "$1" ;;
    esac
}

# ensure_block <file> <name> <content> [top]: adds a marked block once.
# Never touches the file's other lines.
ensure_block() {
    local file="$1" name="$2" content="$3" where="${4:-bottom}" tmp
    local begin="# >>> mac-setup: $name >>>" end="# <<< mac-setup: $name <<<"
    grep -qF "$begin" "$file" 2>/dev/null && return 1
    tmp="$(mktemp)"
    if [ "$where" = "top" ]; then
        { printf '%s\n%s\n%s\n\n' "$begin" "$content" "$end"
          cat "$file" 2>/dev/null; } >"$tmp"
    else
        { cat "$file" 2>/dev/null
          printf '\n%s\n%s\n%s\n' "$begin" "$content" "$end"; } >"$tmp"
    fi
    # cat, not mv, so the file keeps its permissions.
    cat "$tmp" >"$file" && rm -f "$tmp"
}

## Sudo

SUDO_PID=""
# Asks for the password once, then keeps sudo's timestamp fresh until
# setup.sh exits.
need_sudo() {
    [ -n "$SUDO_PID" ] && return 0
    info "Some steps need your password (or Touch ID, once it is set up)."
    sudo -v || return 1
    ( while kill -0 "$$" 2>/dev/null; do sudo -n true; sleep 50; done ) \
        2>/dev/null &
    SUDO_PID=$!
}
cleanup() {
    [ -n "$SUDO_PID" ] && kill "$SUDO_PID" 2>/dev/null
    heartbeat_stop
}

## Progress

HEARTBEAT_PID=""
# heartbeat_start <what>: until heartbeat_stop, prints a line after each
# minute in which setup printed nothing, so a long download that shows
# no progress (the App Store's, mostly) doesn't look stuck. It watches
# the log, which gets everything printed.
heartbeat_start() {
    local what="$1" start=$SECONDS
    heartbeat_stop
    (
        last="$(stat -f %z "$LOG" 2>/dev/null)"
        while sleep 60; do
            now="$(stat -f %z "$LOG" 2>/dev/null)"
            if [ "$now" = "$last" ]; then
                mins=$(( (SECONDS - start) / 60 ))
                info "${C_DIM}... still $what (${mins}m so far)${C_OFF}"
                now="$(stat -f %z "$LOG" 2>/dev/null)"
            fi
            last="$now"
        done
    ) &
    HEARTBEAT_PID=$!
    # Off the job list, so stopping it prints no "Terminated" line.
    disown "$HEARTBEAT_PID"
}
heartbeat_stop() {
    [ -n "$HEARTBEAT_PID" ] && kill "$HEARTBEAT_PID" 2>/dev/null
    HEARTBEAT_PID=""
}

## Homebrew

# Puts brew on PATH from either install location.
load_brew() {
    local b
    for b in /opt/homebrew/bin/brew /usr/local/bin/brew; do
        if [ -x "$b" ]; then eval "$("$b" shellenv bash)"; return 0; fi
    done
    return 1
}

# Lists Brewfile entries that aren't installed.
brew_missing() {
    brew bundle check --verbose --no-upgrade 2>&1 \
        | grep -E '^→' | sed 's/^→ */    /'
}
