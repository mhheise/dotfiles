# Helpers shared by setup.ps1, its steps, and its modes.
#
# Dot-sourced by setup.ps1, never run on its own. Defines functions only.
# Everything here must run on Windows PowerShell 5.1 as well as 7.

## Output and results

function Write-Step([string]$Message) {
    Write-Host ""
    Write-Host "==> $Message" -ForegroundColor Cyan
}

# Runs a native command through cmd and discards its output. Returns the
# exit code. In Windows PowerShell 5.1, stderr from tools like gsudo
# ("Info: ...") and reg.exe ("The operation completed successfully.")
# otherwise shows up as red NativeCommandError records, even when
# redirected.
function Invoke-Quiet([string]$CommandLine) {
    & cmd.exe /d /c "$CommandLine >nul 2>&1"
    return $LASTEXITCODE
}

# Add-Result <manager> <package> <Installed|Already|Skipped|FAILED|Manual>
#   [detail]
function Add-Result(
    [string]$Manager, [string]$Package, [string]$Status,
    [string]$Detail = ''
) {
    $Results.Add([pscustomobject]@{
        Manager = $Manager
        Package = $Package
        Status  = $Status
        Detail  = $Detail
    })
}

## Reminders

# The groups in "Still to do", each with the steps (and package sections)
# whose reminders it holds, in the order to work through them, as
# REMIND_ORDER in the Mac's lib/common.sh. Anything else goes under Other.
$ReminderGroups = [ordered]@{
    'Accounts and keys'  = @('ssh-1password', 'git')
    'Shell and terminal' = @('fish', 'mise')
    'Apps and files'     = @('scoop', 'winget', 'manual', 'dev-folders',
                             'fonts')
    'Developer tools'    = @('android', 'flutter', 'wsl', 'npcap',
                             'usbpcap')
    'Claude Code'        = @('mcp-servers', 'claude-plugins')
}

# Set-ReminderStep <step>: marks the reminders added since the last call
# as that step's, so Show-Reminders can group them. Called after each
# step and package section; the 21 places that add a reminder don't need
# to know.
function Set-ReminderStep([string]$Step) {
    while ($script:ReminderSteps.Count -lt $script:Reminders.Count) {
        $script:ReminderSteps.Add($Step)
    }
}

# The console's width, at most 100 (long lines are hard to read), or 80
# when it can't be read or seems too narrow.
function Get-ConsoleWidth {
    $w = 0
    try { $w = $Host.UI.RawUI.WindowSize.Width } catch { $w = 0 }
    if ($w -lt 40) { $w = 80 }
    if ($w -gt 100) { $w = 100 }
    return $w
}

# Format-Wrapped <text> <width> <first>: the text as lines no wider than
# the width. The first line starts with <first>, the rest with as many
# spaces, so they line up under its text. Words are never split, so a
# long command or URL stays copyable.
function Format-Wrapped([string]$Text, [int]$Width, [string]$First) {
    $pad = ' ' * $First.Length
    $lines = [System.Collections.Generic.List[string]]::new()
    $line = $First
    $start = $true
    foreach ($word in ($Text -split ' ' | Where-Object { $_ })) {
        if (-not $start -and $line.Length + 1 + $word.Length -gt $Width) {
            $lines.Add($line)
            $line = $pad
            $start = $true
        }
        if ($start) { $line += $word } else { $line += " $word" }
        $start = $false
    }
    $lines.Add($line)
    return $lines
}

