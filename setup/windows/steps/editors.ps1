# Step: zed-extensions.
#
# Zed installs dev extensions only by hand (Install Dev Extension), so this
# puts their folders in place and reminds you to finish in Zed. The same
# as the Mac's zed-extensions step.

## Proton Drive

# The Proton Drive folder that holds $Dev, or $null. Tries ProtonDrive in
# setup.psd1, then the sync roots Windows has registered for Proton, then
# the usual folders in your profile.
function Find-ProtonDev([string]$Configured, [string]$Dev) {
    $roots = @()
    if ($Configured) { $roots += $Configured }
    $sync = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\' +
        'SyncRootManager'
    Get-ChildItem -Path $sync -ErrorAction SilentlyContinue |
        Where-Object { $_.PSChildName -like 'Proton*' } |
        ForEach-Object {
            $user = Join-Path $_.PSPath 'UserSyncRoots'
            $item = Get-ItemProperty -Path $user -ErrorAction SilentlyContinue
            if ($item) {
                $item.PSObject.Properties |
                    Where-Object { $_.Name -notlike 'PS*' } |
                    ForEach-Object { $roots += [string]$_.Value }
            }
        }
    $base = Join-Path $env:USERPROFILE 'Proton Drive'
    $roots += $base
    $roots += @(Get-ChildItem -LiteralPath $base -Directory `
        -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })

    foreach ($root in $roots) {
        foreach ($sub in @($Dev, "My files\$Dev")) {
            $path = Join-Path $root $sub
            if (Test-Path -LiteralPath $path -PathType Container) {
                return $path
            }
        }
    }
    return $null
}

## zed-extensions

function Install-ZedExtensions([string]$Value) {
    $config = $script:SetupConfig
    $code = $config.CodeDir -replace '^~', $env:USERPROFILE
    if (-not $code) { $code = Join-Path $env:USERPROFILE 'Developer' }
    $repo = $config.NordeRepo
    $dev = $config.ProtonDev
    if (-not $dev) { $dev = 'Developer' }
    $ext = Join-Path $env:LOCALAPPDATA 'Zed\extensions\installed'
    $got = @(); $missing = @(); $skipped = ''; $todo = @()

    # Norde: the theme repo (the other Norde themes come from
    # .chezmoiexternal).
    $norde = Join-Path $code 'themes\norde'
    if (Test-Path -LiteralPath (Join-Path $norde '.git')) {
        $got += 'Norde'
    } elseif ($repo -and (Invoke-Quiet "git clone -q `"$repo`" `"$norde`"") `
            -eq 0) {
        $got += 'Norde (cloned)'
    } else {
        $missing += "Norde (couldn't clone)"
    }
    if (-not (Test-Path -LiteralPath (Join-Path $ext 'norde'))) {
        $todo += (Join-Path $norde 'extras\zed')
    }

    # Private folders from Proton Drive\Developer, copied to the same place
    # under CodeDir (two levels: Developer\<group>\<item>). Existing
    # folders are left alone, so a git repo is never touched.
    $pd = Find-ProtonDev $config.ProtonDrive $dev
    $copied = 0
    if ($pd) {
        foreach ($group in @(Get-ChildItem -LiteralPath $pd -Directory)) {
            foreach ($item in @(Get-ChildItem -LiteralPath $group.FullName `
                    -Directory)) {
                $target = Join-Path $code "$($group.Name)\$($item.Name)"
                if (Test-Path -LiteralPath $target) { continue }
                New-Item -ItemType Directory -Path $target -Force | Out-Null
                Copy-Item -Path (Join-Path $item.FullName '*') `
                    -Destination $target -Recurse -Force
                $copied++
            }
        }
    }
    if ($copied) { $got += "$copied from Proton Drive" }

    # Flow Icons: comes from Proton Drive, copied above.
    $flow = Join-Path $code 'themes\flow-icons'
    $toml = Join-Path $flow 'extension.toml'
    if (Test-Path -LiteralPath $toml) {
        $got += 'Flow Icons'
        $id = 'flow-icons'
        $line = Get-Content -LiteralPath $toml |
            Where-Object { $_ -match '^id\s*=' } | Select-Object -First 1
        if ($line -match '^id\s*=\s*"(.*)"') { $id = $Matches[1] }
        if (-not (Test-Path -LiteralPath (Join-Path $ext $id))) {
            $todo += $flow
        }
    } else {
        # Not a failure: Proton Drive usually hasn't synced yet on a new
        # PC, and a failure would rerun all of setup on every apply.
        $skipped = "Flow Icons isn't in Proton Drive yet"
        $script:Reminders.Add("Flow Icons: put it in Proton Drive at " +
            "$dev\themes\flow-icons and let it sync. The next 'chezmoi " +
            "apply' finishes this step.")
    }

    if ($todo) {
        $script:Reminders.Add("Zed: 'zed: extensions' > Install Dev " +
            "Extension > $($todo -join ' and ')")
    }
    $detail = $got -join ', '
    if ($missing) {
        Add-Result 'setting' 'zed-extensions' 'FAILED' `
            (($detail, "missing: $($missing -join ', ')" |
                Where-Object { $_ }) -join '; ')
    } elseif ($skipped) {
        Add-Result 'setting' 'zed-extensions' 'Skipped' `
            (($detail, $skipped | Where-Object { $_ }) -join '; ')
    } else {
        Add-Result 'setting' 'zed-extensions' 'Installed' "$detail ready"
    }
}
