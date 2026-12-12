@echo off
rem hx-auto: starts Helix with the Norde theme that matches Windows'
rem light or dark app mode.
rem
rem The same as the hx-auto script beside this file, for PowerShell, cmd,
rem and programs that start EDITOR themselves; see that script for why.
rem In light mode it writes a copy of Helix's config with the light theme
rem and starts Helix with it.
setlocal
set "HX_CONFIG=%APPDATA%\helix\config.toml"
set "HX_LIGHT=%LOCALAPPDATA%\helix\config-light.toml"
set "HX_KEY=HKCU\Software\Microsoft\Windows\CurrentVersion\Themes"

rem AppsUseLightTheme is 0x1 in light mode.
reg query "%HX_KEY%\Personalize" /v AppsUseLightTheme 2>nul ^
    | find "0x1" >nul
if errorlevel 1 goto plain
if not exist "%HX_CONFIG%" goto plain

rem Rewritten on every launch, so edits to config.toml always carry over.
rem [char]34 is a double quote, which can't be written inside this one.
rem WriteAllText saves UTF-8 without a byte-order mark, which Helix needs.
if not exist "%LOCALAPPDATA%\helix" mkdir "%LOCALAPPDATA%\helix"
powershell.exe -NoProfile -Command ^
    "$q = [char]34; $t = [IO.File]::ReadAllText($env:HX_CONFIG);" ^
    "$t = $t.Replace('theme = ' + $q + 'norde' + $q," ^
    "'theme = ' + $q + 'norde_light' + $q);" ^
    "[IO.File]::WriteAllText($env:HX_LIGHT, $t)"
if errorlevel 1 goto plain
hx -c "%HX_LIGHT%" %*
exit /b %errorlevel%

:plain
hx %*
exit /b %errorlevel%
