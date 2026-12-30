<#
.SYNOPSIS
  Elevation of an installer: through the LCM daemon, else with a UAC prompt, never a hang without an operator.
.DESCRIPTION
  Module: Elevation
  Purpose: One way for every installer to run elevated (CRP-486).
  Path: LCM_Shared/Modules/Elevation.psm1
  Authors: Rolf, Claude
  Version: 11.0.0
  Date: 2026-12-30 00:00:00
  Implementation Choices (CRP-486): the daemon is used when it answers and grants the script; when it is absent or does
      not list the script, an operator at the screen gets a UAC prompt (installer exception of RULE-PS-011). Without an
      operator, or with -NoElevation, nothing is started.
.NOTES
  Caveats: the UAC route runs the installer in a new window; its output is not returned, only its exit code. The log
      file of the installer carries the result.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Test-LcmIsAdministrator {
  [CmdletBinding()]
  param()
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  ([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-LcmElevationRoute {
  # Pure decision: Continue (already elevated), Stop, Daemon or Prompt.
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][bool]$IsAdministrator,
    [Parameter(Mandatory)][bool]$NoElevation,
    [Parameter(Mandatory)][bool]$OperatorPresent,
    [Parameter(Mandatory)][bool]$DaemonAnswers
  )
  if ($IsAdministrator) { return 'Continue' }
  if ($NoElevation) { return 'Stop' }
  if ($DaemonAnswers) { return 'Daemon' }
  if ($OperatorPresent) { return 'Prompt' }
  'Stop'
}

function ConvertTo-LcmArgumentText {
  # Bound parameters of a script as PowerShell argument text with single-quoted values.
  [CmdletBinding()]
  param([System.Collections.IDictionary]$BoundParameters = @{})
  $parts = foreach ($name in @($BoundParameters.Keys | Sort-Object)) {
    if ($name -eq 'NoElevation') { continue }
    $value = $BoundParameters[$name]
    if ($value -is [System.Management.Automation.SwitchParameter] -or $value -is [bool]) {
      if ([bool]$value) { "-$name" }
      continue
    }
    $quoted = @($value | ForEach-Object { "'" + ([string]$_).Replace("'", "''") + "'" }) -join ','
    "-$name $quoted"
  }
  @($parts) -join ' '
}

function Test-LcmOperatorPresent {
  [CmdletBinding()]
  param()
  [Environment]::UserInteractive -and -not [Console]::IsInputRedirected -and
  -not @([Environment]::GetCommandLineArgs() | Where-Object { $_ -match '^-noni' }).Count
}

function Get-LcmDoGateway {
  [CmdletBinding()]
  param()
  $gitRoot = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
  if (-not (Test-Path -LiteralPath (Join-Path $gitRoot 'LCM_Inventory\DoT\do.exe')) -and $env:Git_Root) { $gitRoot = $env:Git_Root }
  $path = Join-Path $gitRoot 'LCM_Inventory\DoT\do.exe'
  if (Test-Path -LiteralPath $path) { return $path }
  ''
}

function Test-LcmDaemonAnswers {
  [CmdletBinding()]
  param([int]$Port = 9876)
  if (-not (Get-LcmDoGateway)) { return $false }
  try {
    $null = Invoke-RestMethod -Uri "http://127.0.0.1:$Port/ping" -TimeoutSec 2 -ErrorAction Stop
    return $true
  } catch {
    return $false
  }
}

function Start-LcmElevatedPrompt {
  # The UAC route: a visible elevated window that waits for Enter, so the operator can read it (RULE-ELEV-005).
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$ScriptPath,
    [string]$ArgumentText = ''
  )
  $command = "& '{0}' {1}; `$code = `$LASTEXITCODE; Read-Host 'Finished. Press Enter to close' | Out-Null; exit `$code" -f
    $ScriptPath.Replace("'", "''"), $ArgumentText
  $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
  $pwsh = Join-Path $PSHOME 'pwsh.exe'
  $process = Start-Process -FilePath $pwsh -Verb RunAs -PassThru -Wait -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass',
    '-EncodedCommand', $encoded
  $process.ExitCode
}

function Invoke-LcmElevatedInstaller {
  <#
  .SYNOPSIS
    Lets the calling installer continue elevated, or runs it elevated and returns its exit code.
  .EXAMPLE
    $elevation = Invoke-LcmElevatedInstaller -ScriptPath $PSCommandPath -BoundParameters $PSBoundParameters -NoElevation:$NoElevation
    if (-not $elevation.Continue) { exit $elevation.ExitCode }
  .OUTPUTS
    Continue (run on in this process), Route, ExitCode.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$ScriptPath,
    [System.Collections.IDictionary]$BoundParameters = @{},
    [string]$LogFile = '',
    [switch]$NoElevation,
    [ValidateRange(30, 3600)][int]$TimeoutSeconds = 600
  )
  $state = @{
    IsAdministrator = (Test-LcmIsAdministrator)
    NoElevation     = $NoElevation.IsPresent
    OperatorPresent = (Test-LcmOperatorPresent)
    DaemonAnswers   = (Test-LcmDaemonAnswers)
  }
  $route = Get-LcmElevationRoute @state
  $result = [pscustomobject]@{ Continue = $false; Route = $route; ExitCode = 1 }
  if ($route -eq 'Continue') {
    $result.Continue = $true
    $result.ExitCode = 0
    return $result
  }
  if ($route -eq 'Stop') {
    Write-Host "[ERROR] $ScriptPath needs administrator rights; nothing was run. Start it from an administrator window."
    return $result
  }
  $argumentText = ConvertTo-LcmArgumentText -BoundParameters $BoundParameters
  Write-Host ('[ELEVATION] {0:yyyy-MM-dd HH:mm:ss} {1} {2}' -f (Get-Date), $ScriptPath, $argumentText)
  if ($LogFile) { Write-Host "[ELEVATION] Log: $LogFile" }
  if ($route -eq 'Daemon') {
    Write-Host '[ELEVATION] Method: LCM daemon (no prompt)'
    $command = 'pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "{0}" {1}' -f $ScriptPath, $argumentText
    $output = @(& (Get-LcmDoGateway) $command -elevated -sync -timeout $TimeoutSeconds 2>&1)
    $code = $LASTEXITCODE
    if (-not @($output | Where-Object { "$_" -match '-elevated refused, nothing was run' }).Count) {
      $output | ForEach-Object { Write-Host $_ }
      $result.ExitCode = $code
      return $result
    }
    Write-Host '[ELEVATION] The daemon does not list this script.'
    if (-not (Test-LcmOperatorPresent)) {
      Write-Host '[ERROR] No operator at the screen for a UAC prompt; nothing was run.'
      return $result
    }
  }
  Write-Host '[ELEVATION] Method: Windows UAC prompt; the installer runs in a new window.'
  try {
    $result.Route = 'Prompt'
    $result.ExitCode = Start-LcmElevatedPrompt -ScriptPath $ScriptPath -ArgumentText $argumentText
  } catch {
    Write-Host "[ERROR] Elevation was not granted: $($_.Exception.Message)"
  }
  Write-Host "[ELEVATION] Exit code $($result.ExitCode)"
  $result
}

Export-ModuleMember -Function Invoke-LcmElevatedInstaller, Get-LcmElevationRoute, ConvertTo-LcmArgumentText