# Show-Reminders: the "Still to do" list, grouped as $ReminderGroups says
# and numbered straight through. Each item's number is dimmed, and a
# short label before its first colon ("Atuin:") is brighter.
function Show-Reminders {
    $n = $script:Reminders.Count
    if ($n -eq 0) { return }
    Set-ReminderStep 'other'
    $width = Get-ConsoleWidth
    $listed = @($ReminderGroups.Values | ForEach-Object { $_ })
    $groups = [ordered]@{}
    foreach ($g in $ReminderGroups.Keys) { $groups[$g] = $ReminderGroups[$g] }
    $groups['Other'] = @($script:ReminderSteps |
        Where-Object { $listed -notcontains $_ } | Select-Object -Unique)

    Write-Step "Still to do ($n)"
    $num = 0
    foreach ($g in $groups.Keys) {
        # A step's reminders keep the order the steps ran in.
        $items = @(foreach ($step in $groups[$g]) {
            for ($i = 0; $i -lt $n; $i++) {
                if ($script:ReminderSteps[$i] -eq $step) {
                    $script:Reminders[$i]
                }
            }
        })
        if ($items.Count -eq 0) { continue }
        Write-Host ''
        Write-Host "  $g" -ForegroundColor Cyan
        foreach ($text in $items) {
            $num++
            $first = '    {0,2}. ' -f $num
            $lines = @(Format-Wrapped $text $width $first)
            Write-Host $first.TrimEnd() -ForegroundColor DarkGray -NoNewline
            $rest = $lines[0].Substring($first.Length)
            if ($rest -match '^([^:.]{1,30}:)(.*)$') {
                Write-Host " $($Matches[1])" -ForegroundColor White -NoNewline
                Write-Host $Matches[2]
            } else {
                Write-Host " $rest"
            }
            for ($k = 1; $k -lt $lines.Count; $k++) { Write-Host $lines[$k] }
        }
    }
}

function Test-Interactive {
    [Environment]::UserInteractive -and -not [Console]::IsInputRedirected
}

## Elevation

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $role = [Security.Principal.WindowsBuiltInRole]::Administrator
    ([Security.Principal.WindowsPrincipal]$id).IsInRole($role)
}

# Caches one gsudo credential for the rest of the run, so there's one UAC
# prompt. Installs gsudo first if it's missing.
function Enable-Elevation {
    if ($script:GsudoCached) { return $true }
    if (-not (Get-Command gsudo -ErrorAction SilentlyContinue)) {
        if (Get-Command scoop -ErrorAction SilentlyContinue) {
            Install-ScoopApp 'main/gsudo' | Out-Host
        }
    }
    if (-not (Get-Command gsudo -ErrorAction SilentlyContinue)) {
        return $false
    }
    # --pid: otherwise cmd.exe would be the process the cache is granted to.
    # --duration is how long it may sit unused: long enough for the longest
    # gap between admin steps (first-run installs), and if it lapses, the
    # next admin step just asks again. setup.ps1 ends it when it finishes.
    # Declining the UAC prompt makes this fail; the next admin step asks
    # again.
    $code = Invoke-Quiet "gsudo cache on --pid $PID --duration 0:30:00"
    if ($code -ne 0) { return $false }
    $script:GsudoCached = $true
    return $true
}

# Quotes a value (a path, say) for use inside a PowerShell command
# string: single quotes, with any ' inside doubled.
function ConvertTo-PSLiteral([string]$Text) {
    return "'" + ($Text -replace "'", "''") + "'"
}

# Runs a PowerShell command as admin. Returns $true on success. -Lenient
# doesn't treat non-terminating errors as failure (for third-party
# scripts).
function Invoke-Elevated([string]$Command, [switch]$Lenient) {
    if (-not (Enable-Elevation)) {
        Write-Warning ('Admin rights needed, but gsudo is not available ' +
            'or the UAC prompt was declined.')
        return $false
    }
    $wrapped = $Command
    if (-not $Lenient) {
        $wrapped = "`$ErrorActionPreference = 'Stop'; " +
            "try { $Command } catch { Write-Error `$_; exit 1 }"
    }
    $bytes = [Text.Encoding]::Unicode.GetBytes($wrapped)
    $encoded = [Convert]::ToBase64String($bytes)
    # Out-Host: the command's output must not become part of this
    # function's return value, or a failure that printed anything would
    # look like success.
    gsudo powershell.exe -NoProfile -ExecutionPolicy Bypass `
        -EncodedCommand $encoded | Out-Host
    return ($LASTEXITCODE -eq 0)
}

# Runs an installer as admin and waits for it, even a GUI one.
function Invoke-ElevatedInstaller([string]$Path, [string]$Arguments = '') {
    $argPart = ''
    if ($Arguments) {
        $argPart = " -ArgumentList $(ConvertTo-PSLiteral $Arguments)"
    }
    Invoke-Elevated ("`$p = Start-Process -FilePath " +
        "$(ConvertTo-PSLiteral $Path)$argPart -Wait -PassThru; " +
        "exit `$p.ExitCode")
}

