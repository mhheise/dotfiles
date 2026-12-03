# Reads packages.txt and picks the groups to install.
#
# Dot-sourced by setup.ps1. The file's syntax is documented in its header.

# Reads a package list from a path or an https URL. Returns an object
# with Buckets, Groups (each with Name, Enabled, and Apps), and Winget. A
# group is on when [groups] lists it. Plain http is refused: the list
# decides what's installed, some of it as admin.
function Read-PackageList([string]$Source) {
    if ($Source -match '^http://') {
        throw "Use an https URL for the package list: $Source"
    }
    if ($Source -match '^https://') {
        $text = Invoke-RestMethod -Uri $Source -UseBasicParsing
        $lines = $text -split "`r?`n"
    } else {
        if (-not (Test-Path -LiteralPath $Source)) {
            throw "Package list not found: $Source"
        }
        $lines = Get-Content -LiteralPath $Source -Encoding UTF8
    }

    $list = [pscustomobject]@{
        Buckets = [System.Collections.Generic.List[string]]::new()
        Groups  = [System.Collections.Generic.List[object]]::new()
        Winget  = [System.Collections.Generic.List[object]]::new()
    }
    $on = [System.Collections.Generic.List[string]]::new()
    $plain = 'groups', 'buckets', 'winget'

    $section = $null
    $current = $null
    $n = 0
    foreach ($raw in $lines) {
        $n++
        $line = ($raw -replace '#.*$', '').Trim()
        if (-not $line) { continue }

        if ($line -match '^\[(.+)\]$') {
            $name = $Matches[1].Trim()
            if ($plain -contains $name.ToLower()) {
                $section = $name.ToLower()
                $current = $null
            } else {
                $section = 'group'
                $current = [pscustomobject]@{
                    Name    = $name
                    Enabled = $false
                    Apps    = [System.Collections.Generic.List[string]]::new()
                }
                $list.Groups.Add($current)
            }
            continue
        }

        switch ($section) {
            'groups' { $on.Add($line) }
            'winget' {
                # One package per line: the ID, then any extra
                # 'winget install' options.
                $tokens = @([regex]::Matches($line, '"[^"]*"|\S+') |
                    ForEach-Object { $_.Value.Trim('"') })
                $id = $tokens[0]
                $extra = @($tokens | Select-Object -Skip 1)
                $wgSource = 'winget'
                if ($id -match '^msstore:(.+)$') {
                    $id = $Matches[1]; $wgSource = 'msstore'
                }
                $list.Winget.Add(@{
                    Id = $id; Source = $wgSource; Args = $extra
                })
            }
            default {
                foreach ($item in ($line -split '\s+')) {
                    switch ($section) {
                        'buckets' { $list.Buckets.Add($item) }
                        'group'   { $current.Apps.Add($item) }
                        default {
                            Write-Warning ("Line ${n}: '$item' is outside " +
                                "any [section]; ignored.")
                        }
                    }
                }
            }
        }
    }

    foreach ($g in $list.Groups) { $g.Enabled = $on -contains $g.Name }
    foreach ($name in $on) {
        if (-not ($list.Groups | Where-Object { $_.Name -eq $name })) {
            Write-Warning ("[groups] lists '$name', but there's no " +
                "[$name] section.")
        }
    }
    return $list
}

# The groups to install: the ones named by -Group (even ones that are
# off), or every group that's on.
function Get-SelectedGroups($List) {
    foreach ($g in $List.Groups) {
        if ($Group) {
            foreach ($pattern in $Group) {
                if ($g.Name -like $pattern) { $g; break }
            }
        } elseif ($g.Enabled) {
            $g
        }
    }
}
