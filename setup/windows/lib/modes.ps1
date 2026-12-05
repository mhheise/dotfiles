# The -Update, -DryRun, and -Diff modes of setup.ps1.
#
# Each runs instead of the normal install; see the help in setup.ps1.

## -Update

$NoUpgradeCode = -1978335189   # 0x8A15002B: winget found nothing to upgrade

# Updates every package manager this setup uses, in one pass.
function Invoke-UpdateSection($List) {
    if ($PSVersionTable.PSEdition -eq 'Core') {
        Write-Warning ('Running in PowerShell 7, which Scoop cannot ' +
            'update while it is in use.')
        $script:Reminders.Add('PowerShell 7: to update it too, run ' +
            '-Update from Windows PowerShell (powershell.exe).')
    }

    if (Get-Command scoop -ErrorAction SilentlyContinue) {
        Write-Step 'Update: Scoop'
        scoop update
        # Held apps (msys2) are skipped; pacman updates them below.
        scoop update *
        Add-Result 'update' 'scoop' 'Installed' `
            'apps updated (held apps skipped)'
    }

    if (Get-Command winget -ErrorAction SilentlyContinue) {
        Write-Step 'Update: winget'
        $wgArgs = @('upgrade', '--all', '--silent',
            '--accept-package-agreements', '--accept-source-agreements',
            '--disable-interactivity')
        if (Enable-Elevation) {
            gsudo winget @wgArgs
        } else {
            & winget @wgArgs
        }
        if ($LASTEXITCODE -eq 0 -or $LASTEXITCODE -eq $NoUpgradeCode) {
            Add-Result 'update' 'winget' 'Installed' 'packages upgraded'
        } else {
            Add-Result 'update' 'winget' 'FAILED' ('some upgrades failed ' +
                '(exit 0x{0:X8}); see log' -f $LASTEXITCODE)
        }
    }

    if (Get-Command mise -ErrorAction SilentlyContinue) {
        Write-Step 'Update: mise'
        mise upgrade
        if ($LASTEXITCODE -eq 0) {
            Add-Result 'update' 'mise' 'Installed' 'runtimes upgraded'
        } else {
            Add-Result 'update' 'mise' 'FAILED' `
                "mise upgrade exited $LASTEXITCODE"
        }
    }

    if (Test-ScoopApp 'main/msys2') {
        Write-Step 'Update: MSYS2 (fish)'
        # The first pass updates the core and may end the shell early.
        Invoke-Msys2 'pacman -Syu --noconfirm' | Out-Null
        if (Invoke-Msys2 'pacman -Syu --noconfirm') {
            Add-Result 'update' 'msys2' 'Installed' 'pacman -Syu'
        } else {
            Add-Result 'update' 'msys2' 'FAILED' 'pacman -Syu failed; see log'
        }
        $hasFisher = "command -v fish >/dev/null && fish -c 'type -q fisher'"
        if (Invoke-Msys2 $hasFisher) {
            Write-Step 'Update: fish plugins'
            if (Invoke-Msys2 "fish -c 'fisher update' >/dev/null") {
                Add-Result 'update' 'fish' 'Installed' 'plugins updated'
            } else {
                Add-Result 'update' 'fish' 'FAILED' 'fisher update failed'
            }
        }
    }

    if ((Invoke-Quiet 'wsl.exe --status') -eq 0) {
        Write-Step 'Update: WSL'
        $cmd = 'wsl.exe --update; ' +
            'if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }'
        if (Invoke-Elevated $cmd) {
            Add-Result 'update' 'wsl' 'Installed' `
                'wsl --update (update distro packages inside the distro)'
        } else {
            Add-Result 'update' 'wsl' 'FAILED' 'wsl --update failed'
        }
    }

    if ($List.Steps -contains 'cleanup') { Invoke-ScoopCleanup }
}

## -DryRun

# Prints what would be installed, and flags apps and IDs that no longer
# exist.
function Show-Plan($List, $Groups) {
    $root = Get-ScoopRoot
    $canCheck = Test-Path (Join-Path $root 'buckets')
    Write-Step "Plan from $PackageFile and $ConfigFile"
    Write-Host ("Buckets: " + ((Get-RequiredBuckets $List $Groups) -join ', '))

    $seen = [System.Collections.Generic.HashSet[string]]::new(
        [StringComparer]::OrdinalIgnoreCase)
    $total = 0
    $problems = 0
    foreach ($g in $Groups) {
        Write-Host ""
        Write-Host "[$($g.Name)]" -ForegroundColor Cyan
        foreach ($app in $g.Apps) {
            $bucket = Get-AppBucket $app
            $note = @()
            if (-not $seen.Add((Get-AppName $app))) {
                $note += 'duplicate, skipped'
            } elseif (Test-ScoopApp $app) {
                $note += 'installed'
            } elseif ($canCheck -and -not (Test-ScoopManifest $app) -and
                (Test-Path (Join-Path $root "buckets\$bucket"))) {
                # Buckets move retired apps to a deprecated folder before
                # deleting them.
                $retired = Join-Path $root ("buckets\{0}\deprecated\{1}.json" `
                    -f $bucket, (Get-AppName $app))
                if (Test-Path $retired) {
                    $note += 'DEPRECATED by the bucket: replace or remove it'
                } else {
                    $note += 'NOT FOUND in bucket'
                }
                $problems++
            }
            if ($bucket -eq 'nonportable') { $note += 'admin via gsudo' }
            $suffix = ''
            if ($note) { $suffix = "  ($($note -join ', '))" }
            Write-Host "  $app$suffix"
            $total++
        }
    }

    $off = @($List.Groups | Where-Object { $Groups -notcontains $_ } |
        ForEach-Object { $_.Name })
    if ($off.Count) {
        Write-Host "`nNot selected: $($off -join '; ')" `
            -ForegroundColor DarkGray
    }

    Write-Host ""
    Write-Host "[winget]" -ForegroundColor Cyan
    $haveWinget = [bool](Get-Command winget -ErrorAction SilentlyContinue)
    foreach ($p in $List.Winget) {
        $extra = ''
        if ($p.Args) { $extra = '  ' + ($p.Args -join ' ') }
        $flag = ''
        if ($haveWinget) {
            winget show --id $p.Id --exact --source $p.Source `
                --accept-source-agreements --disable-interactivity *> $null
            if ($LASTEXITCODE -ne 0) {
                $flag = '  (NOT FOUND in winget: renamed or removed?)'
                $problems++
            }
        }
        Write-Host "  $($p.Id)  ($($p.Source))$extra$flag"
    }

    # What 'mise install' would add from the global config.
    if (Get-Command mise -ErrorAction SilentlyContinue) {
        Write-Host ""
        Write-Host "[mise]" -ForegroundColor Cyan
        Push-Location $env:USERPROFILE
        try { & mise install --dry-run 2>&1 | ForEach-Object { "  $_" } }
        finally { Pop-Location }
    }

    if ($List.Manual.Count) {
        Write-Host ""
        Write-Host "[Manual]" -ForegroundColor Cyan
        foreach ($k in $List.Manual.Keys) {
            Write-Host "  $k  ($($List.Manual[$k]))"
        }
    }

    Write-Host ""
    Write-Host "[Steps]" -ForegroundColor Cyan
    foreach ($k in $List.Steps) { Write-Host "  $k" }

    Write-Host ("`n$total Scoop apps in $(@($Groups).Count) groups, " +
        "$($List.Winget.Count) winget packages, and " +
        "$($List.Steps.Count) steps.")
    if (-not $canCheck) {
        Write-Host ('Scoop is not installed yet, so app names were not ' +
            'checked against buckets.') -ForegroundColor DarkGray
    }
    if (-not $haveWinget) {
        Write-Host 'winget is not available, so winget IDs were not checked.' `
            -ForegroundColor DarkGray
    }
    if ($problems) {
        Write-Host "$problems problem(s) flagged above." `
            -ForegroundColor Yellow
    } elseif ($canCheck -and $haveWinget) {
        Write-Host 'Every app and ID was found.' -ForegroundColor Green
    }
}

