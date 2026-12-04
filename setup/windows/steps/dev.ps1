# Steps: android, flutter.
#
# Finishing touches for the Android SDK and Flutter, the same as the Mac's
# android and flutter steps.

## android

function Set-AndroidSdk {
    $sdk = Join-Path $env:LOCALAPPDATA 'Android\Sdk'
    $sm = Join-Path $sdk 'cmdline-tools\latest\bin\sdkmanager.bat'
    $tools = 'Android Studio > Settings > Languages & Frameworks > ' +
        'Android SDK > SDK Tools'
    if (-not (Test-ScoopApp 'extras/android-studio')) {
        Add-Result 'step' 'android' 'Skipped' `
            "Android Studio isn't installed (Android group)"
        return
    }
    if (-not (Test-Path -LiteralPath $sdk)) {
        Add-Result 'step' 'android' 'Skipped' 'no SDK yet'
        $script:Reminders.Add('Open Android Studio once and finish its ' +
            "setup wizard (it installs the SDK). In $tools, also tick " +
            "'Android SDK Command-line Tools'. Then run: " +
            "$script:SetupCmd -Only android,flutter")
        return
    }

    # Android tools and Gradle find the SDK through ANDROID_HOME, as the
    # Mac sets it in macos.fish.
    $done = @()
    if (Set-UserEnv 'ANDROID_HOME' $sdk) { $done += 'ANDROID_HOME' }

    if (-not (Test-Path -LiteralPath $sm)) {
        Add-Result 'step' 'android' 'Skipped' `
            'SDK found, but no command-line tools'
        $script:Reminders.Add("${tools}: tick 'Android SDK Command-line " +
            "Tools', then run: $script:SetupCmd -Only android,flutter")
        return
    }
    $code = Invoke-Quiet ("(for /l %i in (1,1,50) do @echo y) | " +
        "`"$sm`" --licenses")
    if ($code -ne 0) {
        Add-Result 'step' 'android' 'FAILED' `
            "sdkmanager --licenses exited $code"
        return
    }
    $done += 'SDK licenses accepted'
    Add-Result 'step' 'android' 'Installed' `
        "$($done -join ', ') ($sdk)"
}

## flutter

function Set-FlutterConfig {
    if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
        Add-Result 'step' 'flutter' 'Skipped' "flutter isn't in mise's tools"
        return
    }
    Invoke-Quiet 'flutter config --no-analytics' | Out-Null
    Invoke-Quiet 'dart --disable-analytics' | Out-Null
    Invoke-Quiet 'flutter config --no-cli-animations' | Out-Null

    Write-Host '    flutter doctor:'
    $out = @(& cmd.exe /d /c 'flutter doctor 2>&1')
    $out | ForEach-Object { Write-Host "      $_" }
    # [!] and [X] (or a cross mark) flag problems.
    if ($out -match '^\[(!|x|X|\u2717)\]') {
        Add-Result 'step' 'flutter' 'Installed' `
            'analytics off; flutter doctor lists issues (see log)'
        $script:Reminders.Add("Fix what 'flutter doctor' flags. Most " +
            'clear up after the android step.')
    } else {
        Add-Result 'step' 'flutter' 'Installed' `
            'analytics off; flutter doctor is clean'
    }
}
