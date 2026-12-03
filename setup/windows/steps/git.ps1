# Steps: ssh-1password, git.
#
# SSH through 1Password's agent, and git's Windows settings, identity, and
# commit signing. Shared git settings live in ~/.config/git/config
# (chezmoi, same on the Mac); this only writes what's Windows-specific, to
# ~/.config/git/windows.gitconfig, and only what you haven't set yourself.

## 1Password

# The public keys 1Password's agent offers, one per line, or nothing.
# Windows' own OpenSSH talks to the agent; Git's bundled ssh can't.
function Get-OpKeys {
    $sshAdd = Join-Path $env:SystemRoot 'System32\OpenSSH\ssh-add.exe'
    if (-not (Test-Path -LiteralPath $sshAdd)) { return @() }
    @(& $sshAdd -L 2>$null | Where-Object { $_ -like 'ssh-*' })
}

# The ssh-1password step.
function Set-Ssh1Password {
    $done = @()

    # 1Password's agent answers on the pipe Windows' own ssh-agent service
    # uses, so that service has to stay off.
    $svc = Get-Service -Name ssh-agent -ErrorAction SilentlyContinue
    $agentOn = $svc -and ("$($svc.StartType)" -ne 'Disabled' -or
        "$($svc.Status)" -eq 'Running')
    if ($agentOn) {
        $cmd = 'Stop-Service -Name ssh-agent -Force; ' +
            'Set-Service -Name ssh-agent -StartupType Disabled'
        if (-not (Invoke-Elevated $cmd)) {
            Add-Result 'step' 'ssh-1password' 'FAILED' `
                "couldn't turn off Windows' ssh-agent service"
            return
        }
        $done += "Windows' ssh-agent turned off"
    }

    $keys = @(Get-OpKeys)
    if (-not $keys) {
        $status = 'Skipped'
        if ($done) { $status = 'Installed' }
        Add-Result 'step' 'ssh-1password' $status `
            "1Password isn't offering keys yet"
        $script:Reminders.Add('Open 1Password, sign in, then Settings > ' +
            "Developer: turn on 'Use the SSH agent' and 'Integrate with " +
            "1Password CLI'. Then run: setup.ps1 (it skips what's done).")
        return
    }

    # The public key, handy for 'gh ssh-key add'.
    $pub = Join-Path $env:USERPROFILE '.ssh\id_1password.pub'
    if (Set-FileText $pub ($keys[0] + "`n")) { $done += 'id_1password.pub' }

    # The dotfiles repo was cloned over HTTPS before 1Password was ready.
    if (Get-Command chezmoi -ErrorAction SilentlyContinue) {
        $src = chezmoi source-path 2>$null
        $url = ''
        if ($src) { $url = git -C $src remote get-url origin 2>$null }
        if ($url -match '^https://github\.com/(.+)$') {
            git -C $src remote set-url origin "git@github.com:$($Matches[1])"
            $done += 'dotfiles remote uses SSH'
        }
    }

    $detail = "$($keys.Count) key(s) from 1Password"
    if ($done) {
        Add-Result 'step' 'ssh-1password' 'Installed' `
            "$detail; $($done -join ', ')"
    } else {
        Add-Result 'step' 'ssh-1password' 'Already' $detail
    }

    if (Get-Command gh -ErrorAction SilentlyContinue) {
        gh auth status *> $null
        if ($LASTEXITCODE -ne 0) {
            $script:Reminders.Add("GitHub: run 'gh auth login' (choose " +
                "SSH, skip uploading a key), then: gh ssh-key add " +
                "~/.ssh/id_1password.pub --type authentication; gh " +
                "ssh-key add ~/.ssh/id_1password.pub --type signing")
        }
    }
}

## git

# Writes <key> to <file> unless git already has a value for it anywhere,
# so your own choices win. Returns $true if it wrote one.
function Set-GitDefault([string]$File, [string]$Key, [string]$Value) {
    git config --get $Key *> $null
    if ($LASTEXITCODE -eq 0) { return $false }
    git config --file $File $Key $Value
    return $true
}

# The git step.
function Set-GitConfig {
    if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
        Add-Result 'step' 'git' 'FAILED' 'git is not installed'
        return
    }
    $dir = Join-Path $env:USERPROFILE '.config\git'
    $inc = Join-Path $dir 'windows.gitconfig'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    # With no ~/.gitconfig, git config --global writes to the shared
    # ~/.config/git/config instead, which the next chezmoi apply would undo.
    $gitconfig = Join-Path $env:USERPROFILE '.gitconfig'
    if (-not (Test-Path -LiteralPath $gitconfig)) {
        New-Item -ItemType File -Path $gitconfig | Out-Null
    }
    $changed = @()

    # Identity, in ~/.gitconfig.
    foreach ($key in 'user.name', 'user.email') {
        git config --global --get $key *> $null
        if ($LASTEXITCODE -eq 0) { continue }
        if (Test-Interactive) {
            $answer = Read-Host "    git $key (blank to skip)"
            if ($answer) { git config --global $key $answer; $changed += $key }
        } else {
            $script:Reminders.Add(
                "Set your git identity: git config --global $key ""...""")
        }
    }

    # Mac-only and Windows-only settings live in their own files, so a
    # ~/.gitconfig shared between them never points at the other's paths.
    # Git skips an include whose file is missing.
    $includes = @(git config --global --get-all include.path 2>$null)
    if (-not ($includes -match 'windows\.gitconfig')) {
        git config --global --add include.path `
            '~/.config/git/windows.gitconfig'
        $changed += 'include'
    }

    $windowsKeys = [ordered]@{
        # Scoop's portable Git bundles Git Credential Manager but doesn't
        # turn it on.
        'credential.helper' = 'manager'
        'core.longpaths'    = 'true'
        # Windows' OpenSSH, which reaches 1Password's agent.
        'core.sshCommand'   = 'C:/Windows/System32/OpenSSH/ssh.exe'
    }
    # Real symlinks in checkouts work without admin once Developer Mode is on.
    if (@($script:SetupConfig.Steps) -contains 'developer-mode') {
        $windowsKeys['core.symlinks'] = 'true'
    }
    foreach ($k in $windowsKeys.Keys) {
        if (Set-GitDefault $inc $k $windowsKeys[$k]) { $changed += $k }
    }
    git config --get core.pager *> $null
    if ($LASTEXITCODE -ne 0 -and
        (Get-Command delta -ErrorAction SilentlyContinue)) {
        git config --file $inc core.pager delta
        git config --file $inc interactive.diffFilter 'delta --color-only'
        git config --file $inc delta.navigate true
        $changed += 'delta'
    }
    # delta's syntax colors use bat's Norde theme (installed by chezmoi).
    if (Set-GitDefault $inc 'delta.syntax-theme' 'Norde') {
        $changed += 'delta.syntax-theme'
    }

    # Settings in ~/.gitconfig override the shared file. Point out old
    # ones that the shared config or windows.gitconfig handle now. The
    # Mac checks the same list.
    $stale = @()
    foreach ($k in 'commit.gpgsign', 'core.editor', 'core.pager',
        'core.sshCommand', 'credential.helper', 'delta.navigate',
        'gpg.format', 'gpg.program', 'gpg.ssh.allowedSignersFile',
        'gpg.ssh.program', 'interactive.diffFilter', 'merge.conflictStyle',
        'pull.rebase', 'tag.gpgsign', 'user.signingkey') {
        git config --file $gitconfig --get $k *> $null
        if ($LASTEXITCODE -eq 0) { $stale += $k }
    }
    if ($stale) {
        $script:Reminders.Add('~/.gitconfig still sets: ' +
            "$($stale -join ', ')." +
            ' The shared ~/.config/git/config and windows.gitconfig handle' +
            ' these now; delete those lines from ~/.gitconfig.')
    }

    # Commit signing with an SSH key stored in 1Password.
    $opSign = Join-Path $env:LOCALAPPDATA '1Password\app\8\op-ssh-sign.exe'
    $key = git config --file $inc user.signingkey 2>$null
    if (-not $key) {
        $keys = @(Get-OpKeys)
        if ($keys.Count -eq 1) {
            $key = $keys[0]
        } elseif ($keys.Count -gt 1) {
            Write-Host "    1Password offers $($keys.Count) SSH keys:"
            for ($i = 0; $i -lt $keys.Count; $i++) {
                $comment = ($keys[$i] -split ' ')[-1]
                Write-Host ("      {0}) {1}" -f ($i + 1), $comment)
            }
            $pick = 1
            if (Test-Interactive) {
                $answer = Read-Host '    Which one signs commits? [1]'
                if ($answer -match '^\d+$') { $pick = [int]$answer }
            }
            if ($pick -ge 1 -and $pick -le $keys.Count) {
                $key = $keys[$pick - 1]
            }
        }
    }
    $signing = 'signing NOT set up yet'
    if ($key -and (Test-Path -LiteralPath $opSign)) {
        $signing = 'commits signed via 1Password'
        $key = (($key -split ' ') | Select-Object -First 2) -join ' '
        $signKeys = [ordered]@{
            'user.signingkey' = $key
            'gpg.format'      = 'ssh'
            'gpg.ssh.program' = ($opSign -replace '\\', '/')
            'commit.gpgsign'  = 'true'
            'tag.gpgsign'     = 'true'
        }
        foreach ($k in $signKeys.Keys) {
            $now = git config --file $inc --get $k 2>$null
            if ($now -ne $signKeys[$k]) {
                git config --file $inc $k $signKeys[$k]
                $changed += $k
            }
        }
        # Lets 'git log --show-signature' check your own commits locally.
        $email = git config --global --get user.email 2>$null
        if ($email) {
            $signers = Join-Path $dir 'allowed_signers'
            if (Set-FileText $signers "$email $key`n") {
                $changed += 'allowed_signers'
            }
            git config --file $inc gpg.ssh.allowedSignersFile `
                '~/.config/git/allowed_signers'
        }
    } else {
        $script:Reminders.Add('Commit signing: in 1Password, add an SSH ' +
            'key and turn on Settings > Developer > Use the SSH agent, then' +
            ' run: setup.ps1 -Only git')
    }

    # Claude Code needs Git Bash and may not find Scoop's copy on its own.
    $gitBash = Join-Path (Get-AppDir 'main/git') 'bin\bash.exe'
    if ((Test-ScoopApp 'main/claude-code') -and
        (Test-Path -LiteralPath $gitBash)) {
        if (Set-UserEnv 'CLAUDE_CODE_GIT_BASH_PATH' $gitBash) {
            $changed += 'CLAUDE_CODE_GIT_BASH_PATH'
        }
    }

    if ($changed) {
        Add-Result 'step' 'git' 'Installed' `
            "$($changed -join ', '); $signing"
    } else {
        Add-Result 'step' 'git' 'Already' "already configured; $signing"
    }
}
