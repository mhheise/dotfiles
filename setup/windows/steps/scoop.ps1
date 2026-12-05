# Scoop: installs Scoop, its buckets, and its apps, then cleans up.
#
# Per-user, never --global (that needs admin and breaks Scoop's per-user
# model). Apps in nonportable/ go through gsudo.

## Paths and names

function Get-ScoopRoot {
    if ($env:SCOOP) { $env:SCOOP } else { Join-Path $env:USERPROFILE 'scoop' }
}

function Get-AppName([string]$App) { ($App -split '/')[-1] }

function Get-AppBucket([string]$App) {
    if ($App -like '*/*') { ($App -split '/')[0] } else { 'main' }
}

function Get-AppDir([string]$App) {
    Join-Path (Get-ScoopRoot) ("apps\" + (Get-AppName $App) + "\current")
}

function Test-ScoopApp([string]$App) {
    Test-Path (Get-AppDir $App)
}

function Test-ScoopManifest([string]$App) {
    $path = Join-Path (Get-ScoopRoot) ("buckets\{0}\bucket\{1}.json" -f
        (Get-AppBucket $App), (Get-AppName $App))
    Test-Path $path
}

## Install

function Install-Scoop {
    if (Get-Command scoop -ErrorAction SilentlyContinue) {
        Write-Host 'Scoop is already installed.'
        return
    }
    Write-Host 'Installing Scoop...'
    try {
        Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force `
            -ErrorAction Stop
    } catch {
        Write-Warning ("Could not set the execution policy (Group Policy " +
            "may enforce it): $_")
    }
    # The installer get.scoop.sh serves, pinned to a reviewed commit of
    # ScoopInstaller/Install (it then fetches Scoop itself, which keeps
    # itself up to date). Renovate bumps the commit.
    # renovate: datasource=git-refs depName=https://github.com/ScoopInstaller/Install branch=master
    $ref = '1e2f334083d609986d8c8bc9e31ae8e87c39fab4'
    $url = 'https://raw.githubusercontent.com/ScoopInstaller/Install/' +
        "$ref/install.ps1"
    $installer = Invoke-RestMethod -Uri $url -UseBasicParsing
    & ([scriptblock]::Create($installer))

    $shims = Join-Path (Get-ScoopRoot) 'shims'
    if (($env:Path -split ';') -notcontains $shims) {
        $env:Path = "$shims;$env:Path"
    }
    if (-not (Get-Command scoop -ErrorAction SilentlyContinue)) {
        throw 'Scoop installation failed; see the log above.'
    }
}

# Installs one app, retrying up to -Retries times.
function Install-ScoopApp([string]$App) {
    if (Test-ScoopApp $App) {
        Add-Result 'scoop' $App 'Already' 'already installed'
        return
    }

    $needsAdmin = (Get-AppBucket $App) -eq 'nonportable'
    if ($needsAdmin -and -not (Enable-Elevation)) {
        Add-Result 'scoop' $App 'FAILED' `
            'needs admin, but gsudo is unavailable'
        return
    }

    for ($i = 1; $i -le $Retries; $i++) {
        # Clear out a half-finished install from an earlier attempt.
        $appDir = Join-Path (Get-ScoopRoot) ("apps\" + (Get-AppName $App))
        if ((Test-Path $appDir) -and -not (Test-ScoopApp $App)) {
            scoop uninstall (Get-AppName $App) *> $null
        }

        Write-Host "  $App (attempt $i/$Retries)"
        if ($needsAdmin) {
            gsudo scoop install $App
        } else {
            scoop install $App
        }

        if (Test-ScoopApp $App) {
            Add-Result 'scoop' $App 'Installed'
            return
        }
        if ($i -lt $Retries) { Start-Sleep -Seconds (5 * $i) }
    }
    Add-Result 'scoop' $App 'FAILED' 'see log'
}

function Add-ScoopBucket([string]$Bucket) {
    $dir = Join-Path (Get-ScoopRoot) "buckets\$Bucket"
    if (Test-Path $dir) {
        Write-Host "  bucket '$Bucket' already added"
        return
    }
    for ($i = 1; $i -le $Retries; $i++) {
        scoop bucket add $Bucket
        if (Test-Path $dir) { return }
        if ($i -lt $Retries) { Start-Sleep -Seconds (5 * $i) }
    }
    Add-Result 'scoop' "bucket:$Bucket" 'FAILED' `
        'apps from this bucket will also fail'
}

# Buckets from [buckets], plus any an app's prefix names.
function Get-RequiredBuckets($List, $Groups) {
    $set = [System.Collections.Generic.List[string]]::new()
    foreach ($b in $List.Buckets) {
        if (-not $set.Contains($b)) { $set.Add($b) }
    }
    foreach ($g in $Groups) {
        foreach ($a in $g.Apps) {
            $b = Get-AppBucket $a
            if ($b -ne 'main' -and -not $set.Contains($b)) { $set.Add($b) }
        }
    }
    $set
}

# The defender-exclusion step: runs before the bulk installs, so they
# benefit from it.
function Add-DefenderExclusion {
    Write-Step 'Defender exclusion for the Scoop folder'
    $root = Get-ScoopRoot
    try {
        $existing = @((Get-MpPreference -ErrorAction Stop).ExclusionPath)
    } catch {
        # Reading exclusions can need admin; just try to add it.
        $existing = @()
    }
    if ($existing -contains $root) {
        Add-Result 'step' 'defender-exclusion' 'Already' 'already excluded'
        return
    }
    if (Invoke-Elevated ("Add-MpPreference -ExclusionPath " +
            (ConvertTo-PSLiteral $root))) {
        Add-Result 'step' 'defender-exclusion' 'Installed' $root
    } else {
        Add-Result 'step' 'defender-exclusion' 'FAILED' `
            'Add-MpPreference failed (Tamper Protection or a policy?)'
    }
}

# Scoop, then 7zip, git, the buckets, and every selected group, in order.
function Invoke-ScoopSection($List, $Groups) {
    Write-Step 'Scoop'
    Install-Scoop

    Write-Step 'Scoop prerequisites (7zip, git)'
    Install-ScoopApp 'main/7zip'
    Install-ScoopApp 'main/git'

    if ($List.Steps -contains 'defender-exclusion') {
        Add-DefenderExclusion
    }

    Write-Step 'Scoop buckets'
    foreach ($b in (Get-RequiredBuckets $List $Groups)) { Add-ScoopBucket $b }
    scoop update

    $done = [System.Collections.Generic.HashSet[string]]::new(
        [StringComparer]::OrdinalIgnoreCase)
    foreach ($g in $Groups) {
        Write-Step "Scoop: $($g.Name)"
        foreach ($app in $g.Apps) {
            # Skip an app an earlier group already listed.
            if (-not $done.Add((Get-AppName $app))) { continue }
            # Once the Android SDK has its own adb, the android step
            # removes Scoop's, so don't put it back.
            if ($app -eq 'main/adb' -and (Test-SdkAdb)) { continue }
            Install-ScoopApp $app
        }
    }

    # A snapshot to restore from later: scoop import scoopfile.json
    $exportPath = Join-Path $env:USERPROFILE 'scoopfile.json'
    scoop export | Out-File -FilePath $exportPath -Encoding utf8
    Write-Host "`nScoop app list exported to $exportPath"
}

## Cleanup

# The cleanup step: old app versions and the download cache.
function Invoke-ScoopCleanup {
    if (-not (Get-Command scoop -ErrorAction SilentlyContinue)) { return }
    Write-Step 'Cleanup'
    scoop cleanup --all --cache
    scoop cache rm --all
    Add-Result 'step' 'cleanup' 'Installed' `
        'old versions and download cache removed'
}
