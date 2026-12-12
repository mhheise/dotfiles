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
        .\setup.ps1 -List       # list the steps
        .\setup.ps1 -Only git,fish   # run just these steps
        .\setup.ps1 -Skip win11debloat  # everything except these
        .\setup.ps1 -AllReminders   # also list first-time to-dos again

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

.PARAMETER Only
    Run just these steps, in their usual order. Besides the steps in
    setup.psd1, 'scoop', 'winget', and 'manual' name the package
    sections, so -Only npcap installs no packages.

.PARAMETER Skip
    Run everything except these steps (same names as -Only).

.PARAMETER List
    List the step names -Only and -Skip take, then exit.

.PARAMETER AllReminders
    Also list the to-dos that steps list only when they first set
    something up, such as choosing fish as Windows Terminal's default
    profile. Like the Mac's --all-reminders.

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
    [string[]]$Only,
    [string[]]$Skip,
    [switch]$List,
    [switch]$AllReminders,
    [switch]$DryRun,
    [switch]$Diff,
    [switch]$Update,
    [ValidateRange(1, 10)][int]$Retries = 3
)

# The package sections, which -Only and -Skip name like steps.
$PackageSections = @('scoop', 'winget', 'manual')

# Steps that run with the Scoop step (before and after installs), not
# with the rest in lib/steps.ps1.
$ScoopSteps = @('defender-exclusion', 'cleanup')

$Results = [System.Collections.Generic.List[object]]::new()
$script:GsudoCached   = $false
$script:RebootReasons = [System.Collections.Generic.List[string]]::new()
$script:Reminders     = [System.Collections.Generic.List[string]]::new()
# The step each reminder came from (Set-ReminderStep), for grouping.
$script:ReminderSteps = [System.Collections.Generic.List[string]]::new()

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

# How reminders tell you to rerun a step: win-setup if this shell finds
# it, or else this script's full path with your home folder as ~
# (PowerShell expands it). The first run on a new PC comes before
# ~\.local\bin is on PATH.
$script:SetupCmd = (Join-Path $PSScriptRoot 'setup.ps1') -replace
    ('^' + [regex]::Escape($HOME)), '~'
if (Get-Command win-setup -ErrorAction SilentlyContinue) {
    $script:SetupCmd = 'win-setup'
}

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
    Show-Reminders
}

## Main

# Accept -Group 'a,b' as well as -Group 'a','b' (powershell -File joins
# them). The same for -Only and -Skip.
function Split-NameList([string[]]$Names) {
    @($Names | ForEach-Object { $_ -split ',' } |
        ForEach-Object { $_.Trim().ToLower() } | Where-Object { $_ })
}
$Group = Split-NameList $Group
$Only  = Split-NameList $Only
$Skip  = Split-NameList $Skip

$plan   = Read-PackageList $PackageFile
Read-SetupConfig $ConfigFile $plan
$groups = @(Get-SelectedGroups $plan)

$allSteps = @($PackageSections) + @($plan.Steps)
if ($List) { $allSteps; exit 0 }
$unknown = @(@($Only) + @($Skip) | Where-Object { $allSteps -notcontains $_ })
if ($unknown) {
    Write-Warning ("Not a step in setup.psd1: $($unknown -join ', '). " +
        'See setup.ps1 -List.')
    exit 2
}
# Narrow the steps to the ones asked for; the sections below check it.
$selected = @($allSteps | Where-Object {
    (-not $Only -or $Only -contains $_) -and $Skip -notcontains $_ })
$plan.Steps = @($plan.Steps | Where-Object { $selected -contains $_ })

if ($Group -and $groups.Count -eq 0) {
    Write-Warning "No groups matched: $($Group -join ', ')"
    Write-Host ('Groups: ' +
        (($plan.Groups | ForEach-Object { $_.Name }) -join '; '))
    exit 1
}

if ($DryRun) { Show-Plan $plan $groups; exit 0 }
if ($Diff)   { Show-Diff $plan; exit 0 }

if (Test-IsAdmin) {
    Write-Warning ('This script is running elevated. Scoop should be ' +
        'installed as your normal user.')
    Write-Warning ('Open a regular PowerShell window and run it again; ' +
        'it asks for admin only where needed.')
    exit 1
}

# win-setup.cmd (from chezmoi) is in ~\.local\bin; new terminals find it
# once that folder is on the user PATH.
Add-UserPathEntry '%USERPROFILE%\.local\bin' | Out-Null

$logPath = Join-Path $env:USERPROFILE `
    ("setup-log-{0:yyyyMMdd-HHmmss}.txt" -f (Get-Date))
Start-Transcript -Path $logPath | Out-Null

try {
    if ($Update) {
        Invoke-UpdateSection $plan
    } else {
        if ($selected -contains 'scoop') {
            Invoke-ScoopSection $plan $groups
        } elseif ($plan.Steps -contains 'defender-exclusion') {
            Add-DefenderExclusion
        }
        Set-ReminderStep 'scoop'
        if ($selected -contains 'winget') { Invoke-WingetSection $plan }
        Set-ReminderStep 'winget'
        if ($selected -contains 'manual') { Invoke-ManualSection $plan }
        Set-ReminderStep 'manual'
        Invoke-Steps $plan
        if ($plan.Steps -contains 'cleanup') { Invoke-ScoopCleanup }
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
    if (@($script:SetupConfig.Steps) -notcontains 'npcap' -and
        (Test-ScoopApp 'extras/wireshark') -and -not (Test-Path $npcap)) {
        Set-ReminderStep 'other'
        $script:Reminders.Add('Npcap: Wireshark needs it for live ' +
            'capture. Add "npcap" to Steps in setup.psd1, then run: ' +
            "$script:SetupCmd -Only npcap")
        Set-ReminderStep 'npcap'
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
