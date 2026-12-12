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
    C_ERR=$'\033[31m'; C_DIM=$'\033[2m'; C_BOLD=$'\033[1m'
    C_OFF=$'\033[0m'
else
    C_STEP=""; C_OK=""; C_WARN=""; C_ERR=""; C_DIM=""; C_BOLD=""
    C_OFF=""
fi
INTERACTIVE="no"; [ -t 0 ] && INTERACTIVE="yes"

step()  { printf '\n%s==> %s%s\n' "$C_STEP" "$*" "$C_OFF"; }
info()  { step_header; printf '    %s\n' "$*"; }
warn()  { step_header; printf '    %s%s%s\n' "$C_WARN" "$*" "$C_OFF"; }

# The step whose heading hasn't printed yet. setup.sh sets it as a step
# starts, and step_header prints it just before the step's first output,
# so a step that prints nothing shows only in the summary.
PENDING_STEP=""
step_header() {
    [ -n "$PENDING_STEP" ] || return 0
    step "$PENDING_STEP"; PENDING_STEP=""
}
# show_output: prints stdin, after the step's heading if there's any.
# Read it from a file, not a pipe: a pipe would run this in a subshell,
# where printing the heading wouldn't count.
show_output() {
    local l
    while IFS= read -r l || [ -n "$l" ]; do
        step_header; printf '%s\n' "$l"
    done
}

## Results

R_NAME=(); R_STATUS=(); R_DETAIL=(); REMINDERS=(); REMIND_STEP=()
# The step running now (setup.sh sets it), so reminders can be grouped.
CURRENT_STEP=""
# result <step> <Done|Skipped|Already|FAILED> <detail>
result() { R_NAME+=("$1"); R_STATUS+=("$2"); R_DETAIL+=("$3"); }
# remind <text...>: a to-do for the summary. Words are joined with spaces,
# so a long reminder can be split across several quoted strings.
remind() { REMINDERS+=("$*"); REMIND_STEP+=("${CURRENT_STEP:-other}"); }
# remind_once <id> <text...>: a to-do that setup can't check for itself,
# so it's listed on one run only (a marker file in STATE_DIR records
# that). --all-reminders lists it again, along with the to-dos steps
# list only when they first set something up.
remind_once() {
    local marker="$STATE_DIR/reminded-$1"
    shift
    [ -f "$marker" ] && [ "$ALL_REMINDERS" != "yes" ] && return 0
    remind "$@"
    mkdir -p "$STATE_DIR" && : >"$marker"
}

## Reminders

# The groups in "Still to do", each with the steps whose reminders it
# holds. Groups and steps are in the order to work through them: the
# 1Password sign-in unlocks commit signing and GitHub, for one. Steps
# that aren't listed go under Other.
REMIND_ORDER="
Accounts and keys: ssh-1password git fish
Apps and files: homebrew brew-bundle manual-apps mise dev-folders fonts dock
Developer tools: xcode android flutter orbstack
Claude Code: mcp-servers claude-plugins
macOS settings: security time-machine
"

# term_width: the terminal's width, at most 100 (long lines are hard to
# read), or 80 if it can't be read or seems too narrow (some report 0).
# Output goes through tee, so ask the terminal itself.
term_width() {
    local w
    w="$({ stty size </dev/tty; } 2>/dev/null | awk '{print $2}')"
    case "$w" in ''|*[!0-9]*) w=80 ;; esac
    [ "$w" -lt 40 ] && w=80
    [ "$w" -gt 100 ] && w=100
    echo "$w"
}

# wrap <width> <first>: wraps stdin to the width. The first line starts
# with <first>; the rest start with as many spaces, so they line up under
# its text. Each input line starts a new line. Words are never split, so
# a long command or URL stays copyable. Color the result afterwards:
# escape codes would count toward the width.
wrap() {
    awk -v w="$1" -v first="$2" '
        BEGIN { pad = ""; while (length(pad) < length(first)) pad = pad " "
                prefix = first }
        { line = prefix; len = length(prefix); start = 1
          for (k = 1; k <= NF; k++) {
              if (!start && len + 1 + length($k) > w) {
                  print line; line = pad; len = length(pad); start = 1
              }
              line = line (start ? "" : " ") $k
              len += (start ? 0 : 1) + length($k); start = 0
          }
          print line; prefix = pad }'
}

# print_item <number> <width> <text>: one reminder, wrapped. The number
# is dimmed, and a short label before the first colon ("Atuin:") is bold.
print_item() {
    local label="1s/^( +[0-9]+\. )([^:.]{1,30}:)/\1$C_BOLD\2$C_OFF/"
    local number="1s/^( +[0-9]+\.)/$C_DIM\1$C_OFF/"
    printf '%s\n' "$3" | wrap "$2" "$(printf '    %2d. ' "$1")" \
        | sed -E -e "$label" -e "$number"
}

# print_reminders: the "Still to do" list, grouped as REMIND_ORDER says
# and numbered straight through.
print_reminders() {
    local n=${#REMINDERS[@]} i num=0 width line g st head other=""
    [ "$n" -gt 0 ] || return 0
    width="$(term_width)"
    for ((i = 0; i < n; i++)); do
        st="${REMIND_STEP[$i]}"
        case " $(tr '\n:' '  ' <<<"$REMIND_ORDER") $other " in
            *" $st "*) ;;
            *) other="$other $st" ;;
        esac
    done
    step "Still to do ($n)"
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        g="${line%%:*}"; head=""
        for st in ${line#*:}; do
            for ((i = 0; i < n; i++)); do
                [ "${REMIND_STEP[$i]}" = "$st" ] || continue
                if [ -z "$head" ]; then
                    printf '\n  %s%s%s\n' "$C_STEP" "$g" "$C_OFF"; head=1
                fi
                num=$((num + 1))
                print_item "$num" "$width" "${REMINDERS[$i]}"
            done
        done
    done <<EOF
$REMIND_ORDER
Other:$other
EOF
}

## Prompts and retries

# ask <question> <default>: sets ANSWER to the reply, or to the default
# when no one is at the keyboard. Call it directly, not as $(ask ...): in
# a subshell, the step's heading would end up in the answer.
ANSWER=""
ask() {
    local reply=""
    if [ "$INTERACTIVE" = "yes" ]; then
        step_header
        read -r -p "    $1 ${2:+[$2] }" reply </dev/tty
    fi
    # shellcheck disable=SC2034  # the steps read it
    ANSWER="${reply:-$2}"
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

# files_sum <file...>: a checksum of the files' contents, so a step can
# tell whether it changed them. Missing files count as empty.
files_sum() { cat "$@" 2>/dev/null | shasum | cut -d' ' -f1; }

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
