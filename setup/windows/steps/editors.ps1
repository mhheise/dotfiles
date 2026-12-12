# Steps: dev-folders, fonts.
#
# Zed installs dev extensions only by hand (Install Dev Extension), so this
# puts their folders in place and reminds you to finish in Zed. It also
# copies private folders from Proton Drive, such as licensed fonts, which
# the fonts step then installs. The same as the Mac's steps.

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

## dev-folders

function Copy-DevFolders {
    $config = $script:SetupConfig
    $code = $config.CodeDir -replace '^~', $env:USERPROFILE
    $repo = $config.NordeRepo
    $dev = $config.ProtonDev
    if (-not $code -or -not $dev) {
        Add-Result 'step' 'dev-folders' 'FAILED' `
            'set CodeDir and ProtonDev in setup.psd1'
        return
    }
    $ext = Join-Path $env:LOCALAPPDATA 'Zed\extensions\installed'
    $got = @(); $missing = @(); $skipped = ''; $todo = @()
    # Installed only if this run cloned or copied something.
    $changed = $false

    # Norde: the theme repo (the other Norde themes come from
    # .chezmoiexternal).
    $norde = Join-Path $code 'themes\norde'
    if (Test-Path -LiteralPath (Join-Path $norde '.git')) {
        $got += 'Norde'
    } elseif ($repo -and (Invoke-Quiet "git clone -q `"$repo`" `"$norde`"") `
            -eq 0) {
        $got += 'Norde (cloned)'
        $changed = $true
    } else {
        $missing += "Norde (couldn't clone)"
    }
    if (-not (Test-Path -LiteralPath (Join-Path $ext 'norde'))) {
        $todo += (Join-Path $norde 'extras\zed')
    }

    # Private folders from Proton Drive\Developer, copied to the same place
    # under CodeDir (two levels: Developer\<group>\<item>). Existing
    # folders are left alone, so a git repo is never touched. Each copy goes
    # to a .partial folder first and is renamed only once it's complete, so
    # a failed copy is retried next time instead of left half done.
    $pd = Find-ProtonDev $config.ProtonDrive $dev
    $copied = 0
    if ($pd) {
        foreach ($group in @(Get-ChildItem -LiteralPath $pd -Directory)) {
            foreach ($item in @(Get-ChildItem -LiteralPath $group.FullName `
                    -Directory)) {
                $rel = "$($group.Name)\$($item.Name)"
                $target = Join-Path $code $rel
                if (Test-Path -LiteralPath $target) { continue }
                $partial = "$target.partial"
                try {
                    if (Test-Path -LiteralPath $partial) {
                        Remove-Item -LiteralPath $partial -Recurse -Force `
                            -ErrorAction Stop
                    }
                    New-Item -ItemType Directory -Path $partial -Force `
                        -ErrorAction Stop | Out-Null
                    Copy-Item -Path (Join-Path $item.FullName '*') `
                        -Destination $partial -Recurse -Force `
                        -ErrorAction Stop
                    Rename-Item -LiteralPath $partial -NewName $item.Name `
                        -ErrorAction Stop
                    $copied++
                } catch {
                    Remove-Item -LiteralPath $partial -Recurse -Force `
                        -ErrorAction SilentlyContinue
                    $missing += "$rel (copy failed)"
                }
            }
        }
        # Files right in Developer or a group folder aren't copied, only
        # folders. List them, so they can be moved into one.
        $loose = @(Get-ChildItem -LiteralPath $pd -File |
            ForEach-Object { $_.Name })
        foreach ($group in @(Get-ChildItem -LiteralPath $pd -Directory)) {
            $loose += @(Get-ChildItem -LiteralPath $group.FullName -File |
                ForEach-Object { "$($group.Name)\$($_.Name)" })
        }
        if ($loose) {
            $script:Reminders.Add("Proton Drive: only folders in " +
                "$dev\<group> are copied, so these files weren't; move " +
                "each into a folder: $($loose -join ', ')")
        }
    }
    if ($copied) {
        $got += "$copied from Proton Drive"
        $changed = $true
    }

    # Flow Icons: comes from Proton Drive, copied above.
    $flow = Join-Path $code 'extensions\flow-icons-zed'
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
            "$dev\extensions\flow-icons-zed and let it sync. The next " +
            "'chezmoi apply' finishes this step.")
    }

    if ($todo) {
        $script:Reminders.Add("Zed: 'zed: extensions' > Install Dev " +
            "Extension > $($todo -join ' and ')")
    }
    $detail = $got -join ', '
    if ($missing) {
        Add-Result 'step' 'dev-folders' 'FAILED' `
            (($detail, "missing: $($missing -join ', ')" |
                Where-Object { $_ }) -join '; ')
    } elseif ($skipped) {
        Add-Result 'step' 'dev-folders' 'Skipped' `
            (($detail, $skipped | Where-Object { $_ }) -join '; ')
    } elseif ($changed) {
        Add-Result 'step' 'dev-folders' 'Installed' "$detail ready"
    } else {
        Add-Result 'step' 'dev-folders' 'Already' "$detail ready"
    }
}

