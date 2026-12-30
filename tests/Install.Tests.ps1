# Module:  Install.Tests
# Purpose: Shared tool installation: LCM present and standalone (CRP-493). Changes no path variable.
# Path:    LCM_Shared/tests/Install.Tests.ps1
# Authors: Rolf, Claude
# Version: 11.0.0
# Date:    2026-12-30 12:28:32

Describe 'Install-LcmTool' {
    BeforeAll {
        Import-Module -Name (Join-Path $PSScriptRoot '..\Modules\Install.psm1') -Force
        $script:root = Join-Path $TestDrive 'repos'
        $script:dot = Join-Path $root 'LCM_Inventory\DoT'
        $null = New-Item -ItemType Directory -Path $dot, (Join-Path $root 'Tool\src'), (Join-Path $root 'Shared') -Force
        Set-Content (Join-Path $dot 'Demo.cmd') '@echo off'
        Set-Content (Join-Path $root 'Tool\src\Demo.ps1') '"ran $args"'
        Set-Content (Join-Path $root 'Shared\A.psm1') ''
        $script:common = @{ ToolName = 'Demo'; SourceRoot = $root; Include = 'Tool\src', 'Shared\*.psm1'; Entry = 'Tool\src\Demo.ps1' }
    }

    It 'copies nothing where LCM is present and reports the path' {
        $result = Install-LcmTool @common -GitRoot $root -MachinePath "C:\x;$dot\" -TargetRoot (Join-Path $TestDrive 'none')
        $result.Mode | Should -Be 'LCM'
        $result.InPath | Should -BeTrue
        Test-Path (Join-Path $TestDrive 'none') | Should -BeFalse
        (Install-LcmTool @common -GitRoot $root -MachinePath 'C:\x').InPath | Should -BeFalse
    }

    It 'fails where LCM has no trampoline' {
        $other = $common.Clone()
        $other.ToolName = 'Missing'
        { Install-LcmTool @other -GitRoot $root -MachinePath '' } | Should -Throw '*no trampoline*'
    }

    It 'builds a standalone package whose launcher runs the script' {
        $target = Join-Path $TestDrive 'DoT'
        $result = Install-LcmTool @common -Standalone -TargetRoot $target -GitRoot $root -MachinePath ''
        $result.Mode | Should -Be 'Standalone'
        Test-Path (Join-Path $target 'Demo\Shared\A.psm1') | Should -BeTrue
        (& $result.Command one) | Should -Be 'ran one'
    }

    It 'replaces the files on a second installation' {
        $target = Join-Path $TestDrive 'DoTagain'
        $null = Install-LcmTool @common -Standalone -TargetRoot $target -GitRoot $root -MachinePath ''
        Set-Content (Join-Path $root 'Tool\src\Demo.ps1') '"new $args"'
        $result = Install-LcmTool @common -Standalone -TargetRoot $target -GitRoot $root -MachinePath ''
        (& $result.Command one) | Should -Be 'new one'
        Test-Path (Join-Path $target 'Demo\Tool\src\src') | Should -BeFalse
    }

    It 'keeps a sandbox inside its tree' {
        $tree = Join-Path $TestDrive 'sandbox'
        Copy-Item -LiteralPath $root -Destination $tree -Recurse
        Set-Content (Join-Path $tree 'sandbox-state.json') '{}'
        $inside = $common.Clone()
        $inside.SourceRoot = $tree
        $result = Install-LcmTool @inside -Standalone -GitRoot $tree -MachinePath ''
        $result.Sandbox | Should -BeTrue
        $result.Command | Should -BeLike "$tree\*"
        { Install-LcmTool @inside -Standalone -TargetRoot (Join-Path $TestDrive 'outside') -GitRoot $tree } |
            Should -Throw '*inside its tree*'
    }

    It 'asks for elevation in the launcher of an elevated tool' {
        $target = Join-Path $TestDrive 'DoTadmin'
        $result = Install-LcmTool @common -Elevated -TargetRoot $target -GitRoot (Join-Path $TestDrive 'nolcm')
        Get-Content $result.Command -Raw | Should -Match 'Verb RunAs'
    }
}
