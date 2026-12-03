# Steps: mise, fish.
#
# Runtimes and CLIs through mise, and fish on MSYS2. The shell config
# files themselves (config.fish, the PowerShell profiles) come from
# chezmoi.

## MSYS2

# Runs a bash command in Scoop's MSYS2 (UCRT64). Returns $true on success.
function Invoke-Msys2([string]$Command) {
    $bash = Join-Path (Get-AppDir 'main/msys2') 'usr\bin\bash.exe'
    if (-not (Test-Path -LiteralPath $bash)) { return $false }
    $saved = $env:MSYSTEM, $env:CHERE_INVOKING
    $env:MSYSTEM = 'UCRT64'; $env:CHERE_INVOKING = '1'
    try {
        # Out-Host keeps the output out of the return value.
        & $bash -lc $Command | Out-Host
        return ($LASTEXITCODE -eq 0)
    } finally {
        $env:MSYSTEM, $env:CHERE_INVOKING = $saved
    }
}

## mise

# The mise step: installs the global tools listed in
# ~\.config\mise\conf.d\dotfiles.toml (from chezmoi).
function Install-MiseTools {
    if (-not (Get-Command mise -ErrorAction SilentlyContinue)) {
        Add-Result 'step' 'mise' 'FAILED' 'needs main/mise'
        return
    }
    $done = @()

    # Shims (real .exe files on Windows) on the user PATH, so editors,
    # fish, cmd, and GUI apps find mise's tools. PowerShell 7 also runs
    # 'mise activate' from its profile.
    if (Add-UserPathEntry '%LOCALAPPDATA%\mise\shims') {
        $done += 'shims on user PATH'
    }

    # 'mise install' installs what's missing, in parallel. It runs from
    # the home folder so no project's mise.toml joins in.
    $before = (mise ls --global --json 2>$null | Out-String)
    Push-Location $env:USERPROFILE
    try {
        Write-Host '    mise install'
        & mise install --yes
        $ok = ($LASTEXITCODE -eq 0)
    } finally {
        Pop-Location
    }
    if (-not $ok) {
        Add-Result 'step' 'mise' 'FAILED' `
            "mise install exited $LASTEXITCODE; see log"
        return
    }
    $after = (mise ls --global --json 2>$null | Out-String)
    if ($after -ne $before) { $done += 'tools installed' }

    # Setup used to write the tools into config.toml, where they'd still
    # override the repo's list.
    $old = Join-Path $env:USERPROFILE '.config\mise\config.toml'
    if ((Test-Path -LiteralPath $old) -and
        (Select-String -LiteralPath $old -Pattern '^\[tools\]' -Quiet)) {
        $script:Reminders.Add('~\.config\mise\config.toml has a [tools] ' +
            "list, which overrides the repo's conf.d\dotfiles.toml. Keep " +
            'only the tools this PC needs differently.')
    }

    if ($done) {
        Add-Result 'step' 'mise' 'Installed' ($done -join '; ')
    } else {
        Add-Result 'step' 'mise' 'Already' 'tools already installed'
    }
}

## fish

# The fish step. fish has no native Windows build, so it runs on MSYS2
# (the official, signed msys/fish package). Scoop installs MSYS2; pacman
# then owns what's inside it.
function Install-Fish {
    if (-not (Test-ScoopApp 'main/msys2')) {
        Add-Result 'step' 'fish' 'FAILED' 'needs main/msys2'
        return
    }
    # ...\apps\msys2\current, a path that stays the same across updates.
    $root = Get-AppDir 'main/msys2'
    $fish = Join-Path $root 'usr\bin\fish.exe'
    $done = @()
    $pluginNote = ''

    # 1. Use the Windows profile folder as the MSYS2 home, so ~ is the
    #    same in fish and PowerShell (one .ssh, .config, .gitconfig).
    $nss = Join-Path $root 'etc\nsswitch.conf'
    if (Test-Path -LiteralPath $nss) {
        $text = [IO.File]::ReadAllText($nss)
        if ($text -notmatch '(?m)^db_home:\s*windows\s*$') {
            if ($text -match '(?m)^db_home:') {
                $text = $text -replace '(?m)^db_home:.*$', 'db_home: windows'
            } else {
                $text = $text.TrimEnd() + "`ndb_home: windows`n"
            }
            Set-FileText $nss $text | Out-Null
            $done += 'home = Windows profile'
        }
    }

    # 2. fish, plus MSYS2-native tools for it. Scoop's Windows builds work
    #    in PowerShell, but inside fish they hand back C:\ paths; these
    #    understand /c/... paths, and come first on fish's PATH.
    if (-not (Test-Path -LiteralPath $fish)) {
        Write-Host ('    Setting up MSYS2 and installing fish (a few ' +
            'minutes)...')
        # The first login sets up the keyring and home folder.
        Invoke-Msys2 'true' | Out-Null
        # The first update does the core and may end the shell early; the
        # second finishes the rest.
        Invoke-Msys2 'pacman -Syu --noconfirm' | Out-Null
        Invoke-Msys2 'pacman -Syu --noconfirm' | Out-Null
        $ucrt = 'mingw-w64-ucrt-x86_64'
        Invoke-Msys2 ("pacman -S --needed --noconfirm fish " +
            "$ucrt-starship $ucrt-zoxide $ucrt-fzf") | Out-Null
        if (-not (Test-Path -LiteralPath $fish)) {
            Add-Result 'step' 'fish' 'FAILED' `
                'pacman did not install fish; see log'
            return
        }
        $done += 'fish'
    }

    # Each MSYS2 package, and a file that shows it's installed. Missing
    # ones are installed together; --needed skips the rest.
    $ucrt = 'mingw-w64-ucrt-x86_64'
    $packages = [ordered]@{
        "$ucrt-atuin"    = 'ucrt64\bin\atuin.exe'      # shell history
        "$ucrt-fzf"      = 'ucrt64\bin\fzf.exe'
        "$ucrt-starship" = 'ucrt64\bin\starship.exe'
        "$ucrt-zoxide"   = 'ucrt64\bin\zoxide.exe'
        'procps-ng'      = 'usr\bin\watch.exe'         # watch
        'pv'             = 'usr\bin\pv.exe'            # pipe progress
    }
    $missing = @($packages.Keys | Where-Object {
        -not (Test-Path -LiteralPath (Join-Path $root $packages[$_]))
    })
    if ($missing) {
        $cmd = "pacman -S --needed --noconfirm $($missing -join ' ')"
        if (Invoke-Msys2 $cmd) {
            $done += ($missing -replace "^$ucrt-", '') -join ', '
        } else {
            Add-Result 'step' 'fish' 'FAILED' `
                "pacman couldn't install: $($missing -join ' ')"
            return
        }
    }

    # fisher, then the plugins in ~/.config/fish/fish_plugins (chezmoi).
    # fisher goes in MSYS2's own fish folder, as Homebrew's does on the
    # Mac, so 'fisher update' never has to add itself to fish_plugins.
    # It's pinned to a release, and replaced when the pin changes.
    # renovate: datasource=github-tags depName=jorgebucaran/fisher
    $fisherVersion = '4.4.8'
    $fisherFile = Join-Path $root `
        'usr\share\fish\vendor_functions.d\fisher.fish'
    $current = (Test-Path -LiteralPath $fisherFile) -and
        (Select-String -LiteralPath $fisherFile -Quiet -SimpleMatch `
            "fisher_version $fisherVersion")
    if (-not $current) {
        $url = 'https://raw.githubusercontent.com/jorgebucaran/fisher/' +
            "$fisherVersion/functions/fisher.fish"
        if (Invoke-Msys2 ("curl -fsSL $url -o " +
            '/usr/share/fish/vendor_functions.d/fisher.fish')) {
            $done += 'fisher'
        }
    }
    # fisher downloads every plugin again on each update, so it runs only
    # when the list has changed since the last time it worked; -Update
    # updates them regardless.
    $plugins = Join-Path $env:USERPROFILE '.config\fish\fish_plugins'
    $marker = Join-Path $StateDir 'fish_plugins.sha256'
    if ((Test-Path -LiteralPath $fisherFile) -and
        (Test-Path -LiteralPath $plugins)) {
        $sum = (Get-FileHash -LiteralPath $plugins -Algorithm SHA256).Hash
        $last = if (Test-Path -LiteralPath $marker) {
            (Get-Content -LiteralPath $marker -Raw).Trim()
        } else { '' }
        if ($sum -eq $last) {
            $pluginNote = '; fish plugins up to date'
        } elseif (Invoke-Msys2 "fish -c 'fisher update' >/dev/null") {
            $null = New-Item -ItemType Directory -Force -Path $StateDir
            Set-Content -LiteralPath $marker -Value $sum
            $count = @(Get-Content -LiteralPath $plugins |
                Where-Object { $_ -and $_ -notmatch '^#' }).Count
            $pluginNote = "; $count fish plugins updated"
        }
    }

    # 3. Hold MSYS2 in Scoop. A Scoop update unpacks a fresh MSYS2 into a
    #    new version folder, which would drop everything pacman installed.
    #    'setup.ps1 -Update' runs 'pacman -Syu' instead.
    $info = Join-Path $root 'install.json'
    $held = $false
    if (Test-Path -LiteralPath $info) {
        try {
            $held = [bool](Get-Content -LiteralPath $info -Raw |
                ConvertFrom-Json).hold
        } catch { }
    }
    if (-not $held) {
        scoop hold msys2 | Out-Null
        $done += 'scoop hold msys2'
    }

    # 4. A Windows Terminal profile, through a fragment file so
    #    settings.json is never edited. -full-path keeps the Windows PATH,
    #    so Scoop's tools (git, gh...) work in fish.
    $fragment = Join-Path $env:LOCALAPPDATA `
        'Microsoft\Windows Terminal\Fragments\setup.ps1\fish.json'
    $shell = Join-Path $root 'msys2_shell.cmd'
    $wtProfile = [ordered]@{
        name              = 'fish'
        commandline       = ("`"$shell`" -defterm -here -no-start " +
            "-ucrt64 -full-path -shell fish")
        icon              = (Join-Path $root 'ucrt64.ico')
        startingDirectory = '%USERPROFILE%'
        font              = [ordered]@{ face = 'Lilex Nerd Font Mono' }
    }
    $json = [ordered]@{ profiles = @($wtProfile) } | ConvertTo-Json -Depth 5
    if (Set-FileText $fragment $json) {
        $done += 'Windows Terminal profile'
        $script:Reminders.Add('Make fish the default: Windows Terminal > ' +
            'Settings > Startup > Default profile > fish.')
        $script:Reminders.Add('Set the font of your other Windows ' +
            'Terminal profiles to "Lilex Nerd Font Mono", so starship ' +
            'and Terminal-Icons show their icons.')
    }

    # Atuin syncs history only once you're logged in (its session file).
    $atuin = Join-Path $root 'ucrt64\bin\atuin.exe'
    $session = Join-Path $env:USERPROFILE '.local\share\atuin\session'
    if ((Test-Path -LiteralPath $atuin) -and
        -not (Test-Path -LiteralPath $session)) {
        $script:Reminders.Add("Atuin: in fish, run 'atuin login -u " +
            "<username>' with the key saved in your password manager, " +
            "then 'atuin sync'.")
    }

    if ($done) {
        Add-Result 'step' 'fish' 'Installed' `
            (($done -join ', ') + $pluginNote)
    } else {
        Add-Result 'step' 'fish' 'Already' "already set up$pluginNote"
    }
}
