# winget packages, and the manual downloads in setup.psd1.
#
# For apps that need a real installer (services, drivers, or Explorer
# integration), and apps with no package at all.

## winget

# 0x8A150008 APPINSTALLER_CLI_ERROR_INSTALLER_HASH_MISMATCH
$HashMismatchCode = -1978335224

function Test-WingetPackage([string]$Id, [string]$Source) {
    winget list --id $Id --exact --source $Source `
        --accept-source-agreements --disable-interactivity *> $null
    return ($LASTEXITCODE -eq 0)
}

# The IDs of every installed package winget knows, from one 'winget
# export' (a 'winget list' per package takes seconds each). $null if the
# export fails; then each package is checked on its own.
function Get-WingetInstalledIds {
    $file = Join-Path ([IO.Path]::GetTempPath()) "winget-$PID.json"
    try {
        # It exits non-zero when some apps can't be exported, but the
        # file still lists the rest.
        winget export --output $file --accept-source-agreements `
            --disable-interactivity *> $null
        $data = Get-Content -LiteralPath $file -Raw -ErrorAction Stop |
            ConvertFrom-Json -ErrorAction Stop
        $ids = [Collections.Generic.HashSet[string]]::new(
            [StringComparer]::OrdinalIgnoreCase)
        foreach ($src in @($data.Sources)) {
            foreach ($pkg in @($src.Packages)) {
                $null = $ids.Add($pkg.PackageIdentifier)
            }
        }
        return ,$ids
    } catch {
        return $null
    } finally {
        Remove-Item -LiteralPath $file -ErrorAction SilentlyContinue
    }
}

# Installs one package, retrying up to -Retries times.
function Install-WingetPackage([hashtable]$Pkg) {
    $id     = $Pkg.Id
    $source = $Pkg.Source

    $wgArgs = @(
        'install', '--id', $id, '--exact', '--source', $source, '--silent',
        '--accept-package-agreements', '--accept-source-agreements',
        '--disable-interactivity'
    ) + @($Pkg.Args)

    # Through gsudo, installers share the run's one UAC prompt instead of
    # each raising their own. msstore apps install per-user, so run them
    # as they are.
    $elevate = ($source -ne 'msstore') -and (Enable-Elevation)

    $code = 0
    for ($i = 1; $i -le $Retries; $i++) {
        Write-Host "  $id (attempt $i/$Retries)"
        if ($elevate) { gsudo winget @wgArgs } else { & winget @wgArgs }
        $code = $LASTEXITCODE
        if ($code -eq 0) {
            Add-Result 'winget' $id 'Installed'
            return
        }
        # A stale manifest won't fix itself within this run.
        if ($code -eq $HashMismatchCode) { break }
        if ($i -lt $Retries) { Start-Sleep -Seconds (10 * $i) }
    }

    if ($code -eq $HashMismatchCode) {
        Add-Result 'winget' $id 'FAILED' ('installer hash mismatch (stale ' +
            'manifest): retry in a day or use the vendor installer')
    } else {
        Add-Result 'winget' $id 'FAILED' ('exit code 0x{0:X8}' -f $code)
    }
}

function Invoke-WingetSection($List) {
    Write-Step 'winget'
    if ($List.Winget.Count -eq 0) {
        Write-Host '  (no winget packages listed)'
        return
    }
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        Write-Warning ("winget not found. Install or update 'App " +
            "Installer' from the Microsoft Store, then run: " +
            "$script:SetupCmd -Only winget")
        foreach ($p in $List.Winget) {
            Add-Result 'winget' $p.Id 'FAILED' 'winget not available'
        }
        return
    }
    $installed = Get-WingetInstalledIds
    $missing = @()
    foreach ($p in $List.Winget) {
        $have = if ($null -ne $installed) {
            $installed.Contains($p.Id)
        } else {
            Test-WingetPackage $p.Id $p.Source
        }
        if ($have) {
            Add-Result 'winget' $p.Id 'Already' 'already installed'
        } else {
            $missing += $p
        }
    }
    # Fresh package lists are only needed to install something.
    if ($missing) {
        winget source update --disable-interactivity *> $null
    }
    foreach ($p in $missing) { Install-WingetPackage $p }
}

## Manual downloads

# Looks for <name> in Apps > Installed apps, per-user and machine-wide.
function Test-InstalledProgram([string]$Name) {
    $uninstall = 'Microsoft\Windows\CurrentVersion\Uninstall\*'
    $keys = "HKCU:\Software\$uninstall", "HKLM:\Software\$uninstall",
        "HKLM:\Software\WOW6432Node\$uninstall"
    foreach ($k in $keys) {
        $hit = Get-ItemProperty -Path $k -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName -like "$Name*" } |
            Select-Object -First 1
        if ($hit) { return $true }
    }
    return $false
}

# Opens the download page of each Manual app that isn't installed yet,
# and lists it in the summary.
function Invoke-ManualSection($List) {
    if ($List.Manual.Count -eq 0) { return }
    Write-Step 'Manual downloads'
    foreach ($name in $List.Manual.Keys) {
        $url = $List.Manual[$name]
        if (Test-InstalledProgram $name) {
            Add-Result 'manual' $name 'Already' 'already installed'
            continue
        }
        Write-Host "  $name - opening $url"
        Start-Process $url
        Add-Result 'manual' $name 'Manual' $url
    }
}
