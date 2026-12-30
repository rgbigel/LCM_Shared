<#
.NOTES
  Module: Logging.Tests
  Purpose: Pester cases of the context logging (CRP-485). Logs are written below the TestDrive.
  Path: tests/Logging.Tests.ps1
  Authors: Rolf, Claude
  Version: 11.0.0
  Date: 2026-12-30 09:09:41
#>
BeforeAll {
  Import-Module -Name (Join-Path $PSScriptRoot '..\Modules\Logging.psm1') -Force
  function New-Context([hashtable]$Extra = @{}) {
    $values = @{ ScriptName = 'T.ps1'; ScriptVersion = '1.0.0'; EnableLogging = $true; LogRoot = (Join-Path $TestDrive 'logs') }
    foreach ($key in $Extra.Keys) { $values[$key] = $Extra[$key] }
    Initialize-LogContext @values
  }
}

Describe 'Context logging' {
  It 'writes header, message and final status with the levels of RULE-PS-009' {
    $context = New-Context
    Write-LogHeader -Context $context
    Write-LogMessage -Context $context -Message 'done' -Level OK
    Write-LogFinalStatus -Context $context -Code 0 -Message 'finished'
    Close-LogContext -Context $context
    $log = Get-Content -LiteralPath $context.LogPath -Raw
    $log | Should -Match '\[INFO\] T\.ps1 v1\.0\.0'
    $log | Should -Match '\[ACTION\] done'
    $log | Should -Match '\[SUMMARY\] T\.ps1 v1\.0\.0 - SUCCESS \d{4}-\d\d-\d\d \d\d:\d\d:\d\d'
    $context.FinalStatusWritten | Should -BeTrue
  }
  It 'writes trace lines only when tracing' {
    $quiet = New-Context
    Write-TraceLog -Context $quiet -Message 'hidden'
    Get-Content -LiteralPath $quiet.LogPath -Raw | Should -Not -Match 'hidden'
    Start-Sleep -Milliseconds 5
    $loud = New-Context @{ EnableTrace = $true; NonInteractive = $true }
    Write-TraceLog -Context $loud -Message 'shown'
    Get-Content -LiteralPath $loud.LogPath -Raw | Should -Match '\[DEBUG\] shown'
  }
  It 'still writes to a named file without a context' {
    $file = Join-Path $TestDrive 'plain.log'
    Write-LogMessage -Message 'plain' -LogFile $file -Level WARN
    Get-Content -LiteralPath $file -Raw | Should -Match '\[WARN\] plain'
  }
  It 'puts logs below the temporary folder of PrivatePaths, not into the user profile' {
    (New-Context @{ EnableLogging = $false; LogRoot = '' }).LogRoot | Should -BeLike 'C:\Temp\*'
  }
}