## Registry

# Sets a DWORD under HKCU. Returns $true if the value changed.
function Set-UserRegValue([string]$Path, [string]$Name, [int]$Value) {
    if (-not (Test-Path $Path)) { New-Item -Path $Path -Force | Out-Null }
    $current = (Get-ItemProperty -Path $Path -Name $Name `
        -ErrorAction SilentlyContinue).$Name
    if ($current -eq $Value) { return $false }
    New-ItemProperty -Path $Path -Name $Name -Value $Value `
        -PropertyType DWord -Force | Out-Null
    return $true
}

# Sets a DWORD under HKLM and records the result for <step>. HKLM is
# readable without admin, so it only elevates when a change is needed.
# Returns $true if the value changed.
function Set-MachineRegValue(
    [string]$Step, [string]$Path, [string]$Name, [int]$Value
) {
    $current = (Get-ItemProperty -Path $Path -Name $Name `
        -ErrorAction SilentlyContinue).$Name
    if ($current -eq $Value) {
        Add-Result 'step' $Step 'Already' 'already set'
        return $false
    }
    $p = ConvertTo-PSLiteral $Path
    $cmd = "if (-not (Test-Path $p)) " +
        "{ New-Item -Path $p -Force | Out-Null }; " +
        "New-ItemProperty -Path $p -Name $(ConvertTo-PSLiteral $Name) " +
        "-Value $Value -PropertyType DWord -Force | Out-Null"
    if (Invoke-Elevated $cmd) {
        Add-Result 'step' $Step 'Installed'
        return $true
    }
    Add-Result 'step' $Step 'FAILED' "could not set $Path\$Name"
    return $false
}

## Environment

# Sets a persistent user environment variable, and in this session too.
# Returns $true if it changed.
function Set-UserEnv([string]$Name, [string]$Value) {
    $current = [Environment]::GetEnvironmentVariable($Name, 'User')
    Set-Item -Path "Env:$Name" -Value $Value
    if ($current -eq $Value) { return $false }
    [Environment]::SetEnvironmentVariable($Name, $Value, 'User')
    return $true
}

# Puts <entry> (which may contain %VARS%) first on the user PATH. Returns
# $true if it was added. Reads the raw registry value, so existing %VAR%
# entries aren't expanded when it's written back.
function Add-UserPathEntry([string]$Entry) {
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey(
        'Environment', $true)
    try {
        $raw = [string]$key.GetValue('Path', '',
            'DoNotExpandEnvironmentNames')
        $expanded = [Environment]::ExpandEnvironmentVariables($Entry)
        $parts = @($raw -split ';' | Where-Object { $_ })
        $present = $parts | Where-Object {
            $_ -eq $Entry -or
            [Environment]::ExpandEnvironmentVariables($_) -eq $expanded
        }
        if ($present) { return $false }
        $key.SetValue('Path', (@($Entry) + $parts) -join ';',
            [Microsoft.Win32.RegistryValueKind]::ExpandString)
    } finally {
        $key.Close()
    }
    # Setting any user variable broadcasts the change, so Explorer (and
    # terminals started from it) see the new PATH without signing out.
    [Environment]::SetEnvironmentVariable('SETUP_PS1_REFRESH', '1', 'User')
    [Environment]::SetEnvironmentVariable('SETUP_PS1_REFRESH', $null, 'User')
    $env:Path = "$expanded;$env:Path"
    return $true
}

## Files

# Writes text as UTF-8 without a BOM (fish and other Unix tools would read
# a BOM as part of line 1). Returns $true if the file changed.
function Set-FileText([string]$Path, [string]$Text) {
    $current = ''
    if (Test-Path -LiteralPath $Path) {
        $current = [IO.File]::ReadAllText($Path)
    }
    if ($current -eq $Text) { return $false }
    New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
    $utf8 = New-Object Text.UTF8Encoding $false
    [IO.File]::WriteAllText($Path, $Text, $utf8)
    return $true
}
