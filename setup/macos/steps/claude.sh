# shellcheck shell=bash
# Steps: mcp-servers, claude-plugins.
#
# Registers MCP servers and plugins with Claude Code, leaving any you've
# already set up alone.

## mcp-servers

# mcp_add <name> <kind> <target> <helper>: registers one server. Returns 2
# when its program isn't installed yet.
mcp_add() {
    local name="$1" kind="$2" target="$3" helper="$4" json
    case "$kind" in
        http)
            if [ -n "$helper" ]; then
                json="$(printf '{"type":"http","url":"%s",' "$target"
                    printf '"headersHelper":"%s"}' "$helper")"
                claude mcp add-json --scope user "$name" "$json" \
                    >/dev/null 2>&1
            else
                claude mcp add --scope user --transport http \
                    "$name" "$target" >/dev/null 2>&1
            fi ;;
        stdio)
            eval "set -- $target"   # honors "quoted paths" from setup.conf
            # Wait for the program (an app or Xcode may not be installed).
            case "$1" in
                /*)    [ -x "$1" ] ;;
                xcrun) xcrun --find "$2" >/dev/null 2>&1 ;;
                *)     have "$1" ;;
            esac || return 2
            claude mcp add --scope user "$name" -- "$@" >/dev/null 2>&1 ;;
        *)
            warn "MCP_SERVERS: unknown kind '$kind' for $name"; return 1 ;;
    esac
}

# The package@version a stdio command runs through npx, or nothing.
npm_pin() {
    local w
    for w in $1; do
        case "$w" in ?*@[0-9]*) printf '%s' "$w"; return 0 ;; esac
    done
    return 1
}

# The arguments a registered server runs with, one per line. (plutil's
# json output escapes slashes, so each is read raw.)
mcp_args() {
    local f="$HOME/.claude.json" n i=0
    n="$(plutil -extract "mcpServers.$1.args" raw -o - "$f" 2>/dev/null)" \
        || return 0
    while [ "$i" -lt "$n" ]; do
        plutil -extract "mcpServers.$1.args.$i" raw -o - "$f"; echo
        i=$((i + 1))
    done
}

# mcp_registered <name>: true if Claude Code has a server by that name.
# It reads ~/.claude.json, which is quick; if that file isn't there (or
# Claude Code moves it), 'claude mcp get' answers instead.
mcp_registered() {
    local f="$HOME/.claude.json"
    if [ -r "$f" ]; then
        plutil -extract "mcpServers.$1" raw -o /dev/null "$f" >/dev/null 2>&1
    else
        claude mcp get "$1" >/dev/null 2>&1
    fi
}

step_mcp_servers() {
    local line name kind target helper rc pin args detail
    local added="" updated="" failed="" waiting="" signin="" again=""
    if ! have claude; then
        result mcp-servers Skipped "Claude Code isn't installed"; return 0
    fi
    while IFS= read -r line; do
        # name|kind|target[|helper]
        name="${line%%|*}"; line="${line#*|}"
        kind="${line%%|*}"; line="${line#*|}"
        target="${line%%|*}"; helper=""
        [ "$target" != "$line" ] && helper="${line#*|}"
        # Already registered: leave it (and any changes you made) alone,
        # unless it runs an older pin of the same package; then it's
        # registered again with the version setup.conf pins now.
        if mcp_registered "$name"; then
            # --all-reminders: its first-time to-dos are listed again.
            if [ "$ALL_REMINDERS" = yes ]; then
                again="$again $name"
                [ "$kind" = http ] && [ -z "$helper" ] \
                    && signin="$signin $name"
            fi
            pin="$(npm_pin "$target")" || continue
            args="$(mcp_args "$name")"
            grep -qxF -- "$pin" <<<"$args" && continue
            grep -qF -- "${pin%@*}@" <<<"$args" || continue
            claude mcp remove --scope user "$name" >/dev/null 2>&1 \
                || { failed="$failed $name"; continue; }
            if mcp_add "$name" "$kind" "$target" "$helper"; then
                updated="$updated $name"
            else
                failed="$failed $name"
            fi
            continue
        fi
        mcp_add "$name" "$kind" "$target" "$helper"; rc=$?
        case "$rc" in
            0) added="$added $name"
               # Plain http servers sign in with OAuth inside Claude Code.
               [ "$kind" = http ] && [ -z "$helper" ] \
                   && signin="$signin $name" ;;
            2) waiting="$waiting $name" ;;
            *) failed="$failed $name" ;;
        esac
    done <<EOF
$(list_items "$MCP_SERVERS")
EOF

    [ -n "$signin" ] && remind "MCP sign-in: in Claude Code, run /mcp and" \
        "sign in to:$signin"
    case " $added$again " in *" proxyman "*)
        remind "Proxyman: turn on Settings > MCP > Enable MCP Server" ;;
    esac
    case " $added$again " in *" chrome-devtools "*)
        remind "Chrome DevTools MCP: open chrome://inspect/#remote-debugging" \
            "in Chrome and turn on remote debugging" ;;
    esac
    [ -n "$waiting" ] && remind "MCP servers: these wait for their app or" \
        "tool:$waiting. Install it, then run: $SETUP_CMD --only mcp-servers"

    if [ -n "$failed" ]; then
        result mcp-servers FAILED "couldn't add:$failed"; return 1
    fi
    if [ -n "$added$updated" ]; then
        detail="${added:+; added:$added}${updated:+; updated:$updated}"
        detail="$detail${waiting:+; waiting:$waiting}"
        result mcp-servers Done "${detail#; }"
    elif [ -n "$waiting" ]; then
        result mcp-servers Skipped "all registered; waiting:$waiting"
    else
        result mcp-servers Already "all registered"
    fi
}

## claude-plugins

step_claude_plugins() {
    local installed line id src mk ref markets="" have_mk cur
    local added="" updated="" repinned="" failed=""
    if ! have claude; then
        result claude-plugins Skipped "Claude Code isn't installed"
        return 0
    fi
    installed="$(claude plugin list --json 2>/dev/null)"
    have jq && markets="$(claude plugin marketplace list --json 2>/dev/null)"
    while IFS= read -r line; do
        # plugin@marketplace|owner/repo#ref, or plugin@marketplace alone
        id="${line%%|*}"; src=""
        [ "$id" != "$line" ] && src="${line#*|}"
        # A marketplace pinned to another ref (or to none) is removed,
        # which also uninstalls its plugins, and added again below at
        # the ref setup.conf pins now.
        mk="${id#*@}"; ref=""
        case "$src" in *"#"*) ref="${src#*#}" ;; esac
        if [ -n "$ref" ] && [ -n "$markets" ]; then
            have_mk="$(jq -r --arg n "$mk" 'any(.[]; .name == $n)' \
                <<<"$markets")"
            cur="$(jq -r --arg n "$mk" \
                '.[] | select(.name == $n) | .ref // ""' <<<"$markets")"
            if [ "$have_mk" = true ] && [ "$cur" != "$ref" ]; then
                if ! claude plugin marketplace remove "$mk" \
                    >/dev/null 2>&1; then
                    failed="$failed $id"; continue
                fi
                repinned="$repinned $id"
                installed="$(claude plugin list --json 2>/dev/null)"
            fi
        fi
        case "$installed" in *"\"$id\""*) continue ;; esac
        # No -y: a plugin that wants to run its own install command fails
        # here and is listed below, so you can approve it yourself. That's
        # Skipped, not FAILED: rerunning setup can't approve it for you.
        if [ -n "$src" ]; then
            claude plugin install "${id%@*}" --marketplace "$src" \
                --scope user >/dev/null 2>&1
        else
            claude plugin install "$id" --scope user >/dev/null 2>&1
        fi || { failed="$failed $id"; continue; }
        case "$repinned " in
            *" $id "*) updated="$updated $id" ;;
            *) added="$added $id" ;;
        esac
    done <<EOF
$(list_items "$CLAUDE_PLUGINS")
EOF

    if [ -n "$failed" ]; then
        remind "Claude Code plugins: install these by hand with /plugin in" \
            "Claude Code:$failed"
        cur="${added:+installed:$added; }${updated:+updated:$updated; }"
        result claude-plugins Skipped "${cur}not installed:$failed"
        return 0
    fi
    if [ -n "$added$updated" ]; then
        cur="${added:+; installed:$added}${updated:+; updated:$updated}"
        result claude-plugins Done "${cur#; }"
    else
        result claude-plugins Already "all installed"
    fi
}
