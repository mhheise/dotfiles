# Steps: context-menus, long-paths, show-extensions, show-hidden,
# developer-mode, clipboard-history, key-repeat, python-stubs,
# telemetry-optout, editor, config-dirs, package-caches, wsl,
# win11debloat.
#
# Explorer, registry, and environment settings, plus WSL and Win11Debloat.

## Explorer

# The context-menus step: each app's right-click entries, from the
# install-context.reg file its Scoop package ships.
function Register-ContextMenus {
    $apps = @($script:SetupConfig.ContextMenus | Where-Object { $_ })
    if (-not $apps) {
        Add-Result 'step' 'context-menus' 'Skipped' `
            'no apps in ContextMenus (setup.psd1)'
        return
    }

    foreach ($app in $apps) {
        $label = "context-menu:$app"
        if (-not (Test-ScoopApp $app)) {
            Add-Result 'step' $label 'Skipped' 'app not installed'
            continue
        }
        $reg = Join-Path (Get-AppDir $app) 'install-context.reg'
        if (-not (Test-Path -LiteralPath $reg)) {
            Add-Result 'step' $label 'FAILED' `
                'app has no install-context.reg'
            continue
        }
        # Scoop writes these for HKCU on per-user installs, so no admin is
        # needed. reg.exe prints its success message on stderr, so rely on
        # the exit code.
        $code = Invoke-Quiet "reg.exe import `"$reg`""
        if ($code -eq 0) {
            Add-Result 'step' $label 'Installed'
        } else {
            Add-Result 'step' $label 'FAILED' "reg import exited $code"
        }
    }
}

# Sets one of Explorer's Advanced options for <step>.
function Set-ExplorerOption([string]$Step, [string]$Name, [int]$Value) {
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'
    if (Set-UserRegValue $key $Name $Value) {
        $script:ExplorerChanged = $true
        Add-Result 'step' $Step 'Installed'
    } else {
        Add-Result 'step' $Step 'Already' 'already shown'
    }
}

function Show-FileExtensions {
    Set-ExplorerOption 'show-extensions' 'HideFileExt' 0
}

function Show-HiddenFiles {
    Set-ExplorerOption 'show-hidden' 'Hidden' 1
}

## System

function Enable-LongPaths {
    Set-MachineRegValue 'long-paths' `
        'HKLM:\SYSTEM\CurrentControlSet\Control\FileSystem' `
        'LongPathsEnabled' 1 | Out-Null
}

function Enable-DeveloperMode {
    Set-MachineRegValue 'developer-mode' `
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock' `
        'AllowDevelopmentWithoutDevLicense' 1 | Out-Null
}

function Enable-ClipboardHistory {
    $key = 'HKCU:\Software\Microsoft\Clipboard'
    if (Set-UserRegValue $key 'EnableClipboardHistory' 1) {
        Add-Result 'step' 'clipboard-history' 'Installed' 'Win+V'
    } else {
        Add-Result 'step' 'clipboard-history' 'Already' 'already on'
    }
}

