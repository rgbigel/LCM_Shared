<#
.NOTES
  Module: Logging.Tests
  Purpose: Pester cases of the context logging (CRP-485). Logs are written below the TestDrive.
  Path: tests/Logging.Tests.ps1
  Authors: Rolf, Claude
  Version: 11.0.0
  Date: 2026-12-30 20:01:46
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

Describe 'Console styles (REQ-LOG-004..006)' {
  BeforeAll {
    function Get-Shown([hashtable]$Arguments) {
      $file = Join-Path $TestDrive ('style-{0}.log' -f [guid]::NewGuid())
      $records = @(Write-LogMessage -LogFile $file -Message 'm' @Arguments *>&1)
      [pscustomobject]@{ Records = $records; Line = (Get-Content -LiteralPath $file -Raw) }
    }
  }
  It '<Style> <Level> prints "<Text>" in <Colour>' -ForEach @(
    @{ Style = 'Line'; Level = 'INFO'; Text = '*] [INFO] m'; Colour = 'Gray' }
    @{ Style = 'Echo'; Level = 'WARN'; Text = '*] [WARN] m'; Colour = $null }
    @{ Style = 'Message'; Level = 'PASS'; Text = 'm'; Colour = 'Green' }
    @{ Style = 'Plain'; Level = 'ERROR'; Text = 'm'; Colour = 'Red' }
    @{ Style = 'Report'; Level = 'ACTION'; Text = '  -> m'; Colour = 'Green' }
    @{ Style = 'Marks'; Level = 'WARN'; Text = '  `[`*`] m'; Colour = 'Yellow' }
  ) {
    $shown = Get-Shown @{ HostStyle = $Style; Level = $Level }
    $shown.Records.Count | Should -Be 1
    $expected = if ($Style -eq 'Marks') { '  `[`*`] m' } elseif ($Style -in 'Line', 'Echo') { "*``] ``[$Level``] m" } else { $Text }
    $shown.Records[0].MessageData.Message | Should -BeLike $expected
    if ($Colour) { "$($shown.Records[0].MessageData.ForegroundColor)" | Should -Be $Colour }  # uncoloured = console default
    $shown.Line | Should -Match "^\[\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3}\] \[$Level\] m"
  }
  It 'prints nothing by default and hides DEBUG without -ShowDetails' {
    (Get-Shown @{}).Records.Count | Should -Be 0
    (Get-Shown @{ HostStyle = 'Report'; Level = 'DEBUG' }).Records.Count | Should -Be 0
    (Get-Shown @{ HostStyle = 'Report'; Level = 'DEBUG'; ShowDetails = $true }).Records.Count | Should -Be 1
  }
  It 'does not end the caller when the log folder cannot be created (REQ-LOG-003)' {
    $blocker = Join-Path $TestDrive 'blocker'
    Set-Content -LiteralPath $blocker -Value 'x'
    $context = Initialize-LogContext -ScriptName 'T.ps1' -ScriptVersion '1.0.0' -EnableLogging $true -LogRoot (Join-Path $blocker 'logs') -WarningAction SilentlyContinue
    $context.LogEnabled | Should -BeFalse
    { Write-LogMessage -Context $context -Message 'still running' } | Should -Not -Throw
  }
}
