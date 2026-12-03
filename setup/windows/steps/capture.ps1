# Steps: npcap, usbpcap.
#
# Capture drivers for Wireshark. Their installers open mid-run.

## npcap

# Packet capture for Wireshark (and nmap's raw scans). Wireshark's Scoop
# package ships the installer but can't run it: the free edition of Npcap
# has no silent mode, so its installer window opens here.
function Install-Npcap([string]$Value) {
    $service = 'HKLM:\SYSTEM\CurrentControlSet\Services\npcap'
    if (Test-Path $service) {
        Add-Result 'setting' 'npcap' 'Already' 'already installed'
        return
    }
    if (-not (Test-ScoopApp 'extras/wireshark')) {
        Add-Result 'setting' 'npcap' 'FAILED' `
            'needs extras/wireshark, which bundles the installer'
        return
    }
    $wireshark = Get-AppDir 'extras/wireshark'
    $installer = Join-Path $wireshark 'npcap-installer.exe'
    if (-not (Test-Path -LiteralPath $installer)) {
        Add-Result 'setting' 'npcap' 'FAILED' "installer not found: $installer"
        return
    }
    Write-Host ('    Opening the Npcap installer; the defaults are fine. ' +
        'Setup continues when it closes.')
    Invoke-ElevatedInstaller $installer | Out-Null
    if (Test-Path $service) {
        Add-Result 'setting' 'npcap' 'Installed'
    } else {
        Add-Result 'setting' 'npcap' 'FAILED' `
            'Npcap not found after the installer closed (cancelled?)'
    }
}

## usbpcap

# USB capture for Wireshark: installs the driver, then links USBPcapCMD.exe
# into Wireshark's extcap folder. That folder is in Scoop's persisted Data
# folder, so the link survives Wireshark updates.
function Install-UsbPcap([string]$Value) {
    if (-not (Test-ScoopApp 'extras/wireshark')) {
        Add-Result 'setting' 'usbpcap' 'FAILED' `
            'needs extras/wireshark, which bundles the installer'
        return
    }
    $dir = Get-AppDir 'extras/wireshark'
    $driverKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\USBPcap'
    $done = @()

    if (-not (Test-Path $driverKey)) {
        $installer = Join-Path $dir 'USBPcap-installer.exe'
        if (-not (Test-Path -LiteralPath $installer)) {
            Add-Result 'setting' 'usbpcap' 'FAILED' `
                "installer not found: $installer"
            return
        }
        Write-Host ('    Opening the USBPcap installer. Setup continues ' +
            'when it closes.')
        Invoke-ElevatedInstaller $installer | Out-Null
        if (-not (Test-Path $driverKey)) {
            Add-Result 'setting' 'usbpcap' 'FAILED' `
                'USBPcap not found after the installer closed (cancelled?)'
            return
        }
        $done += 'driver installed'
        $script:RebootReasons.Add('USBPcap driver')
    }

    # The link is what Scoop's enable-usbpcap.ps1 creates; making it here
    # works on Windows PowerShell 5.1 too. The installed path comes from
    # USBPcap's uninstall entry.
    $link = Join-Path $dir 'Data\extcap\USBPcapCMD.exe'
    $src = $null
    $uninstallKey =
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\USBPcap'
    try {
        $uninst = (Get-ItemPropertyValue $uninstallKey `
            -Name 'UninstallString' -ErrorAction Stop).Trim('"')
        $src = Join-Path (Split-Path $uninst) 'USBPcapCMD.exe'
    } catch { }
    if (-not $src -or -not (Test-Path -LiteralPath $src)) {
        $src = Join-Path $env:ProgramFiles 'USBPcap\USBPcapCMD.exe'
    }
    if (-not (Test-Path -LiteralPath $src)) {
        Add-Result 'setting' 'usbpcap' 'FAILED' `
            'USBPcapCMD.exe not found (restart, then run setup.ps1 again)'
        return
    }

    $current = $null
    if (Test-Path -LiteralPath $link) {
        $current = (Get-Item -LiteralPath $link -Force).Target
    }
    if (@($current) -notcontains $src) {
        New-Item -ItemType Directory -Force -Path (Split-Path $link) | Out-Null
        try {
            # Symlinks without admin need Developer Mode; otherwise elevate.
            New-Item -ItemType SymbolicLink -Force -Path $link -Value $src `
                -ErrorAction Stop | Out-Null
        } catch {
            $cmd = 'New-Item -ItemType SymbolicLink -Force -Path ' +
                "$(ConvertTo-PSLiteral $link) -Value " +
                "$(ConvertTo-PSLiteral $src) | Out-Null"
            if (-not (Invoke-Elevated $cmd)) {
                Add-Result 'setting' 'usbpcap' 'FAILED' `
                    'could not create the extcap link'
                return
            }
        }
        $done += 'linked into extcap'
    }

    if ($done) {
        Add-Result 'setting' 'usbpcap' 'Installed' ($done -join ', ')
    } else {
        Add-Result 'setting' 'usbpcap' 'Already' 'already installed and linked'
    }
}
