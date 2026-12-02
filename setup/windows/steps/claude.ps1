# Steps: mcp-servers, claude-plugins.
#
# Registers MCP servers and plugins with Claude Code, leaving any you've
# already set up alone. The same as the Mac's steps; the lists are in
# setup.psd1.

## Running claude

# Quotes one argument the way Windows programs split their command line:
# wrapped in quotes if needed, with inner quotes as \".
function ConvertTo-CmdArg([string]$Arg) {
    if ($Arg -and $Arg -notmatch '[\s"]') { return $Arg }
    return '"' + ($Arg -replace '"', '\"') + '"'
}

# Runs 'claude <args>' quietly through cmd, which keeps quotes inside
# arguments (such as JSON) intact in Windows PowerShell 5.1 too. Returns
# the exit code.
function Invoke-Claude([string[]]$Arguments) {
    $line = (@('claude') + @($Arguments | ForEach-Object {
        ConvertTo-CmdArg $_ })) -join ' '
    return (Invoke-Quiet $line)
}

# Splits a command into words, keeping "quoted paths" together.
function Split-CommandLine([string]$Line) {
    @([regex]::Matches($Line, '"[^"]*"|\S+') |
        ForEach-Object { $_.Value.Trim('"') })
}

## mcp-servers

# Registers one server from 'name|kind|target[|helper]'. Returns 0 when
# added, 2 when its program isn't installed yet, 1 on failure.
function Add-McpServer([string]$Name, [string]$Kind, [string]$Target,
        [string]$Helper) {
    switch ($Kind) {
        'http' {
            if ($Helper) {
                $json = '{"type":"http","url":"' + $Target +
                    '","headersHelper":"' + $Helper + '"}'
                $code = Invoke-Claude @('mcp', 'add-json', '--scope',
                    'user', $Name, $json)
            } else {
                $code = Invoke-Claude @('mcp', 'add', '--scope', 'user',
                    '--transport', 'http', $Name, $Target)
            }
        }
        'stdio' {
            $words = Split-CommandLine $Target
            $cmd = Get-Command $words[0] -ErrorAction SilentlyContinue |
                Select-Object -First 1
            # Wait for the program (an app may not be installed).
            if (-not $cmd) { return 2 }
            # Claude Code starts .cmd and .bat programs (npx) only
            # through cmd /c.
            if ($cmd.Source -match '\.(cmd|bat)$') {
                $words = @('cmd', '/c') + $words
            }
            $code = Invoke-Claude (@('mcp', 'add', '--scope', 'user',
                $Name, '--') + $words)
        }
        default {
            Write-Warning "McpServers: unknown kind '$Kind' for $Name"
            return 1
        }
    }
    if ($code -eq 0) { return 0 } else { return 1 }
}

