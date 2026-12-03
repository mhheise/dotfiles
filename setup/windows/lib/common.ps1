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
        Add-Result 'setting' $Step 'Already' 'already set'
        return $false
    }
    $p = ConvertTo-PSLiteral $Path
    $cmd = "if (-not (Test-Path $p)) " +
        "{ New-Item -Path $p -Force | Out-Null }; " +
        "New-ItemProperty -Path $p -Name $(ConvertTo-PSLiteral $Name) " +
        "-Value $Value -PropertyType DWord -Force | Out-Null"
    if (Invoke-Elevated $cmd) {
        Add-Result 'setting' $Step 'Installed'
        return $true
    }
    Add-Result 'setting' $Step 'FAILED' "could not set $Path\$Name"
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
