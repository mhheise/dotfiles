# Reads setup.psd1 and runs its steps.
#
# Each step maps to a function in steps/. They run in the order Steps
# lists them in setup.psd1, as STEPS does in the Mac's setup.conf.

# Each step's function. defender-exclusion and cleanup run from the
# Scoop step instead (see $ScoopSteps in setup.ps1).
$StepFunctions = @{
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

$StateDir = Join-Path $env:USERPROFILE '.setup-state'
$script:ExplorerChanged = $false
$script:ExplorerRestarted = $false

# Reads setup.psd1 into $List: Steps (names, in run order), Mise, and
# Manual (name -> URL, sorted by name). Each step reads its own values
# from $script:SetupConfig, the whole file.
function Read-SetupConfig([string]$Path, $List) {
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Setup config not found: $Path"
    }
    $config = Import-PowerShellDataFile -LiteralPath $Path
    $script:SetupConfig = $config

    $manual = [ordered]@{}
    if ($config.Manual) {
        foreach ($k in ($config.Manual.Keys | Sort-Object)) {
            $manual[$k] = $config.Manual[$k]
        }
    }

    $steps = @($config.Steps | Where-Object { $_ } |
        ForEach-Object { "$_".ToLower() })
    $List | Add-Member -NotePropertyName Steps -NotePropertyValue $steps
    $List | Add-Member -NotePropertyName Mise `
        -NotePropertyValue @($config.Mise | Where-Object { $_ })
    $List | Add-Member -NotePropertyName Manual -NotePropertyValue $manual
}

# Runs each step in the order setup.psd1 lists them, recording a result
# for every one.
function Invoke-Steps($List) {
    $steps = @($List.Steps | Where-Object { $ScoopSteps -notcontains $_ })
    if ($steps.Count -eq 0) { return }
    Write-Step 'Steps'

    foreach ($name in $steps) {
        if (-not $StepFunctions.ContainsKey($name)) {
            $known = @($StepFunctions.Keys) + $ScoopSteps | Sort-Object
            Add-Result 'step' $name 'FAILED' `
                "unknown step (known: $($known -join ', '))"
            continue
        }
        Write-Host "  $name"
        try {
            & $StepFunctions[$name]
        } catch {
            Add-Result 'step' $name 'FAILED' "$_"
        }
    }

    if ($script:ExplorerChanged -and -not $script:ExplorerRestarted) {
        # Explorer restarts itself; this applies its settings now.
        Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
    }
}
