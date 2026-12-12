# shellcheck shell=bash
# Steps: fish, git, ssh-1password.
#
# The login shell, git identity and signing, and SSH through 1Password.

## fish

step_fish() {
    local fish plugins="" plugin_file="$HOME/.config/fish/fish_plugins"
    local marker="$STATE_DIR/fish_plugins.sha256" sum
    fish="$(command -v fish)"
    if [ -z "$fish" ]; then
        result fish FAILED "fish isn't installed (brew-bundle step)"; return 1
    fi
    if ! grep -qx "$fish" /etc/shells; then
        need_sudo && printf '%s\n' "$fish" | sudo tee -a /etc/shells >/dev/null
    fi
    # Plugins are listed in fish_plugins (managed by chezmoi). fisher
    # downloads them all again on every update, so it runs only when the
    # list has changed since the last time it worked; --update updates
    # them regardless.
    if have_fisher && [ -f "$plugin_file" ]; then
        sum="$(shasum -a 256 "$plugin_file" | cut -d' ' -f1)"
        if [ "$(cat "$marker" 2>/dev/null)" = "$sum" ]; then
            plugins="; fish plugins up to date"
        elif "$fish" -c 'fisher update' >/dev/null 2>&1; then
            mkdir -p "$STATE_DIR"; printf '%s\n' "$sum" >"$marker"
            plugins="; $(grep -cv '^#' "$plugin_file") fish plugins updated"
        fi
    fi
    # Atuin syncs history only once you're logged in. 'atuin status'
    # fails until then; it asks the sync server, so it also fails offline.
    if have atuin && ! atuin status >/dev/null 2>&1; then
        remind "Atuin: run 'atuin login -u <username>' with the key saved" \
            "in your password manager, then 'atuin sync'"
    fi
    if [ "$(dscl . -read "/Users/$USER" UserShell 2>/dev/null \
        | awk '{print $2}')" = "$fish" ]; then
        result fish Already "login shell is $fish$plugins"; return 0
    fi
    if need_sudo && sudo chsh -s "$fish" "$USER" >/dev/null 2>&1; then
        result fish Done \
            "login shell is now fish (new terminal windows)$plugins"
        return 0
    fi
    result fish FAILED "chsh failed; run: chsh -s $fish"; return 1
}

## git

# Public keys the 1Password agent offers (one per line), or nothing.
op_keys() {
    [ -S "$OP_SOCK" ] \
        && SSH_AUTH_SOCK="$OP_SOCK" ssh-add -L 2>/dev/null | grep '^ssh-'
}

step_git() {
    local inc="$HOME/.config/git/local.gitconfig" signers
    local name email key keys n changed="" k stale="" before status
    signers="$HOME/.config/git/allowed_signers"
    mkdir -p "$HOME/.config/git"
    # With no ~/.gitconfig, git config --global writes to the shared
    # ~/.config/git/config instead, which the next chezmoi apply would undo.
    touch "$HOME/.gitconfig"
    # Already, unless a file this step writes ends up different.
    before="$(files_sum "$HOME/.gitconfig" "$inc" "$signers")"
    # Only sets keys that aren't set yet, so your own choices win.
    gset() {
        git config --global --get "$1" >/dev/null 2>&1 && return 0
        git config --global "$1" "$2" && changed="$changed $1"
    }

    name="$(git config --global user.name)"
    email="$(git config --global user.email)"
    if [ -z "$name" ]; then
        ask 'Name for git commits:' "$(id -F 2>/dev/null)"; name="$ANSWER"
    fi
    if [ -z "$email" ]; then
        ask 'Email for git commits (GitHub noreply works):' ''
        email="$ANSWER"
    fi
    [ -n "$name" ] && gset user.name "$name"
    [ -n "$email" ] && gset user.email "$email"
    [ -z "$email" ] && remind "Set your git email:" \
        "git config --global user.email you@example.com"

    # chezmoi installs the shared ~/.config/git/config and macos.gitconfig
    # (editor, pager, and signing program). This step adds what depends on
    # the machine: the signing key, in local.gitconfig.

    # Settings in ~/.gitconfig override the shared files. Point out old
    # ones that chezmoi's files or local.gitconfig handle now. Windows
    # checks the same list.
    for k in commit.gpgsign core.editor core.pager core.sshCommand \
        credential.helper delta.navigate gpg.format gpg.program \
        gpg.ssh.allowedSignersFile gpg.ssh.program interactive.diffFilter \
        merge.conflictStyle pull.rebase tag.gpgsign user.signingkey; do
        git config --file "$HOME/.gitconfig" --get "$k" >/dev/null 2>&1 \
            && stale="$stale $k"
    done
    # shellcheck disable=SC2088  # message text, not a path
    [ -n "$stale" ] && remind "Git: ~/.gitconfig still sets:${stale}. The" \
        "files in ~/.config/git handle these now;" \
        "delete those lines from ~/.gitconfig."

    # Setup used to add an include for macos.gitconfig to ~/.gitconfig.
    # The shared config includes it now, before ~/.gitconfig, so your own
    # settings there win.
    case "$(git config --global --get-all include.path 2>/dev/null)" in
        *macos.gitconfig*)
            git config --global --unset-all include.path 'macos\.gitconfig' \
                && changed="$changed include" ;;
    esac

    # Commit signing with an SSH key stored in 1Password.
    key="$(git config --file "$inc" user.signingkey)"
    if [ -z "$key" ]; then
        keys="$(op_keys)"; n="$(printf '%s' "$keys" | grep -c '^ssh-')"
        if [ "$n" = "1" ]; then
            key="$keys"
        elif [ "$n" -gt 1 ]; then
            info "1Password offers $n SSH keys:"
            printf '%s\n' "$keys" | awk '{print "      " NR ") " $NF}'
            ask 'Which one signs commits?' 1; n="$ANSWER"
            key="$(printf '%s\n' "$keys" | sed -n "${n}p")"
        fi
    fi
    status=Done
    [ "$(files_sum "$HOME/.gitconfig" "$inc" "$signers")" = "$before" ] \
        && status=Already
    if [ -z "$key" ] || [ ! -x "$OP_SIGN" ]; then
        result git "$status" \
            "identity${changed:+ (${changed# })}; signing NOT set up yet"
        remind "Commit signing: in 1Password, add an SSH key and turn on" \
            "Settings > Developer > Use the SSH agent, then run:" \
            "$SETUP_CMD --only git,ssh-1password"
        return 0
    fi
    key="$(printf '%s' "$key" | awk '{print $1" "$2}')"
    git config --file "$inc" user.signingkey "$key"
    git config --file "$inc" commit.gpgsign true
    git config --file "$inc" tag.gpgsign true
    # Lets 'git log --show-signature' verify your own commits locally.
    email="$(git config --global user.email)"
    if [ -n "$email" ]; then
        printf '%s %s\n' "$email" "$key" >"$signers"
        # shellcheck disable=SC2088  # git expands ~ itself
        git config --file "$inc" gpg.ssh.allowedSignersFile \
            "~/.config/git/allowed_signers"
    fi
    status=Done
    [ "$(files_sum "$HOME/.gitconfig" "$inc" "$signers")" = "$before" ] \
        && status=Already
    result git "$status" \
        "identity${changed:+ (${changed# })}; commits signed via 1Password"
}

