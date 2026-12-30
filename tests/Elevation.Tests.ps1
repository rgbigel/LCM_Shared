<#
.NOTES
  Module: Elevation.Tests
  Purpose: Pester cases of the installer elevation. Nothing is elevated and no prompt is raised.
  Path: tests/Elevation.Tests.ps1
  Authors: Rolf, Claude
  Version: 11.0.0
  Date: 2026-12-30 00:00:00
#>
BeforeAll {
  Import-Module -Name (Join-Path $PSScriptRoot '..\Modules\Elevation.psm1') -Force
}

Describe 'Get-LcmElevationRoute' {
  It 'chooses <Expected> (admin <Admin>, no elevation <No>, operator <Operator>, daemon <Daemon>)' -ForEach @(
    @{ Admin = $true; No = $true; Operator = $false; Daemon = $false; Expected = 'Continue' }
    @{ Admin = $false; No = $true; Operator = $true; Daemon = $true; Expected = 'Stop' }
    @{ Admin = $false; No = $false; Operator = $false; Daemon = $true; Expected = 'Daemon' }
    @{ Admin = $false; No = $false; Operator = $true; Daemon = $false; Expected = 'Prompt' }
    @{ Admin = $false; No = $false; Operator = $false; Daemon = $false; Expected = 'Stop' }
  ) {
    Get-LcmElevationRoute -IsAdministrator $Admin -NoElevation $No -OperatorPresent $Operator -DaemonAnswers $Daemon |
      Should -Be $Expected
  }
}

Describe 'ConvertTo-LcmArgumentText' {
  It 'passes switches that are on, quotes values and drops -NoElevation' {
    $bound = [ordered]@{ TraceMode = [switch]$true; Quiet = [switch]$false; Path = "C:\it's here"; NoElevation = [switch]$true }
    ConvertTo-LcmArgumentText -BoundParameters $bound | Should -Be "-Path 'C:\it''s here' -TraceMode"
  }
}

Describe 'Invoke-LcmElevatedInstaller' {
  It 'continues in an elevated process and starts nothing' {
    Mock -ModuleName Elevation Test-LcmIsAdministrator { $true }
    Mock -ModuleName Elevation Start-LcmElevatedPrompt { throw 'must not run' }
    (Invoke-LcmElevatedInstaller -ScriptPath 'x.ps1').Continue | Should -BeTrue
  }
  It 'stops without an operator and without a daemon' {
    Mock -ModuleName Elevation Test-LcmIsAdministrator { $false }
    Mock -ModuleName Elevation Test-LcmOperatorPresent { $false }
    Mock -ModuleName Elevation Test-LcmDaemonAnswers { $false }
    Mock -ModuleName Elevation Start-LcmElevatedPrompt { throw 'must not run' }
    $result = Invoke-LcmElevatedInstaller -ScriptPath 'x.ps1'
    "$($result.Continue) $($result.ExitCode)" | Should -Be 'False 1'
  }
  It 'raises the prompt for an operator when there is no daemon and returns the exit code' {
    Mock -ModuleName Elevation Test-LcmIsAdministrator { $false }
    Mock -ModuleName Elevation Test-LcmOperatorPresent { $true }
    Mock -ModuleName Elevation Test-LcmDaemonAnswers { $false }
    Mock -ModuleName Elevation Start-LcmElevatedPrompt { 7 }
    (Invoke-LcmElevatedInstaller -ScriptPath 'x.ps1').ExitCode | Should -Be 7
  }
}
