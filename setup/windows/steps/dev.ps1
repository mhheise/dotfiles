# Steps: android, flutter.
#
# Finishing touches for the Android SDK and Flutter, the same as the Mac's
# android and flutter steps.

## android

# The SDK folder Android Studio and Flutter look in.
function Get-AndroidSdk { Join-Path $env:LOCALAPPDATA 'Android\Sdk' }

# Whether the SDK has its own adb. The Scoop step then skips main/adb,
# so there's one adb (flutter doctor warns about two).
function Test-SdkAdb {
    $adb = Join-Path (Get-AndroidSdk) 'platform-tools\adb.exe'
    Test-Path -LiteralPath $adb
}

# Installs the Android SDK without Android Studio's setup wizard, the
# same as the Mac's android step: the command-line tools (Flutter wants
# them, and they bring the SDK's own android command) and AndroidPackages
# from setup.psd1. A package's name is also its folder in the SDK.
function Set-AndroidSdk {
    $sdk = Get-AndroidSdk
    if (-not (Test-ScoopApp 'extras/android-studio')) {
        Add-Result 'step' 'android' 'Skipped' `
            "Android Studio isn't installed (Android group)"
        return
    }
    $done = @()
    $packages = @('cmdline-tools/latest') +
        @($script:SetupConfig.AndroidPackages | Where-Object { $_ })
    $missing = @($packages | Where-Object {
        -not (Test-Path -LiteralPath (Join-Path $sdk $_)) })

    if ($missing) {
        $cli = Join-Path $sdk 'cmdline-tools\latest\bin\android.exe'
        $added = $false
        if (-not (Test-Path -LiteralPath $cli)) {
            # A new SDK: Scoop's android-cli installs it, then comes off
            # again if setup added it. While installed, it points
            # ANDROID_HOME and PATH at an SDK of its own.
            if (-not (Test-ScoopApp 'main/android-cli')) {
                scoop install main/android-cli *> $null
                $added = $true
            }
            $cli = Join-Path (Get-AppDir 'main/android-cli') 'android-cli.exe'
        }
        Write-Host "    Installing into ${sdk}: $($missing -join ' ')"
        # Its progress bars only show if something goes wrong. It exits 0
        # even when a package isn't found, so check the folders instead.
        $out = @(& $cli "--sdk=$sdk" sdk install @missing 2>&1)
        if ($added) { scoop uninstall android-cli --purge *> $null }
        $failed = @($missing | Where-Object {
            -not (Test-Path -LiteralPath (Join-Path $sdk $_)) })
        if ($failed) {
            $out | Select-Object -Last 10 |
                ForEach-Object { Write-Host "      $_" }
            Add-Result 'step' 'android' 'FAILED' `
                "didn't install: $($failed -join ', ')"
            return
        }
        $done += "installed $($missing -join ', ')"
    }

    # Android tools and Gradle find the SDK through ANDROID_HOME, as the
    # Mac sets it in macos.fish. Set after android-cli comes off, since
    # removing it clears the ANDROID_HOME it set.
    if (Set-UserEnv 'ANDROID_HOME' $sdk) { $done += 'ANDROID_HOME' }

    # adb from the SDK's platform-tools replaces Scoop's main/adb.
    if (Test-SdkAdb) {
        if (Add-UserPathEntry '%LOCALAPPDATA%\Android\Sdk\platform-tools') {
            $done += 'platform-tools on user PATH'
        }
        if (Test-ScoopApp 'main/adb') {
            scoop uninstall adb *> $null
            $done += "Scoop's adb removed"
        }
    }

    if ($done) {
        Add-Result 'step' 'android' 'Installed' "$($done -join '; ') ($sdk)"
    } else {
        Add-Result 'step' 'android' 'Already' "every package is in $sdk"
    }
}

## flutter

function Set-FlutterConfig {
    if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
        Add-Result 'step' 'flutter' 'Skipped' "flutter isn't in mise's tools"
        return
    }
    # Turning analytics off is cheap and harmless to repeat, so it runs
    # every time; a marker records the first run, which is the one that
    # reports Installed.
    Invoke-Quiet 'flutter config --no-analytics' | Out-Null
    Invoke-Quiet 'dart --disable-analytics' | Out-Null
    Invoke-Quiet 'flutter config --no-cli-animations' | Out-Null
    $marker = Join-Path $StateDir 'flutter-analytics-off'
    $status = 'Already'
    if (-not (Test-Path -LiteralPath $marker)) {
        New-Item -ItemType Directory -Force -Path $StateDir | Out-Null
        Set-Content -LiteralPath $marker -Value 'done'
        $status = 'Installed'
    }

    $out = @(& cmd.exe /d /c 'flutter doctor 2>&1')
    # [!] and [X] (or a cross mark) flag problems. The report shows only
    # then, as on the Mac.
    if ($out -match '^\[(!|x|X|\u2717)\]') {
        Write-Host '    flutter doctor:'
        $out | ForEach-Object { Write-Host "      $_" }
        Add-Result 'step' 'flutter' $status `
            'analytics off; flutter doctor lists issues (see above)'
        $script:Reminders.Add("Flutter: fix what 'flutter doctor' " +
            'flags. Most clear up after the android step.')
    } else {
        Add-Result 'step' 'flutter' $status `
            'analytics off; flutter doctor is clean'
    }
}
