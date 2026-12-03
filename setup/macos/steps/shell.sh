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
    # Atuin syncs history only once you're logged in (its session file).
    if have atuin && [ ! -f "$HOME/.local/share/atuin/session" ]; then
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
    local inc="$HOME/.config/git/macos.gitconfig" signers
    local name email key keys n changed="" k stale=""
    signers="$HOME/.config/git/allowed_signers"
    mkdir -p "$HOME/.config/git"
    # With no ~/.gitconfig, git config --global writes to the shared
    # ~/.config/git/config instead, which the next chezmoi apply would undo.
    touch "$HOME/.gitconfig"
    # Only sets keys that aren't set yet, so your own choices win.
    gset() {
        git config --global --get "$1" >/dev/null 2>&1 && return 0
        git config --global "$1" "$2" && changed="$changed $1"
    }

    name="$(git config --global user.name)"
    email="$(git config --global user.email)"
    [ -z "$name" ] \
        && name="$(ask 'Name for git commits:' "$(id -F 2>/dev/null)")"
    [ -z "$email" ] \
        && email="$(ask 'Email for git commits (GitHub noreply works):' '')"
    [ -n "$name" ] && gset user.name "$name"
    [ -n "$email" ] && gset user.email "$email"
    [ -z "$email" ] && remind "Set your git email:" \
        "git config --global user.email you@example.com"

    # Shared settings, aliases, and colors live in ~/.config/git/config
    # (chezmoi, same on Windows). Mac-only settings (editor, pager, delta,
    # and commit signing) go in macos.gitconfig, each only if you haven't
    # set it yourself.
    git config --get core.editor >/dev/null \
        || git config --file "$inc" core.editor hx
    if have delta && ! git config --get core.pager >/dev/null; then
        git config --file "$inc" core.pager delta
        git config --file "$inc" interactive.diffFilter "delta --color-only"
        git config --file "$inc" delta.navigate true
    fi
    # delta's syntax colors use bat's Norde theme (installed by chezmoi).
    git config --get delta.syntax-theme >/dev/null \
        || git config --file "$inc" delta.syntax-theme Norde

    # Settings in ~/.gitconfig override the shared file. Point out old ones
    # that the shared config or macos.gitconfig handle now. Windows checks
    # the same list.
    for k in commit.gpgsign core.editor core.pager core.sshCommand \
        credential.helper delta.navigate gpg.format gpg.program \
        gpg.ssh.allowedSignersFile gpg.ssh.program interactive.diffFilter \
        merge.conflictStyle pull.rebase tag.gpgsign user.signingkey; do
        git config --file "$HOME/.gitconfig" --get "$k" >/dev/null 2>&1 \
            && stale="$stale $k"
    done
    # shellcheck disable=SC2088  # message text, not a path
    [ -n "$stale" ] && remind "~/.gitconfig still sets:${stale}. The" \
        "shared ~/.config/git/config and macos.gitconfig handle these now;" \
        "delete those lines from ~/.gitconfig."

    # Mac-only settings go in their own file, so a ~/.gitconfig shared with
    # Windows doesn't point at 1Password's Mac paths. Git skips a missing
    # include.
    case "$(git config --global --get-all include.path 2>/dev/null)" in
        *macos.gitconfig*) ;;
        *)  # shellcheck disable=SC2088  # git expands ~ in include paths
            git config --global --add include.path \
                "~/.config/git/macos.gitconfig" && changed="$changed include"
            ;;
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
            n="$(ask 'Which one signs commits?' 1)"
            key="$(printf '%s\n' "$keys" | sed -n "${n}p")"
        fi
    fi
    if [ -z "$key" ] || [ ! -x "$OP_SIGN" ]; then
        result git Done \
            "identity${changed:+ (${changed# })}; signing NOT set up yet"
        remind "Commit signing: in 1Password, add an SSH key and turn on" \
            "Settings > Developer > Use the SSH agent, then run:" \
            "setup.sh --only git,ssh-1password"
        return 0
    fi
    key="$(printf '%s' "$key" | awk '{print $1" "$2}')"
    git config --file "$inc" user.signingkey "$key"
    git config --file "$inc" gpg.format ssh
    git config --file "$inc" gpg.ssh.program "$OP_SIGN"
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
    result git Done \
        "identity${changed:+ (${changed# })}; commits signed via 1Password"
}

## ssh-1password

step_ssh_1password() {
    local cfg="$HOME/.ssh/config" keys src url n agent
    mkdir -p "$HOME/.ssh" "$HOME/.1password"; chmod 700 "$HOME/.ssh"
    # A path without spaces, for tools that choke on "Group Containers".
    ln -sfn "$OP_SOCK" "$HOME/.1password/agent.sock"
    if grep -q '^[[:space:]]*IdentityAgent' "$cfg" 2>/dev/null; then
        info "Your SSH config already sets IdentityAgent; left alone."
    else
        touch "$cfg"; chmod 600 "$cfg"
        # $OP_SOCK written with ~, which ssh expands itself.
        agent="\"$(tilde "$OP_SOCK")\""
        ensure_block "$cfg" "1Password SSH agent" \
            "Host *"$'\n'"  IdentityAgent $agent" top
    fi

    keys="$(op_keys)"
    if [ -z "$keys" ]; then
        result ssh-1password Done \
            "agent configured; 1Password isn't offering keys yet"
        remind "Open 1Password, sign in, then Settings > Developer: turn on" \
            "'Use the SSH agent' and 'Integrate with 1Password CLI'"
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
                && info "dotfiles remote now uses SSH" ;;
    esac
    n="$(printf '%s\n' "$keys" | grep -c '^ssh-')"
    result ssh-1password Done "$n key(s) available from 1Password"
    if have gh && ! gh auth status >/dev/null 2>&1; then
        remind "GitHub: run 'gh auth login' (choose SSH, skip uploading a" \
            "key), then: gh ssh-key add ~/.ssh/id_1password.pub --type" \
            "authentication && gh ssh-key add ~/.ssh/id_1password.pub" \
            "--type signing"
    fi
}
