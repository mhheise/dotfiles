#Requires -Version 5.1
<#
.SYNOPSIS
    First-time setup and upkeep for Windows: Scoop for almost everything,
    winget for apps that need a real installer, then setup steps.

.DESCRIPTION
    Packages are listed in packages.txt (like the Mac's Brewfile); the
    steps, mise tools, and manual downloads are in setup.psd1 (like the
    Mac's setup.conf). Steps live in steps/, helpers in lib/.

    Run it from a normal (not elevated) PowerShell window: Scoop installs
    per-user. Anything that needs admin goes through gsudo, with one UAC
    prompt per run.

        Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force
        .\setup.ps1 -DryRun     # preview the plan
        .\setup.ps1             # install and configure
        .\setup.ps1 -Diff       # installed vs. listed
        .\setup.ps1 -Update     # update everything already installed

    Safe to rerun: anything already installed or configured is skipped.
    Failures are retried, logged, and listed at the end instead of
    stopping the run.

.PARAMETER PackageFile
    Path or https URL of the package list. Defaults to packages.txt next
    to this script.

.PARAMETER ConfigFile
    Path of the steps file. Defaults to setup.psd1 next to this script.

.PARAMETER Group
    Only process groups whose names match these patterns (wildcards
    allowed). Naming a group here also runs it when [groups] leaves it
    off.
    Example: -Group 'Media','Android'

.PARAMETER DryRun
    Show what would be installed, and flag apps and IDs that no longer
    exist. Nothing changes.

.PARAMETER Diff
    Compare installed Scoop apps with the package list.

.PARAMETER Update
    Update Scoop apps, winget packages, mise tools, MSYS2 (fish), and WSL.
    Held Scoop apps are left alone. Run it from Windows PowerShell
    (powershell.exe): Scoop can't update PowerShell 7 while it's running.

.PARAMETER Retries
    Attempts per package before it's marked as failed (default 3).
#>
[CmdletBinding()]
param(
    [string]$PackageFile = (Join-Path $PSScriptRoot 'packages.txt'),
    [string]$ConfigFile = (Join-Path $PSScriptRoot 'setup.psd1'),
    [string[]]$Group,
    [switch]$DryRun,
    [switch]$Diff,
    [switch]$Update,
    [ValidateRange(1, 10)][int]$Retries = 3
)

# Steps that run with the Scoop step (before and after installs), not
# with the rest in lib/steps.ps1.
$ScoopSteps = @('defender-exclusion', 'cleanup')

$Results = [System.Collections.Generic.List[object]]::new()
$script:GsudoCached   = $false
$script:RebootReasons = [System.Collections.Generic.List[string]]::new()
$script:Reminders     = [System.Collections.Generic.List[string]]::new()

## Libraries and steps

# A new steps/ file needs a line here too.
. (Join-Path $PSScriptRoot 'lib/common.ps1')
. (Join-Path $PSScriptRoot 'lib/package-list.ps1')
. (Join-Path $PSScriptRoot 'lib/steps.ps1')
. (Join-Path $PSScriptRoot 'lib/modes.ps1')
. (Join-Path $PSScriptRoot 'steps/scoop.ps1')
. (Join-Path $PSScriptRoot 'steps/winget.ps1')
. (Join-Path $PSScriptRoot 'steps/shell.ps1')
. (Join-Path $PSScriptRoot 'steps/git.ps1')
. (Join-Path $PSScriptRoot 'steps/system.ps1')
. (Join-Path $PSScriptRoot 'steps/capture.ps1')
. (Join-Path $PSScriptRoot 'steps/dev.ps1')
. (Join-Path $PSScriptRoot 'steps/editors.ps1')
. (Join-Path $PSScriptRoot 'steps/claude.ps1')

## Summary

function Show-Summary {
    Write-Step 'Summary'
    $installed = @($Results | Where-Object Status -eq 'Installed').Count
    $already   = @($Results | Where-Object Status -eq 'Already').Count
    $skipped   = @($Results | Where-Object Status -eq 'Skipped')
    $failed    = @($Results | Where-Object Status -eq 'FAILED')
    $manual    = @($Results | Where-Object Status -eq 'Manual')

    Write-Host ("Done: $installed   Already in place: $already   " +
        "Skipped: $($skipped.Count)   Failed: $($failed.Count)")
    # Skipped means not done yet (an app or a sync it waits for), so each
    # is listed; the reminders say what to do.
    if ($skipped.Count -gt 0) {
        Write-Host "`nSkipped for now:" -ForegroundColor Yellow
        foreach ($s in $skipped) {
            Write-Host ("  [{0}] {1} - {2}" -f
                $s.Manager, $s.Package, $s.Detail) -ForegroundColor Yellow
        }
    }
    if ($failed.Count -gt 0) {
        Write-Host "`nFailures:" -ForegroundColor Yellow
        foreach ($f in $failed) {
            Write-Host ("  [{0}] {1} - {2}" -f
                $f.Manager, $f.Package, $f.Detail) -ForegroundColor Yellow
        }
        Write-Host "`nRun the script again to retry only what's missing." `
            -ForegroundColor Yellow
    } else {
        Write-Host 'Everything completed cleanly.' -ForegroundColor Green
    }

    if ($manual.Count -gt 0) {
        Write-Host "`nInstall by hand (download pages were opened):" `
            -ForegroundColor Cyan
        foreach ($m in $manual) { Write-Host "  $($m.Package) - $($m.Detail)" }
    }

    if ($script:RebootReasons.Count -gt 0) {
        Write-Host ("`nRestart Windows to finish: " +
            "$($script:RebootReasons -join ', ').") -ForegroundColor Magenta
    }
    foreach ($r in $script:Reminders) { Write-Host "Reminder: $r" }
}

## Main

# Accept -Group 'a,b' as well as -Group 'a','b' (powershell -File joins
# them).
if ($Group) {
    $Group = @($Group | ForEach-Object { $_ -split ',' } |
        ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

$list   = Read-PackageList $PackageFile
Read-SetupConfig $ConfigFile $list
$groups = @(Get-SelectedGroups $list)

if ($Group -and $groups.Count -eq 0) {
    Write-Warning "No groups matched: $($Group -join ', ')"
    Write-Host ('Groups: ' +
        (($list.Groups | ForEach-Object { $_.Name }) -join '; '))
    exit 1
}

if ($DryRun) { Show-Plan $list $groups; exit 0 }
if ($Diff)   { Show-Diff $list; exit 0 }

if (Test-IsAdmin) {
    Write-Warning ('This script is running elevated. Scoop should be ' +
        'installed as your normal user.')
    Write-Warning ('Open a regular PowerShell window and run it again; ' +
        'it asks for admin only where needed.')
    exit 1
}

$logPath = Join-Path $env:USERPROFILE `
    ("setup-log-{0:yyyyMMdd-HHmmss}.txt" -f (Get-Date))
Start-Transcript -Path $logPath | Out-Null

try {
    if ($Update) {
        Invoke-UpdateSection $list
    } else {
        Invoke-ScoopSection $list $groups
        Invoke-WingetSection $list
        Invoke-ManualSection $list
        Invoke-Steps $list
        if ($list.Steps -contains 'cleanup') { Invoke-ScoopCleanup }
    }
}
catch {
    Write-Host "`nSetup stopped: $_" -ForegroundColor Red
    Add-Result 'setup' 'script' 'FAILED' "$_"
}
finally {
    # End the gsudo credential cache.
    if ($script:GsudoCached) { Invoke-Quiet 'gsudo -k' | Out-Null }

    # The npcap step reports its own result when it's listed.
    $npcap = 'HKLM:\SYSTEM\CurrentControlSet\Services\npcap'
    if ($list -and $list.Steps -notcontains 'npcap' -and
        (Test-ScoopApp 'extras/wireshark') -and -not (Test-Path $npcap)) {
        $script:Reminders.Add('Wireshark needs Npcap for live capture: ' +
            'add "npcap" to Steps in setup.psd1 and run setup.ps1 again.')
    }

    Show-Summary
    Write-Host "`nFull log: $logPath"
    Write-Host 'Open a new terminal so PATH changes take effect.'
    Stop-Transcript | Out-Null
}

# A failure exits 1, so chezmoi's run_onchange script runs setup again on
# the next 'chezmoi apply'. Success exits 0 explicitly: otherwise the exit
# code would be whatever the last program setup ran returned.
if (@($Results | Where-Object Status -eq 'FAILED').Count -gt 0) { exit 1 }
exit 0
