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
        'mise'               # tools in ~\.config\mise\conf.d; shims on PATH
        'vite-plus'          # Vite+'s global vp command (node stays with mise)
        'fish'               # fish on MSYS2, plus a Windows Terminal profile
        'context-menus'      # right-click entries for ContextMenus below
        'long-paths'         # (admin) lift the 260-character path limit
        'show-extensions'    # show file extensions in Explorer
        'show-hidden'        # show hidden files in Explorer
        'developer-mode'     # (admin) symlinks without admin, sideloading
        'clipboard-history'  # Win+V clipboard history
        'key-repeat'         # shortest key repeat delay, fastest repeat
        'python-stubs'       # remove the Store's python.exe aliases
        'telemetry-optout'   # opt-out variables, plus DO_NOT_TRACK
        'editor'             # EDITOR and VISUAL (git uses them too)
        'config-dirs'        # bat and eza read ~/.config, as on the Mac
        'android'            # Android SDK: command-line tools, adb, platform
        'flutter'            # analytics off, then flutter doctor
        'dev-folders'        # Proton Drive copies, Norde clone, reminders
        'fonts'              # installs the fonts in FontsDir (Proton Drive)
        'mcp-servers'        # registers McpServers below with Claude Code
        'claude-plugins'     # installs ClaudePlugins below in Claude Code
        # 'package-caches'   # package caches on a Dev Drive (PackageCaches)
        'npcap'              # (admin) Wireshark's capture driver
        # 'usbpcap'          # (admin, restart) USB capture in Wireshark
        'wsl'                # (admin, restart) Linux; Rancher Desktop needs it
        'win11debloat'       # (admin) privacy and cleanup (Win11Debloat)

        # At the end
        'cleanup'            # remove old app versions and the download cache
    )

    ## Values for the steps above

    # Android SDK packages (android step), in %LOCALAPPDATA%\Android\Sdk.
    # Gradle fetches what else a project needs. The same list as
    # ANDROID_PACKAGES in setup/macos/setup.conf; change both. Keep the
    # platform at the API level Flutter compiles against.
    AndroidPackages = @(
        'build-tools/36.1.0'     # newest stable 36.x
        'platform-tools'         # adb and fastboot
        'platforms/android-36'   # Flutter 3.50's compileSdk
    )

    # Scoop apps whose right-click entries to add (per-user, no admin).
    ContextMenus = @(
        '7zip'
        'everything'
        'notepadplusplus'
        'sublime-text'
    )

    # hx-auto (~\.local\bin, from chezmoi) starts Helix (hx) with the
    # light or dark Norde theme, whichever matches Windows' app mode.
    Editor = 'hx-auto'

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
    # The Win11Debloat release setup runs, and its Win11Debloat.zip's
    # SHA-256 (setup checks it before running anything). Renovate bumps
    # both together.
    # renovate: datasource=github-release-attachments depName=Raphire/Win11Debloat
    Win11DebloatRelease = '2026.10.30'
    Win11DebloatSha256 = '6830bf501d2740c3317133ac0ecdc2a3ab80ed7f6c83e7f0f20dc66afbf758a7'

    ## Developer folders and fonts (dev-folders and fonts steps). Zed
    #  installs dev extensions from these folders. Private things that
    #  can't go in git (paid extensions, licensed fonts...) live in Proton
    #  Drive under ProtonDev, laid out like CodeDir:
    #    Proton Drive\Developer\extensions\flow-icons-zed
    #      ->  ~\Developer\extensions\flow-icons-zed
    #  The setup copies each folder that's missing locally; it never
    #  overwrites. It finds Proton Drive itself; set ProtonDrive to the
    #  folder that holds ProtonDev if it can't.
    #  run_onchange_after_windows-setup.ps1.tmpl also looks for a folder
    #  named Developer, to rerun setup when one syncs; change it there too.
    CodeDir     = '~\Developer'
    NordeRepo   = 'https://github.com/mhheise/norde.git'
    ProtonDev   = 'Developer'
    ProtonDrive = ''
    # Font files here (.otf, .ttf, and collections) are installed for your
    # user. Put them in Proton Drive under Developer\fonts\<name>.
    FontsDir    = '~\Developer\fonts'

    ## MCP servers for Claude Code, added at user scope (every project).
    #    name|http|URL          a hosted server; most sign in with /mcp
    #    name|http|URL|helper   helper prints the auth headers as JSON, so
    #                           no token is stored in ~\.claude.json
    #    name|stdio|command     a local program ("quote" paths with spaces)
    #  Servers already registered are left alone, except that an npx
    #  server is registered again when its pinned version changes
    #  (Renovate bumps the package@version pins). The Mac's list in
    #  setup.conf, minus its Mac-only apps (Device MCP, Proxyman, Xcode);
    #  change both.
    McpServers = @(
        # Inspect and drive your running Chrome (144+). Turn on remote
        # debugging at chrome://inspect/#remote-debugging; Chrome asks
        # before connecting.
        'chrome-devtools|stdio|npx chrome-devtools-mcp@1.14.0 --autoConnect'
        # Cloudflare API, docs, and Workers in one server.
        'cloudflare|http|https://mcp.cloudflare.com/mcp'
        # Current library docs.
        'context7|http|https://mcp.context7.com/mcp'
        # Repos, PRs, issues, Actions. A fine-grained token from
        # 1Password; Claude Code runs the helper through Git Bash.
        'github|http|https://api.githubcopilot.com/mcp|~/.local/bin/github-mcp-headers'
        # Issues, projects, and cycles in Linear.
        'linear|http|https://mcp.linear.app/mcp'
        # A real browser for testing web apps (npx comes from node in mise).
        'playwright|stdio|npx @playwright/mcp@0.0.86'
        # Errors, issues, and traces from Sentry.
        'sentry|http|https://mcp.sentry.dev/mcp'
    )

    ## Claude Code plugins, installed at user scope, the same as the Mac's
    #  in setup.conf; change both.
    #    plugin@marketplace|owner/repo#ref  the marketplace (a GitHub
    #                                       repo) is added first if it's
    #                                       new, pinned to ref (a tag or
    #                                       commit)
    #    plugin@claude-plugins-official     from the built-in marketplace
    #  Plugins already installed are left alone. A marketplace pinned to a
    #  different ref is removed and added again (Renovate bumps the refs).
    ClaudePlugins = @(
        # Branded diagrams (architecture, flowcharts, charts) as HTML,
        # SVG, PNG.
        'diagram-design@diagram-design|cathrynlavery/diagram-design#795eec47fd376e5dda0b9e056a49520060cd2f13'
        # Knowledge graph of a codebase (/graphify). Runs through uvx (uv
        # from mise). Its hooks check every Read, Glob, Grep, and Bash
        # call against the graph, in every project.
        'graphify@graphify|Graphify-Labs/graphify#v0.9.123'
        # Frontend design vocabulary: /impeccable polish, critique, audit,
        # and more. Its engine downloads once into ~\.impeccable\bin.
        'impeccable@impeccable|pbakaus/impeccable#skill-v4.12.0'
        # Skills for planning, TDD, debugging, and code review workflows.
        'superpowers@claude-plugins-official'
    )

    ## Apps with no Scoop or winget package. If no installed app's name
    #  starts with the name, setup opens the URL and lists it in the
    #  summary.
    Manual = @{
        # Cleanup, app removal, disk use, system status (paid).
        'Mole'       = 'https://mole.fit/windows'
        # 'NVIDIA app' = 'https://www.nvidia.com/en-us/software/nvidia-app/'
    }
}
