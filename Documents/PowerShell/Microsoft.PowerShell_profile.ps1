# PowerShell 7 profile (Windows).
#
# Mirrors config.fish: the same prompt, history search, and folder jumps,
# so either shell feels the same. Each tool is checked for first, so a
# fresh machine has a working shell before its tools are installed.
#
# Windows PowerShell 5.1 has its own profile, which this repo leaves alone.
# It still finds mise's tools, through the shims on PATH.

## Tools

# mise's hook puts each project's runtime versions on PATH.
if (Get-Command mise -ErrorAction SilentlyContinue) {
    (& mise activate pwsh) | Out-String | Invoke-Expression
}

## Modules

# Oh My Zsh-style git shortcuts: gst, gco, gp, and more.
Import-Module git-aliases -DisableNameChecking -ErrorAction SilentlyContinue
# gsudo extras: tab completion, and `gsudo !!` reruns the last command
# elevated.
Import-Module gsudoModule -ErrorAction SilentlyContinue
# fzf on ctrl+r (history) and ctrl+t (files).
if (Import-Module PSFzf -PassThru -ErrorAction SilentlyContinue) {
    Set-PsFzfOption -PSReadlineChordProvider 'Ctrl+t' `
        -PSReadlineChordReverseHistory 'Ctrl+r'
}
# File and folder icons in ls output (needs a Nerd Font). It's slow to
# load, so it loads once the first prompt is up and the shell is idle.
$null = Register-EngineEvent -SourceIdentifier PowerShell.OnIdle `
    -MaxTriggerCount 1 -Action {
        Import-Module Terminal-Icons -Global -ErrorAction SilentlyContinue
    }

## Aliases

# The same short names as fish's abbreviations.
Set-Alias -Name g -Value git -Force
if (Get-Command lazygit -ErrorAction SilentlyContinue) {
    Set-Alias -Name lg -Value lazygit -Force
}

## Prompt and navigation

# --print-full-init skips the second starship run that plain
# `starship init powershell` makes.
if (Get-Command starship -ErrorAction SilentlyContinue) {
    Invoke-Expression (& starship init powershell --print-full-init |
        Out-String)
}
# zoxide asks to be initialized last.
if (Get-Command zoxide -ErrorAction SilentlyContinue) {
    Invoke-Expression (& { (zoxide init powershell | Out-String) })
}
