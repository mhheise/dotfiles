# Settings for setup.ps1: the steps it runs, the mise tools, and apps to
# download by hand. Packages are in packages.txt.
#
#  This is a PowerShell data file: lists are @( ... ) with one item per
#  line, and "# " in front of a line turns it off.
@{
    ## Steps, in run order. ssh-1password comes before git (git reads the
    #  keys 1Password offers), and win11debloat goes last (it restarts
    #  Explorer).
    Steps = @(
        # Before installs. Excludes the Scoop folder from Defender's
        # real-time scanning (admin): much faster installs, but files there
        # aren't scanned as they're written. package-caches on a Dev Drive
        # is safer.
        # 'defender-exclusion'

        # After installs
        'ssh-1password'      # SSH via 1Password; Windows' ssh-agent off
        'git'                # Windows git settings, signing via 1Password
        'mise'               # Mise below; shims on your user PATH
        'fish'               # fish on MSYS2, plus a Windows Terminal profile
        'context-menus'      # right-click entries for ContextMenus below
        'long-paths'         # (admin) lift the 260-character path limit
        'show-extensions'    # show file extensions in Explorer
        'show-hidden'        # show hidden files in Explorer
        'developer-mode'     # (admin) symlinks without admin, sideloading
        'clipboard-history'  # Win+V clipboard history
        'python-stubs'       # remove the Store's python.exe aliases
        'telemetry-optout'   # opt-out variables, plus DO_NOT_TRACK
        'editor'             # EDITOR and VISUAL (git uses them too)
        # 'package-caches'   # package caches on a Dev Drive (PackageCaches)
        'npcap'              # (admin) Wireshark's capture driver
        # 'usbpcap'          # (admin, restart) USB capture in Wireshark
        'wsl'                # (admin, restart) Linux; Rancher Desktop needs it
        'win11debloat'       # (admin) privacy and cleanup (Win11Debloat)

        # At the end
        'cleanup'            # remove old app versions and the download cache
    )

    ## mise: global runtimes and CLIs, the same as the Mac's MISE_TOOLS
    #  plus neonctl (no Scoop package). Projects pin their own in mise.toml.
    #  Others you can add: zig zls dart elixir erlang rebar elixir-ls ghcup
    #  stack (Haskell: ghcup, then 'ghcup install ghc hls').
    Mise = @(
        'node@lts'           # JavaScript runtime; npx runs MCP servers
        'pnpm@latest'        # fast, disk-efficient Node package manager
        'bun@latest'         # JS runtime, bundler, test runner
        'deno@latest'        # TypeScript runtime with its own tooling
        'python@3.14'        # Python; projects pin their own
        'uv@latest'          # Python packages and venvs; uvx runs tools
        'ruby@4'             # Ruby 4.x for scripts and gems
        'go@latest'          # Go toolchain
        'rust@stable'        # via rustup; links with the VS Build Tools
        'java@temurin-21'    # JDK for Gradle and Android (lags new Javas)
        'kotlin@latest'      # kotlinc for scripts; Gradle brings its own
        'flutter@latest'     # Flutter + Dart
        'gleam@latest'       # typed functional language on the Erlang VM
        # Lints OpenTofu and Terraform files.
        'aqua:terraform-linters/tflint@latest'
        'playwright@latest'  # browser automation
        'wrangler@latest'    # Cloudflare Workers, Pages, R2
        'sentry@latest'      # sentry-cli: releases, source maps
        'npm:neonctl@latest' # Neon serverless Postgres CLI
    )

    ## Values for the steps above

    # Scoop apps whose right-click entries to add (per-user, no admin).
    ContextMenus = @(
        '7zip'
        'everything'
        'notepadplusplus'
        'sublime-text'
    )

    Editor = 'hx'

    # A folder for npm, pip, uv, Go, NuGet, and Scoop caches, ideally on a
    # Dev Drive. Create the drive first: Settings > System > Storage >
    # Disks & volumes.
    PackageCaches = 'D:\caches'

    # Win11Debloat's options. Its defaults already cover the usual privacy
    # items: telemetry, Bing, Copilot, and Recall in search, suggestions,
    # Edge ads, and widgets. It reruns only when the options change. An
    # empty list opens its window, so you choose. All options:
    # github.com/Raphire/Win11Debloat/wiki
    Win11Debloat = @(
        '-RunDefaults'              # defaults, removing the default apps
        # '-RunDefaultsLite'        # defaults that keep the default apps
        '-EnableEndTask'            # End Task on the taskbar
        '-PreventUpdateAutoReboot'  # no update restarts mid-build
        '-DisableFastStartup'       # real shutdowns (helps dual boot)
        # '-EnableWindowsSandbox'   # Windows Sandbox (Pro only)
        '-CreateRestorePoint'
        '-Silent'
    )

    ## Apps with no Scoop or winget package. If no installed app's name
    #  starts with the name, setup opens the URL and lists it in the
    #  summary.
    Manual = @{
        # Cleanup, app removal, disk use, system status (paid).
        'Mole'       = 'https://mole.fit/windows'
        'Linear'     = 'https://linear.app/download'   # issue tracking
        # 'NVIDIA app' = 'https://www.nvidia.com/en-us/software/nvidia-app/'
        'Remarkable' = 'https://my.remarkable.com/device/desktop'
    }
}