## -Diff

# Compares installed Scoop apps with the package list.
function Show-Diff($List) {
    $appsDir = Join-Path (Get-ScoopRoot) 'apps'
    if (-not (Test-Path $appsDir)) {
        Write-Warning 'Scoop has no installed apps.'
        return
    }

    # name -> bucket it was installed from
    $installed = @{}
    foreach ($d in Get-ChildItem -LiteralPath $appsDir -Directory) {
        if ($d.Name -eq 'scoop') { continue }
        $bucket = ''
        $info = Join-Path $d.FullName 'current\install.json'
        if (Test-Path $info) {
            try {
                $bucket = (Get-Content -LiteralPath $info -Raw |
                    ConvertFrom-Json).bucket
            } catch { }
        }
        $installed[$d.Name.ToLower()] = $bucket
    }

    # name -> @{ Entry; Group; Enabled }
    $listed = @{}
    foreach ($g in $List.Groups) {
        foreach ($a in $g.Apps) {
            $key = (Get-AppName $a).ToLower()
            if (-not $listed.ContainsKey($key)) {
                $listed[$key] = @{
                    Entry = $a; Group = $g.Name; Enabled = $g.Enabled
                }
            }
        }
    }

    Write-Step 'Installed, but not in the package list'
    $extra = @($installed.Keys |
        Where-Object { -not $listed.ContainsKey($_) } | Sort-Object)
    foreach ($k in $extra) {
        $b = '?'
        if ($installed[$k]) { $b = $installed[$k] }
        Write-Host "  $b/$k"
    }
    if (-not $extra) { Write-Host '  (none)' }

    Write-Step 'Installed from a group that is off'
    $offOnes = @($installed.Keys | Where-Object {
        $listed.ContainsKey($_) -and -not $listed[$_].Enabled
    } | Sort-Object)
    foreach ($k in $offOnes) {
        Write-Host "  $($listed[$k].Entry)  [$($listed[$k].Group)]"
    }
    if (-not $offOnes) { Write-Host '  (none)' }

    Write-Step 'Listed in a group that is on, but not installed'
    $missing = @($listed.Keys | Where-Object {
        $listed[$_].Enabled -and -not $installed.ContainsKey($_)
    } | Sort-Object)
    foreach ($k in $missing) {
        Write-Host "  $($listed[$k].Entry)  [$($listed[$k].Group)]"
    }
    if (-not $missing) { Write-Host '  (none)' }

    Write-Step 'Installed from a different bucket than listed'
    $moved = @($installed.Keys | Where-Object {
        $listed.ContainsKey($_) -and $installed[$_] -and
        ($installed[$_] -ne (Get-AppBucket $listed[$_].Entry))
    } | Sort-Object)
    foreach ($k in $moved) {
        Write-Host ("  $k  installed: $($installed[$k])  " +
            "listed: $($listed[$k].Entry)")
    }
    if (-not $moved) { Write-Host '  (none)' }
}
