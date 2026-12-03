# PSScriptAnalyzer settings for the PowerShell scripts in this repo.
#
# PowerShell editor extensions read it from the folder you open. From the
# command line, pass it yourself, for one file or a whole folder:
#   Invoke-ScriptAnalyzer -Path <file> -Settings PSScriptAnalyzerSettings.psd1
#   Invoke-ScriptAnalyzer -Path setup/windows -Recurse `
#       -Settings PSScriptAnalyzerSettings.psd1
#
# The setup scripts must run on Windows PowerShell 5.1 as well as 7, so the
# compatibility checks stay on. The excluded rules suit published modules,
# not these scripts: console output is meant for a person, -DryRun replaces
# -WhatIf, and the helpers are internal.
@{
    ExcludeRules = @(
        # Empty catches mean "not set", e.g. a missing or unreadable file.
        'PSAvoidUsingEmptyCatchBlock'
        # The profile loads mise's, starship's, and zoxide's init scripts.
        'PSAvoidUsingInvokeExpression'
        'PSAvoidUsingPositionalParameters'
        'PSAvoidUsingWriteHost'
        # Variables shared between dot-sourced files look unused, since
        # each file is checked on its own.
        'PSReviewUnusedParameter'
        'PSUseDeclaredVarsMoreThanAssignments'
        'PSUseShouldProcessForStateChangingFunctions'
        'PSUseSingularNouns'
    )
    Rules = @{
        PSUseCompatibleSyntax  = @{
            Enable         = $true
            TargetVersions = @('5.1', '7.0')
        }
        PSUseCompatibleCmdlets = @{
            Compatibility = @('desktop-5.1.14393.206-windows')
        }
    }
}