## fonts

# Installs the font files under FontsDir (any folder depth) for this user,
# without admin: each is copied to the per-user font folder if it's
# missing or different, and registered in HKCU so apps can find it. The
# font folder is flat, so of two files with the same name in different
# subfolders, only the first is installed.
function Install-UserFonts {
    $config = $script:SetupConfig
    $dir = $config.FontsDir -replace '^~', $env:USERPROFILE
    if (-not $dir) {
        Add-Result 'step' 'fonts' 'FAILED' 'set FontsDir in setup.psd1'
        return
    }
    if (-not (Test-Path -LiteralPath $dir -PathType Container)) {
        Add-Result 'step' 'fonts' 'Skipped' "no $dir folder"
        return
    }
    $lib = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
    $reg = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
    New-Item -ItemType Directory -Path $lib -Force | Out-Null
    if (-not (Test-Path -LiteralPath $reg)) {
        New-Item -Path $reg -Force | Out-Null
    }

    $all = @(Get-ChildItem -LiteralPath $dir -Recurse -File |
        Where-Object { $_.Extension -match '^\.(otf|otc|ttc|ttf)$' } |
        Sort-Object FullName)
    $fonts = @(); $dups = @(); $seen = @{}
    foreach ($font in $all) {
        # Hashtable keys ignore case, like Windows file names.
        if ($seen.ContainsKey($font.Name)) { $dups += $font.FullName }
        else { $seen[$font.Name] = $true; $fonts += $font }
    }
    if ($dups) {
        $script:Reminders.Add('Fonts: these share a file name with ' +
            "another font, so they weren't installed; rename them: " +
            ($dups -join ', '))
    }
    $added = 0
    foreach ($font in $fonts) {
        $dest = Join-Path $lib $font.Name
        $same = (Test-Path -LiteralPath $dest) -and
            ((Get-FileHash -LiteralPath $dest).Hash -eq
                (Get-FileHash -LiteralPath $font.FullName).Hash)
        # Windows lists the font under this name; apps use the name inside
        # the file.
        $kind = if ($font.Extension -match 'otf') { 'OpenType' } else {
            'TrueType' }
        $name = "$($font.BaseName) ($kind)"
        $registered = (Get-ItemProperty -LiteralPath $reg -Name $name `
            -ErrorAction SilentlyContinue).$name -eq $dest
        if ($same -and $registered) { continue }
        Copy-Item -LiteralPath $font.FullName -Destination $dest -Force
        Set-ItemProperty -LiteralPath $reg -Name $name -Value $dest
        $added++
    }

    if (-not $fonts) {
        Add-Result 'step' 'fonts' 'Skipped' "no font files in $dir"
    } elseif ($added -eq 0) {
        Add-Result 'step' 'fonts' 'Already' `
            "$($fonts.Count) fonts already installed"
    } else {
        Add-Result 'step' 'fonts' 'Installed' `
            "installed $added of $($fonts.Count) fonts"
        $script:Reminders.Add('Fonts: restart apps that were open to see ' +
            'the new fonts.')
    }
}