# The shortest delay before a held key repeats, and the fastest repeat:
# both sliders at the right in Control Panel > Keyboard, as on the Mac.
# Windows stores them as text, not numbers, and reads them at sign-in.
function Set-KeyRepeat {
    $key = 'HKCU:\Control Panel\Keyboard'
    $want = [ordered]@{
        KeyboardDelay = '0'    # 0 (shortest) to 3
        KeyboardSpeed = '31'   # 0 to 31 (fastest)
    }
    $changed = @()
    foreach ($name in $want.Keys) {
        $current = (Get-ItemProperty -Path $key -Name $name `
            -ErrorAction SilentlyContinue).$name
        if ("$current" -eq $want[$name]) { continue }
        New-ItemProperty -Path $key -Name $name -Value $want[$name] `
            -PropertyType String -Force | Out-Null
        $changed += $name
    }
    if ($changed) {
        Add-Result 'step' 'key-repeat' 'Installed' `
            'shortest delay, fastest repeat; applies when you sign in'
    } else {
        Add-Result 'step' 'key-repeat' 'Already' 'already set'
    }
}

# The Microsoft Store's "app execution aliases" for python.exe and
# python3.exe open the Store instead of running mise's Python when they
# come first on PATH.
function Remove-PythonStubs {
    $dir = Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps'
    $removed = @()
    foreach ($name in 'python.exe', 'python3.exe') {
        $path = Join-Path $dir $name
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $item = Get-Item -LiteralPath $path -Force
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            Remove-Item -LiteralPath $path -Force
            $removed += $name
        }
    }
    if ($removed) {
        Add-Result 'step' 'python-stubs' 'Installed' `
            "removed $($removed -join ', ')"
    } else {
        Add-Result 'step' 'python-stubs' 'Already' 'no Store stubs present'
    }
}

## Environment

# Opt-outs the tools read themselves. DO_NOT_TRACK is a convention many
# tools share.
function Set-TelemetryOptOut {
    $vars = 'POWERSHELL_TELEMETRY_OPTOUT', 'DOTNET_CLI_TELEMETRY_OPTOUT',
        'NEXT_TELEMETRY_DISABLED', 'VCPKG_DISABLE_METRICS', 'DO_NOT_TRACK'
    $changed = @()
    foreach ($k in $vars) { if (Set-UserEnv $k '1') { $changed += $k } }
    if ($changed) {
        Add-Result 'step' 'telemetry-optout' 'Installed' `
            ($changed -join ', ')
    } else {
        Add-Result 'step' 'telemetry-optout' 'Already' 'already set'
    }
}

# EDITOR and VISUAL for every shell. git uses them too, unless
# core.editor is set.
function Set-DefaultEditor {
    $editor = $script:SetupConfig.Editor
    if (-not $editor) {
        Add-Result 'step' 'editor' 'Skipped' 'no Editor in setup.psd1'
        return
    }
    $changed = @()
    if (Set-UserEnv 'EDITOR' $editor) { $changed += 'EDITOR' }
    if (Set-UserEnv 'VISUAL' $editor) { $changed += 'VISUAL' }
    if ($changed) {
        Add-Result 'step' 'editor' 'Installed' `
            "$editor ($($changed -join ', '))"
    } else {
        Add-Result 'step' 'editor' 'Already' 'already set'
    }
}

# bat and eza read their config from ~/.config, where chezmoi puts it, as
# on the Mac; on Windows they'd look in AppData. bat (and delta, through
# bat's cache) only sees the Norde themes after a cache build.
function Set-ConfigDirs {
    $changed = @()
    foreach ($tool in 'bat', 'eza') {
        $name = $tool.ToUpper() + '_CONFIG_DIR'
        $dir = Join-Path $env:USERPROFILE ".config\$tool"
        if (Set-UserEnv $name $dir) { $changed += $name }
    }
    if (Get-Command bat -ErrorAction SilentlyContinue) {
        $code = Invoke-Quiet 'bat cache --build'
        if ($code -ne 0) {
            Add-Result 'step' 'config-dirs' 'FAILED' `
                "bat cache --build exited $code"
            return
        }
    }
    if ($changed) {
        Add-Result 'step' 'config-dirs' 'Installed' ($changed -join ', ')
    } else {
        Add-Result 'step' 'config-dirs' 'Already' 'already set'
    }
}

# Points the package managers' caches at one folder, ideally on a Dev
# Drive (Settings > System > Storage > Disks & volumes > Create Dev
# Drive). Dev Drives get Defender's performance mode, a safer choice than
# the defender-exclusion step.
function Set-PackageCaches {
    $root = $script:SetupConfig.PackageCaches
    if (-not $root) {
        Add-Result 'step' 'package-caches' 'FAILED' `
            ("needs a folder: set PackageCaches in setup.psd1, e.g. " +
                "PackageCaches = 'D:\caches'")
        return
    }
    $drive = Split-Path -Qualifier $root -ErrorAction SilentlyContinue
    if ($drive -and -not (Test-Path "$drive\")) {
        Add-Result 'step' 'package-caches' 'FAILED' `
            "drive $drive does not exist (create the Dev Drive first)"
        return
    }
    New-Item -ItemType Directory -Force -Path $root | Out-Null

    # Rust is left alone: rustup (from mise) manages CARGO_HOME and
    # RUSTUP_HOME.
    $vars = [ordered]@{
        'npm_config_cache' = Join-Path $root 'npm'
        'PIP_CACHE_DIR'    = Join-Path $root 'pip'
        'UV_CACHE_DIR'     = Join-Path $root 'uv'
        'GOMODCACHE'       = Join-Path $root 'go-mod'
        'NUGET_PACKAGES'   = Join-Path $root 'nuget'
    }
    $changed = @()
    foreach ($k in $vars.Keys) {
        if (Set-UserEnv $k $vars[$k]) { $changed += $k }
    }

    if (Get-Command scoop -ErrorAction SilentlyContinue) {
        $scoopCache = Join-Path $root 'scoop'
        if ((scoop config cache_path) -ne $scoopCache) {
            scoop config cache_path $scoopCache | Out-Null
            $changed += 'scoop cache_path'
        }
    }

    if ($changed) {
        Add-Result 'step' 'package-caches' 'Installed' ($changed -join ', ')
    } else {
        Add-Result 'step' 'package-caches' 'Already' 'already pointed there'
    }
}

## WSL and Win11Debloat

# WSL with no distro: Rancher Desktop and Docker Desktop bring their own.
# Add one later with: wsl --install -d Ubuntu
function Install-Wsl {
    if ((Invoke-Quiet 'wsl.exe --status') -eq 0) {
        Add-Result 'step' 'wsl' 'Already' 'already installed'
        return
    }
    $cmd = 'wsl.exe --install --no-distribution; ' +
        'if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }'
    if (Invoke-Elevated $cmd) {
        Add-Result 'step' 'wsl' 'Installed'
        $script:RebootReasons.Add('WSL')
    } else {
        Add-Result 'step' 'wsl' 'FAILED' 'wsl --install failed'
    }
}

# Runs once per set of options: change the options (or delete the marker
# file) to run it again, e.g. after a Windows feature update. Downloads the
# release pinned in setup.psd1 and checks its SHA-256 before running it as
# admin, instead of the quick-start command, which runs whatever the
# latest release is. Options: https://github.com/Raphire/Win11Debloat/wiki
function Invoke-Win11Debloat {
    $config = $script:SetupConfig
    $marker = Join-Path $StateDir 'win11debloat.done'
    # Its switches (-RunDefaults, -Silent, ...), as one command line.
    $options = (@($config.Win11Debloat) -join ' ').Trim()
    $stamp   = "options: $options"
    if ((Test-Path -LiteralPath $marker) -and
        ((Get-Content -LiteralPath $marker -TotalCount 1) -eq $stamp)) {
        Add-Result 'step' 'win11debloat' 'Already' `
            "already ran with these options (delete $marker to run it again)"
        return
    }

    $tag = $config.Win11DebloatRelease
    $sha = $config.Win11DebloatSha256
    if (-not $tag -or -not $sha) {
        Add-Result 'step' 'win11debloat' 'FAILED' `
            'set Win11DebloatRelease and Win11DebloatSha256 in setup.psd1'
        return
    }
    # Its folder keeps the Logs and Backups (registry backups) it writes.
    $work = Join-Path $StateDir 'win11debloat'
    $zip = "$work.zip"
    $url = 'https://github.com/Raphire/Win11Debloat/releases/download/' +
        "$tag/Win11Debloat.zip"
    try {
        New-Item -ItemType Directory -Force -Path $work | Out-Null
        Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing `
            -ErrorAction Stop
        if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash `
                -ne $sha) {
            Remove-Item -LiteralPath $zip -Force
            Add-Result 'step' 'win11debloat' 'FAILED' `
                "Win11Debloat $tag doesn't match Win11DebloatSha256"
            return
        }
        Get-ChildItem -Path (Join-Path $work '*') -Exclude 'Logs',
            'Backups' | Remove-Item -Recurse -Force
        Expand-Archive -LiteralPath $zip -DestinationPath $work -Force
        Remove-Item -LiteralPath $zip -Force
    } catch {
        Add-Result 'step' 'win11debloat' 'FAILED' `
            "couldn't download Win11Debloat ${tag}: $_"
        return
    }
    $main = Get-ChildItem -LiteralPath $work -Recurse -Filter `
        'Win11Debloat.ps1' | Select-Object -First 1
    if (-not $main) {
        Add-Result 'step' 'win11debloat' 'FAILED' `
            "no Win11Debloat.ps1 in the $tag release"
        return
    }
    # Windows PowerShell runs it; PowerShell 7's module folders can break
    # its module loading, as the quick-start launcher notes.
    $cmd = "`$env:PSModulePath = (`$env:PSModulePath -split ';' | " +
        "Where-Object { `$_ -like '*WindowsPowerShell*' }) -join ';'; " +
        "& $(ConvertTo-PSLiteral $main.FullName) $options"
    if (-not $options) {
        Write-Host '    Opening Win11Debloat; finish there to continue setup.'
    }

    if (Invoke-Elevated $cmd -Lenient) {
        New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
        $lines = @($stamp, (Get-Date -Format s))
        Set-Content -LiteralPath $marker -Value $lines -Encoding ASCII
        $detail = 'interactive'
        if ($options) { $detail = $options }
        Add-Result 'step' 'win11debloat' 'Installed' $detail
        if ($options -notmatch '-NoRestartExplorer') {
            $script:ExplorerRestarted = $true
        }
        $script:RebootReasons.Add('Win11Debloat')
    } else {
        Add-Result 'step' 'win11debloat' 'FAILED' `
            'Win11Debloat did not complete'
    }
}