function Register-McpServers([string]$Value) {
    if (-not (Get-Command claude -ErrorAction SilentlyContinue)) {
        Add-Result 'setting' 'mcp-servers' 'Skipped' `
            "Claude Code isn't installed"
        return
    }
    $added = @(); $updated = @(); $failed = @(); $waiting = @()
    $signin = @()
    # What's registered, to spot npx servers on an older pinned version.
    $registered = $null
    $json = Join-Path $env:USERPROFILE '.claude.json'
    if (Test-Path -LiteralPath $json) {
        $registered = (Get-Content -LiteralPath $json -Raw |
            ConvertFrom-Json).mcpServers
    }
    foreach ($line in @($script:SetupConfig.McpServers)) {
        $parts = "$line" -split '\|', 4
        if ($parts.Count -lt 3) { continue }
        $name, $kind, $target = $parts[0..2]
        $helper = if ($parts.Count -gt 3) { $parts[3] } else { '' }
        # Already registered: leave it (and any changes you made) alone,
        # unless it runs an older pin of the same package; then it's
        # registered again with the version setup.psd1 pins now.
        if ((Invoke-Claude @('mcp', 'get', $name)) -eq 0) {
            $pin = @(Split-CommandLine $target |
                Where-Object { $_ -match '^.+@\d' }) | Select-Object -First 1
            if (-not $pin -or -not $registered) { continue }
            $regArgs = @($registered.$name.args)
            $base = $pin -replace '@[^@]*$', ''
            if (($regArgs -contains $pin) -or
                -not ($regArgs | Where-Object { $_ -like "$base@*" })) {
                continue
            }
            if ((Invoke-Claude @('mcp', 'remove', '--scope', 'user',
                    $name)) -ne 0) {
                $failed += $name; continue
            }
            if ((Add-McpServer $name $kind $target $helper) -eq 0) {
                $updated += $name
            } else {
                $failed += $name
            }
            continue
        }
        switch (Add-McpServer $name $kind $target $helper) {
            0 {
                $added += $name
                # Plain http servers sign in with OAuth inside Claude Code.
                if ($kind -eq 'http' -and -not $helper) { $signin += $name }
            }
            2 { $waiting += $name }
            default { $failed += $name }
        }
    }

    if ($signin) {
        $script:Reminders.Add('MCP sign-in: in Claude Code, run /mcp and ' +
            "sign in to: $($signin -join ' ')")
    }
    if ($added -contains 'chrome-devtools') {
        $script:Reminders.Add('Chrome DevTools MCP: open ' +
            'chrome://inspect/#remote-debugging in Chrome and turn on ' +
            'remote debugging.')
    }
    if ($waiting) {
        $script:Reminders.Add('MCP servers waiting for their app or tool: ' +
            "$($waiting -join ' '). Install it, then run setup.ps1 again.")
    }

    $wait = if ($waiting) { " (waiting: $($waiting -join ' '))" } else { '' }
    if ($failed) {
        Add-Result 'setting' 'mcp-servers' 'FAILED' `
            "couldn't add: $($failed -join ' ')"
    } elseif ($added -or $updated) {
        $parts = @()
        if ($added) { $parts += "added: $($added -join ' ')" }
        if ($updated) { $parts += "updated: $($updated -join ' ')" }
        Add-Result 'setting' 'mcp-servers' 'Installed' `
            "$($parts -join '; ')$wait"
    } elseif ($waiting) {
        Add-Result 'setting' 'mcp-servers' 'Skipped' "all registered$wait"
    } else {
        Add-Result 'setting' 'mcp-servers' 'Already' 'all registered'
    }
}

## claude-plugins

function Install-ClaudePlugins([string]$Value) {
    if (-not (Get-Command claude -ErrorAction SilentlyContinue)) {
        Add-Result 'setting' 'claude-plugins' 'Skipped' `
            "Claude Code isn't installed"
        return
    }
    $installed = (& cmd.exe /d /c 'claude plugin list --json 2>nul' |
        Out-String)
    $added = @(); $failed = @()
    foreach ($line in @($script:SetupConfig.ClaudePlugins)) {
        # plugin@marketplace|owner/repo, or plugin@marketplace on its own
        $id, $src = "$line" -split '\|', 2
        if (-not $id) { continue }
        if ($installed -match [regex]::Escape("`"$id`"")) { continue }
        # No -y: a plugin that wants to run its own install command fails
        # here and is listed below, so you can approve it yourself. That's
        # Skipped, not FAILED: rerunning setup can't approve it for you.
        if ($src) {
            $code = Invoke-Claude @('plugin', 'install',
                ($id -replace '@[^@]*$', ''), '--marketplace', $src,
                '--scope', 'user')
        } else {
            $code = Invoke-Claude @('plugin', 'install', $id, '--scope',
                'user')
        }
        if ($code -eq 0) { $added += $id } else { $failed += $id }
    }

    if ($failed) {
        $script:Reminders.Add('Claude Code plugins to install by hand (run ' +
            "/plugin in Claude Code): $($failed -join ' ')")
        $note = if ($added) { "installed: $($added -join ' '); " } else {
            '' }
        Add-Result 'setting' 'claude-plugins' 'Skipped' `
            "${note}not installed: $($failed -join ' ')"
    } elseif ($added) {
        Add-Result 'setting' 'claude-plugins' 'Installed' `
            "installed: $($added -join ' ')"
    } else {
        Add-Result 'setting' 'claude-plugins' 'Already' 'all installed'
    }
}
