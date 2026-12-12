#!/bin/bash
#  setup.sh - first-time setup and upkeep for a Mac. Safe to rerun: every
#  step checks what's already done and skips it.
#
#  USAGE
#    setup.sh                    run every step in setup.conf
#    setup.sh --only git,xcode   run just these steps
#    setup.sh --skip dock        run everything except these
#    setup.sh --dry-run          preview, and flag packages that are gone
#    setup.sh --diff             installed vs. listed
#    setup.sh --update           update everything: Homebrew, App Store,
#                                mise, gh extensions; lists macOS updates
#    setup.sh --list             list the steps
#    setup.sh --all-reminders    also list the first-time to-dos again
#
#  Written for the bash 3.2 that ships with macOS (no associative arrays,
#  no mapfile, no ${var,,}). Steps live in steps/, helpers in lib/.

set -o pipefail

# Run as mac-setup, $0 is the link in ~/.local/bin, so follow it to
# this folder. chezmoi writes the link as a full path.
SETUP_DIR="${BASH_SOURCE[0]}"
[ -L "$SETUP_DIR" ] && SETUP_DIR="$(readlink "$SETUP_DIR")"
SETUP_DIR="$(cd "$(dirname "$SETUP_DIR")" && pwd)"
BREWFILE="$SETUP_DIR/Brewfile"
LOCAL_DIR="$HOME/.config/mac-setup"
STATE_DIR="$HOME/.local/state/mac-setup"
LOG_DIR="$HOME/Library/Logs/mac-setup"
OP_SOCK="$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock"
OP_SIGN="/Applications/1Password.app/Contents/MacOS/op-ssh-sign"

## Arguments

MODE="install"; ONLY=""; SKIP=""; ALL_REMINDERS="no"
while [ $# -gt 0 ]; do
    case "$1" in
        --dry-run) MODE="dry-run" ;;
        --diff)    MODE="diff" ;;
        --update)  MODE="update" ;;
        --list)    MODE="list" ;;
        --all-reminders) ALL_REMINDERS="yes" ;;
        --only|--skip)
            if [ $# -lt 2 ] || [ -z "$2" ] || [ "${2#-}" != "$2" ]; then
                echo "$1 needs a step list, like $1 git,fish" >&2; exit 2
            fi
            if [ "$1" = --only ]; then ONLY=",$2,"; else SKIP=",$2,"; fi
            shift ;;
        # Prints the usage above: the comment lines after the #! line.
        -h|--help) awk 'NR > 1 && !/^#/ {exit} NR > 1' "$0" \
                       | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $1 (try --help)" >&2; exit 2 ;;
    esac
    shift
done

## Config

# shellcheck source=setup.conf
. "$SETUP_DIR/setup.conf"
# shellcheck disable=SC1091
[ -f "$LOCAL_DIR/setup.local.conf" ] && . "$LOCAL_DIR/setup.local.conf"

## Libraries and steps

# A new steps/ file needs a line here too. A step runs only if setup.conf
# lists it and a step_<name> function exists for it.
# shellcheck source=lib/common.sh
. "$SETUP_DIR/lib/common.sh"
# shellcheck source=lib/modes.sh
. "$SETUP_DIR/lib/modes.sh"
# shellcheck source=steps/system.sh
. "$SETUP_DIR/steps/system.sh"
# shellcheck source=steps/packages.sh
. "$SETUP_DIR/steps/packages.sh"
# shellcheck source=steps/shell.sh
. "$SETUP_DIR/steps/shell.sh"
# shellcheck source=steps/editors.sh
. "$SETUP_DIR/steps/editors.sh"
# shellcheck source=steps/macos.sh
. "$SETUP_DIR/steps/macos.sh"
# shellcheck source=steps/dev.sh
. "$SETUP_DIR/steps/dev.sh"
# shellcheck source=steps/claude.sh
. "$SETUP_DIR/steps/claude.sh"
trap cleanup EXIT

# A misspelled --only or --skip name would otherwise run nothing, quietly.
for s in $(printf '%s' "$ONLY,$SKIP" | tr ',' ' '); do
    grep -qxF "$s" <<<"$(list_items "$STEPS")" && continue
    echo "Unknown step: $s (see setup.sh --list)" >&2; exit 2
done

## Environment

# How reminders tell you to rerun a step: mac-setup if the shell that
# started setup finds it, or else the full path. On a new Mac the first
# run starts from zsh, which doesn't look in ~/.local/bin.
SETUP_CMD="$(tilde "$SETUP_DIR/setup.sh")"
have mac-setup && SETUP_CMD="mac-setup"
load_brew
# Homebrew 6 asks before installing; this script has already decided.
export HOMEBREW_NO_ASK=1
export HOMEBREW_NO_ENV_HINTS=1
# Every brew bundle call reads the Brewfile from here.
export HOMEBREW_BUNDLE_FILE="$BREWFILE"
[ "$HOMEBREW_ANALYTICS" = "off" ] && export HOMEBREW_NO_ANALYTICS=1
have mise && eval "$(mise env -s bash 2>/dev/null)"

## Main

# selected <step>: whether --only and --skip let this step run.
selected() {
    case "$ONLY" in "") ;; *",$1,"*) ;; *) return 1 ;; esac
    case "$SKIP" in *",$1,"*) return 1 ;; esac
    return 0
}

# Prints each step's result, then the reminders. Returns the failure count.
# A long or multi-line detail wraps under the detail column.
summary() {
    local i n=${#R_NAME[@]} failed=0 color width
    width="$(term_width)"
    step "Summary"
    for ((i = 0; i < n; i++)); do
        case "${R_STATUS[$i]}" in
            FAILED)  color="$C_ERR"; failed=$((failed + 1)) ;;
            Skipped) color="$C_WARN" ;;
            *)       color="$C_OK" ;;
        esac
        # Wrap first, then color the status (the 8 columns after the
        # name).
        printf '%s\n' "${R_DETAIL[$i]}" | wrap "$width" \
            "$(printf '    %-16s %-8s ' "${R_NAME[$i]}" "${R_STATUS[$i]}")" \
            | sed -E "1s/^(.{21})(.{8})/\1$color\2$C_OFF/"
    done
    print_reminders
    printf '\n    Log: %s\n' "$LOG"
    return $failed
}

mkdir -p "$LOG_DIR" "$STATE_DIR" "$LOCAL_DIR"
LOG="$LOG_DIR/setup-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee -a "$LOG") 2>&1

case "$MODE" in
    list)    mode_list; exit 0 ;;
    dry-run) mode_dry_run; exit 0 ;;
    diff)    mode_diff; exit 0 ;;
    update)  mode_update; summary; exit $? ;;
esac

for s in $(list_items "$STEPS"); do
    selected "$s" || continue
    fn="step_$(printf '%s' "$s" | tr '-' '_')"
    if ! declare -F "$fn" >/dev/null; then
        warn "Unknown step in setup.conf: $s"; continue
    fi
    PENDING_STEP="$s"; CURRENT_STEP="$s"
    if ! "$fn"; then
        # Later steps depend on these; stop rather than pile up errors.
        case "$s" in preflight|homebrew) summary; exit 1 ;; esac
    fi
    # A step that printed nothing leaves no heading behind.
    PENDING_STEP=""
done
summary
