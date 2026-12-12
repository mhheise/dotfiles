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
# the exit code. cmd would act on & | < > ^ % ! in a value (quotes don't
# reliably protect them, since \" doesn't escape a quote for cmd), so a
# value with one is refused instead of run.
function Invoke-Claude([string[]]$Arguments) {
    $bad = @($Arguments | Where-Object { $_ -match '[&|<>^%!]' })
    if ($bad) {
        Write-Warning "Not passing to cmd (special characters): $bad"
        return 1
    }
    $line = (@('claude') + @($Arguments | ForEach-Object {
        ConvertTo-CmdArg $_ })) -join ' '
    return (Invoke-Quiet $line)
}

# The text 'claude <args>' prints, with errors dropped.
function Get-ClaudeOutput([string]$Arguments) {
    return (& cmd.exe /d /c "claude $Arguments 2>nul" | Out-String)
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

function Register-McpServers {
    if (-not (Get-Command claude -ErrorAction SilentlyContinue)) {
        Add-Result 'step' 'mcp-servers' 'Skipped' `
            "Claude Code isn't installed"
        return
    }
    $added = @(); $updated = @(); $failed = @(); $waiting = @()
    $signin = @(); $again = @()
    # What's registered, read from ~\.claude.json as the Mac does, so
    # checking a server doesn't start Claude Code. If the file can't be
    # read, 'claude mcp get' answers instead.
    $registered = $null; $readJson = $false
    $json = Join-Path $env:USERPROFILE '.claude.json'
    try {
        $registered = (Get-Content -LiteralPath $json -Raw -ErrorAction Stop |
            ConvertFrom-Json -ErrorAction Stop).mcpServers
        $readJson = $true
    } catch {}
    foreach ($line in @($script:SetupConfig.McpServers)) {
        $parts = "$line" -split '\|', 4
        if ($parts.Count -lt 3) { continue }
        $name, $kind, $target = $parts[0..2]
        $helper = if ($parts.Count -gt 3) { $parts[3] } else { '' }
        # Already registered: leave it (and any changes you made) alone,
        # unless it runs an older pin of the same package; then it's
        # registered again with the version setup.psd1 pins now.
        $isRegistered = if ($readJson) {
            $null -ne $registered -and
                $null -ne $registered.PSObject.Properties[$name]
        } else {
            (Invoke-Claude @('mcp', 'get', $name)) -eq 0
        }
        if ($isRegistered) {
            # -AllReminders: its first-time to-dos are listed again.
            if ($AllReminders) {
                $again += $name
                if ($kind -eq 'http' -and -not $helper) { $signin += $name }
            }
            $pin =@(Split-CommandLine $target |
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
    if (($added + $again) -contains 'chrome-devtools') {
        $script:Reminders.Add('Chrome DevTools MCP: open ' +
            'chrome://inspect/#remote-debugging in Chrome and turn on ' +
            'remote debugging.')
    }
    if ($waiting) {
        $script:Reminders.Add('MCP servers: these wait for their app or ' +
            "tool: $($waiting -join ' '). Install it, then run: " +
            "$script:SetupCmd -Only mcp-servers")
    }

    $wait = if ($waiting) { " (waiting: $($waiting -join ' '))" } else { '' }
    if ($failed) {
        Add-Result 'step' 'mcp-servers' 'FAILED' `
            "couldn't add: $($failed -join ' ')"
    } elseif ($added -or $updated) {
        $parts = @()
        if ($added) { $parts += "added: $($added -join ' ')" }
        if ($updated) { $parts += "updated: $($updated -join ' ')" }
        Add-Result 'step' 'mcp-servers' 'Installed' `
            "$($parts -join '; ')$wait"
    } elseif ($waiting) {
        Add-Result 'step' 'mcp-servers' 'Skipped' "all registered$wait"
    } else {
        Add-Result 'step' 'mcp-servers' 'Already' 'all registered'
    }
}

## claude-plugins

function Install-ClaudePlugins {
    if (-not (Get-Command claude -ErrorAction SilentlyContinue)) {
        Add-Result 'step' 'claude-plugins' 'Skipped' `
            "Claude Code isn't installed"
        return
    }
    $installed = Get-ClaudeOutput 'plugin list --json'
    $markets = @(Get-ClaudeOutput 'plugin marketplace list --json' |
        ConvertFrom-Json)
    $added = @(); $updated = @(); $failed = @()
    foreach ($line in @($script:SetupConfig.ClaudePlugins)) {
        # plugin@marketplace|owner/repo#ref, or plugin@marketplace alone
        $id, $src = "$line" -split '\|', 2
        if (-not $id) { continue }
        # A marketplace pinned to another ref (or to none) is removed,
        # which also uninstalls its plugins, and added again below at
        # the ref setup.psd1 pins now.
        $repinned = $false
        if ($src -match '#(.+)$') {
            $ref = $Matches[1]
            $name = $id -replace '^[^@]*@', ''
            $mk = $markets | Where-Object { $_.name -eq $name }
            if ($mk -and "$($mk.ref)" -ne $ref) {
                if ((Invoke-Claude @('plugin', 'marketplace', 'remove',
                        $mk.name)) -ne 0) {
                    $failed += $id; continue
                }
                $repinned = $true
                $installed = Get-ClaudeOutput 'plugin list --json'
            }
        }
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
        if ($code -ne 0) { $failed += $id }
        elseif ($repinned) { $updated += $id }
        else { $added += $id }
    }

    if ($failed) {
        $script:Reminders.Add('Claude Code plugins: install these by ' +
            "hand with /plugin in Claude Code: $($failed -join ' ')")
        $parts = @()
        if ($added) { $parts += "installed: $($added -join ' ')" }
        if ($updated) { $parts += "updated: $($updated -join ' ')" }
        $parts += "not installed: $($failed -join ' ')"
        Add-Result 'step' 'claude-plugins' 'Skipped' ($parts -join '; ')
    } elseif ($added -or $updated) {
        $parts = @()
        if ($added) { $parts += "installed: $($added -join ' ')" }
        if ($updated) { $parts += "updated: $($updated -join ' ')" }
        Add-Result 'step' 'claude-plugins' 'Installed' ($parts -join '; ')
    } else {
        Add-Result 'step' 'claude-plugins' 'Already' 'all installed'
    }
}
