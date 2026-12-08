#!/usr/bin/env bash
# Claude Code status line: two lines of fields with dim dots between.
#
#   Sonnet 5.5 · high · v2.1.300 · $0.2500
#   ctx 50% 500k/1.0M · cache 90% · 5h 25% 2h30m · 7d 10% 5d00h
#
# Claude Code sends the session's state to this script as JSON and shows
# what it prints (settings.json names the script). A field with no data
# yet (effort, cost, cache, and the rate limits) is left out, dot and
# all. Needs jq.

input=$(cat)

## Colors

RESET='\033[0m'
BOLD='\033[1m'
DIM='\033[2m'
CYAN='\033[36m'
GREEN='\033[32m'
YELLOW='\033[33m'
RED='\033[31m'

# The dot between fields, dimmed so it stays in the background.
DIV="${DIM} · ${RESET}"

## Helpers

# field <jq path>: that value from the JSON, or nothing if it's missing.
field() {
    jq -r "$1 // empty" <<<"$input"
}

# at_least <number> <threshold>: true if number >= threshold. awk does
# the comparison because the percentages can have decimals.
at_least() {
    awk -v n="$1" -v t="$2" 'BEGIN { exit !(n >= t) }'
}

# Color for how much of something is used: green, yellow from 60%, red
# from 85%.
pct_color() {
    if at_least "$1" 85; then
        printf '%s' "$RED"
    elif at_least "$1" 60; then
        printf '%s' "$YELLOW"
    else
        printf '%s' "$GREEN"
    fi
}

# Color for a rate where high is good (cache hits): green from 80%,
# yellow from 50%, red below.
rate_color() {
    if at_least "$1" 80; then
        printf '%s' "$GREEN"
    elif at_least "$1" 50; then
        printf '%s' "$YELLOW"
    else
        printf '%s' "$RED"
    fi
}

# Time from now until a Unix timestamp: "5d03h", "3h12m", or "45m".
time_until() {
    local diff d h m
    diff=$(($1 - $(date +%s)))
    if [ "$diff" -le 0 ]; then
        echo "now"; return
    fi
    d=$((diff / 86400))
    h=$(((diff % 86400) / 3600))
    m=$(((diff % 3600) / 60))
    if [ "$d" -gt 0 ]; then
        printf '%dd%02dh' "$d" "$h"
    elif [ "$h" -gt 0 ]; then
        printf '%dh%02dm' "$h" "$m"
    else
        printf '%dm' "$m"
    fi
}

# A token count in short form: 950, 156k, 1.2M.
format_tokens() {
    awk -v n="$1" 'BEGIN {
        if (n >= 1000000) { printf "%.1fM", n / 1000000 }
        else if (n >= 1000) { printf "%dk", int(n / 1000 + 0.5) }
        else { printf "%d", n }
    }'
}

# "<label> <pct>% <time left>" for a rate limit, given its used
# percentage and reset time.
limit_cell() {
    local label="$1" pct="$2" reset="$3" left=""
    [ -n "$reset" ] && left=" ${DIM}$(time_until "$reset")${RESET}"
    printf '%s' "$label $(pct_color "$pct")${BOLD}" \
        "$(printf '%.0f' "$pct")%${RESET}$left"
}

# Joins its arguments with the dot.
join_cells() {
    local out="" cell
    for cell in "$@"; do
        out="${out:+$out$DIV}$cell"
    done
    printf '%s' "$out"
}

## Fields

model=$(field .model.display_name)
effort=$(field .effort.level)
version=$(field .version)
cost=$(field .cost.total_cost_usd)

used_pct=$(field .context_window.used_percentage)
ctx_max=$(field .context_window.context_window_size)
input_tokens=$(field .context_window.total_input_tokens)
# Missing before the first reply and right after /compact.
cache_read=$(field .context_window.current_usage.cache_read_input_tokens)

five_pct=$(field .rate_limits.five_hour.used_percentage)
five_reset=$(field .rate_limits.five_hour.resets_at)
seven_pct=$(field .rate_limits.seven_day.used_percentage)
seven_reset=$(field .rate_limits.seven_day.resets_at)

input_tokens=${input_tokens:-0}
# Older versions don't report the window's size.
if ! [ "$ctx_max" -gt 0 ] 2>/dev/null; then
    ctx_max=200000
fi

## Line 1: model, effort, version, and cost

# "Claude Opus 5.5 (1M context)" becomes "Opus 5.5".
model="${model:-Unknown}"
model="${model#Claude }"
model="${model% (*)}"

line1=("${CYAN}${BOLD}${model}${RESET}")
[ -n "$effort" ] && line1+=("$effort")
[ -n "$version" ] && line1+=("${DIM}v${RESET}${version}")
[ -n "$cost" ] && line1+=("${DIM}\$${RESET}$(printf '%.4f' "$cost")")

## Line 2: context, cache hits, and rate limits

line2=()

# "ctx 50% 500k/1.0M"
if [ -n "$used_pct" ]; then
    tokens=""
    if [ "$input_tokens" -gt 0 ]; then
        tokens="$(format_tokens "$input_tokens")/$(format_tokens "$ctx_max")"
        tokens=" ${DIM}${tokens}${RESET}"
    fi
    cell="ctx $(pct_color "$used_pct")${BOLD}"
    line2+=("$cell$(printf '%.0f' "$used_pct")%${RESET}$tokens")
fi

# "cache 90%": the share of input tokens read from the prompt cache.
if [ -n "$cache_read" ] && [ "$input_tokens" -gt 0 ] 2>/dev/null; then
    hit=$(awk -v r="$cache_read" -v t="$input_tokens" \
        'BEGIN { printf "%.0f", r / t * 100 }')
    line2+=("cache $(rate_color "$hit")${BOLD}${hit}%${RESET}")
fi

# "5h 25% 2h30m" and "7d 10% 5d00h"
[ -n "$five_pct" ] && line2+=("$(limit_cell 5h "$five_pct" "$five_reset")")
[ -n "$seven_pct" ] \
    && line2+=("$(limit_cell 7d "$seven_pct" "$seven_reset")")

## Output

# %b turns the \033 color codes above into real escape characters.
printf '%b' "$(join_cells "${line1[@]}")"
if [ "${#line2[@]}" -gt 0 ]; then
    printf '\n%b' "$(join_cells "${line2[@]}")"
fi