## ssh-1password

step_ssh_1password() {
    local cfg="$HOME/.ssh/config" keys src url n agent status=Already
    local notes=""
    # chezmoi links ~/.1password/agent.sock to the agent's socket.
    mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
    if grep -q '^[[:space:]]*IdentityAgent' "$cfg" 2>/dev/null; then
        notes="; ~/.ssh/config already sets IdentityAgent (left alone)"
    else
        touch "$cfg"; chmod 600 "$cfg"
        # $OP_SOCK written with ~, which ssh expands itself.
        agent="\"$(tilde "$OP_SOCK")\""
        ensure_block "$cfg" "1Password SSH agent" \
            "Host *"$'\n'"  IdentityAgent $agent" top
        status=Done; notes="; agent added to ~/.ssh/config"
    fi

    keys="$(op_keys)"
    if [ -z "$keys" ]; then
        result ssh-1password Done \
            "agent configured; 1Password isn't offering keys yet"
        remind "1Password: open it, sign in, then Settings > Developer:" \
            "turn on 'Use the SSH agent' and 'Integrate with 1Password" \
            "CLI'. In the SSH agent's Advanced options, set 'Ask approval" \
            "for each new' to 'application', so one approval covers all" \
            "of an app's terminals."
        return 0
    fi
    # Public keys only. Handy for 'gh ssh-key add' and IdentityFile lines.
    printf '%s\n' "$keys" | head -1 >"$HOME/.ssh/id_1password.pub"

    # The dotfiles repo was cloned over HTTPS before 1Password was ready.
    src="$(chezmoi source-path 2>/dev/null)"
    url="$(git -C "$src" remote get-url origin 2>/dev/null)"
    case "$url" in
        https://github.com/*)
            git -C "$src" remote set-url origin \
                "git@github.com:${url#https://github.com/}" \
                && status=Done && notes="$notes; dotfiles remote now SSH" ;;
    esac
    n="$(printf '%s\n' "$keys" | grep -c '^ssh-')"
    result ssh-1password "$status" \
        "$n key(s) available from 1Password$notes"
    if have gh && ! gh auth status >/dev/null 2>&1; then
        # The two admin scopes let gh add the authentication and signing
        # keys; without them, gh ssh-key add fails until gh auth refresh.
        remind "GitHub: run 'gh auth login -p ssh --skip-ssh-key -s" \
            "admin:public_key,admin:ssh_signing_key', then:" \
            "gh ssh-key add ~/.ssh/id_1password.pub --type authentication" \
            "&& gh ssh-key add ~/.ssh/id_1password.pub --type signing"
    fi
}
