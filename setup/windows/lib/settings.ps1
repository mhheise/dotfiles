# Reads setup.psd1 and runs its steps.
#
# Each step maps to a function in steps/. They run in the order Steps
# lists them in setup.psd1, as STEPS does in the Mac's setup.conf.

$PostInstallSteps = @{
    'ssh-1password'     = 'Set-Ssh1Password'
    'git'               = 'Set-GitConfig'
    'mise'              = 'Install-MiseTools'
    'fish'              = 'Install-Fish'
    'context-menus'     = 'Register-ContextMenus'
    'long-paths'        = 'Enable-LongPaths'
    'show-extensions'   = 'Show-FileExtensions'
    'show-hidden'       = 'Show-HiddenFiles'
    'developer-mode'    = 'Enable-DeveloperMode'
    'clipboard-history' = 'Enable-ClipboardHistory'
    'python-stubs'      = 'Remove-PythonStubs'
    'telemetry-optout'  = 'Set-TelemetryOptOut'
    'editor'            = 'Set-DefaultEditor'
    'config-dirs'       = 'Set-ConfigDirs'
    'android'           = 'Set-AndroidSdk'
    'flutter'           = 'Set-FlutterConfig'
    'dev-folders'       = 'Copy-DevFolders'
    'fonts'             = 'Install-UserFonts'
    'mcp-servers'       = 'Register-McpServers'
    'claude-plugins'    = 'Install-ClaudePlugins'
    'package-caches'    = 'Set-PackageCaches'
    'npcap'             = 'Install-Npcap'
    'usbpcap'           = 'Install-UsbPcap'
    'wsl'               = 'Install-Wsl'
    'win11debloat'      = 'Invoke-Win11Debloat'
}

# The setup.psd1 key that holds each step's value, if it takes one.
$StepValueKeys = @{
    'mise'           = 'Mise'
    'context-menus'  = 'ContextMenus'
    'editor'         = 'Editor'
    'package-caches' = 'PackageCaches'
    'win11debloat'   = 'Win11Debloat'
}

$StateDir = Join-Path $env:USERPROFILE '.setup-state'
$script:ExplorerChanged = $false
$script:ExplorerRestarted = $false

# Reads setup.psd1 into $List: Settings (step name -> value, in run
# order), Mise, and Manual (name -> URL, sorted by name). Steps with
# settings of their own (dev-folders, fonts, mcp-servers, claude-plugins)
# read them from $script:SetupConfig, the whole file.
function Read-SetupConfig([string]$Path, $List) {
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Setup config not found: $Path"
    }
    $config = Import-PowerShellDataFile -LiteralPath $Path
    $script:SetupConfig = $config

    $settings = [ordered]@{}
    foreach ($step in @($config.Steps)) {
        $name = "$step".ToLower()
        $value = ''
        $key = $StepValueKeys[$name]
        if ($key -and $config.ContainsKey($key)) {
            $value = (@($config[$key]) -join ' ').Trim()
        }
        $settings[$name] = $value
    }

    $manual = [ordered]@{}
    if ($config.Manual) {
        foreach ($k in ($config.Manual.Keys | Sort-Object)) {
            $manual[$k] = $config.Manual[$k]
        }
    }

    $List | Add-Member -NotePropertyName Settings -NotePropertyValue $settings
    $List | Add-Member -NotePropertyName Mise `
        -NotePropertyValue @($config.Mise | Where-Object { $_ })
    $List | Add-Member -NotePropertyName Manual -NotePropertyValue $manual
}

# Runs each step in the order setup.psd1 lists them, recording a result
# for every one.
function Invoke-PostInstall($Settings) {
    Write-Step 'Settings'

    foreach ($name in $Settings.Keys) {
        if ($SetupSteps -contains $name) { continue }
        if (-not $PostInstallSteps.ContainsKey($name)) {
            $known = @($PostInstallSteps.Keys) + $SetupSteps | Sort-Object
            Add-Result 'setting' $name 'FAILED' `
                "unknown step (known: $($known -join ', '))"
            continue
        }
        Write-Host "  $name"
        try {
            & $PostInstallSteps[$name] $Settings[$name]
        } catch {
            Add-Result 'setting' $name 'FAILED' "$_"
        }
    }

    if ($script:ExplorerChanged -and -not $script:ExplorerRestarted) {
        # Explorer restarts itself; this applies its settings now.
        Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
    }
}

# The entry point from setup.ps1.
function Invoke-PostInstallSection($List) {
    $wanted = @($List.Settings.Keys |
        Where-Object { $SetupSteps -notcontains $_ })
    if ($wanted.Count -eq 0) { return }
    Invoke-PostInstall $List.Settings
}
