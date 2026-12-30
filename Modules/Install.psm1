<#
.SYNOPSIS
  One way to install a tool: nothing to copy where LCM is present, a standalone package where it is not.
.DESCRIPTION
  Implementation Choices (CRP-493): with LCM the trampoline in LCM_Inventory\DoT is the installed command, so only
  the machine path is checked. Without LCM the tool is packaged below <OneDrive>\DoT with the files it needs, in the
  same relative layout as in the repositories, and gets its own launcher.
.NOTES
  Module: Install
  Purpose: Shared tool installation.
  Path: LCM_Shared/Modules/Install.psm1
  Authors: Rolf, Claude
  Version: 11.0.0
  Date: 2026-12-30 12:34:05
  Caveats: changing the machine path needs administrator rights. A standalone launcher of an elevated tool raises a
  UAC prompt; arguments that contain quotes do not survive that second start.
#>
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Test-LcmSandbox {
  <#
  .SYNOPSIS
    Whether a tree is an LCM sandbox (marker of lcm_sandbox.py). Default: the tree of this module.
  #>
  [CmdletBinding()]
  param([string]$Root = (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent))

  return (Test-Path -LiteralPath (Join-Path $Root 'sandbox-state.json'))
}

function Test-LcmPathEntry {
  <#
  .SYNOPSIS
    Whether a folder is one of the entries of a path value.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$Folder,
    [AllowEmptyString()][string]$PathValue
  )

  $wanted = $Folder.TrimEnd('\')
  foreach ($entry in @($PathValue -split ';' | Where-Object { $_ })) {
    if ([Environment]::ExpandEnvironmentVariables($entry).TrimEnd('\') -eq $wanted) { return $true }
  }
  return $false
}

function Add-LcmPathEntry {
  <#
  .SYNOPSIS
    Appends a folder to the machine or user path, keeping unexpanded entries as they are. True when it was added.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][string]$Folder,
    [Parameter(Mandatory)][ValidateSet('Machine', 'User')][string]$Scope
  )

  if (Test-LcmSandbox) { throw 'Refused: this is an LCM sandbox; it changes no path of the live machine.' }
  $root = if ($Scope -eq 'Machine') { [Microsoft.Win32.Registry]::LocalMachine } else { [Microsoft.Win32.Registry]::CurrentUser }
  $subKey = if ($Scope -eq 'Machine') { 'SYSTEM\CurrentControlSet\Control\Session Manager\Environment' } else { 'Environment' }
  $key = $root.OpenSubKey($subKey, $true)
  try {
    $value = [string]$key.GetValue('Path', '', [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
    if (Test-LcmPathEntry -Folder $Folder -PathValue $value) { return $false }
    $new = (@($value.TrimEnd(';'), $Folder) | Where-Object { $_ }) -join ';'
    $key.SetValue('Path', $new, [Microsoft.Win32.RegistryValueKind]::ExpandString)
  }
  finally { $key.Dispose() }
  return $true
}

function Get-LcmLauncherText {
  param([string]$Entry, [switch]$Elevated)

  $target = '%~dp0' + $Entry
  $run = 'pwsh.exe -NoProfile -ExecutionPolicy Bypass -File "{0}" %*' -f $target
  if (-not $Elevated) { return "@echo off`r`n$run`r`n" }
  $again = 'pwsh.exe -NoProfile -Command "Start-Process pwsh.exe -Verb RunAs -ArgumentList ''-NoExit -NoProfile ' +
  '-ExecutionPolicy Bypass -File \"{0}\" %*''"' -f $target
  return (@('@echo off', 'net session >nul 2>&1', 'if errorlevel 1 goto :elevate', $run, 'exit /b %errorlevel%',
      ':elevate', $again, 'exit /b %errorlevel%') -join "`r`n") + "`r`n"
}

function Install-LcmTool {
  <#
  .SYNOPSIS
    Installs a tool: checks its trampoline (LCM present) or builds its standalone package.
  .PARAMETER ToolName
    Name of the command and of the trampoline.
  .PARAMETER SourceRoot
    Folder that holds the repositories.
  .PARAMETER Include
    Files or folders below SourceRoot the tool needs; wildcards allowed.
  .PARAMETER Entry
    Script below SourceRoot that the launcher starts.
  .OUTPUTS
    Mode (LCM or Standalone), Command, PathFolder, PathScope, InPath, Sandbox. In a sandbox the path is never to be
    changed and a standalone package is built inside the tree only.
  #>
  [CmdletBinding()]
  param(
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9._-]+$')][string]$ToolName,
    [Parameter(Mandatory)][string]$SourceRoot,
    [Parameter(Mandatory)][string[]]$Include,
    [Parameter(Mandatory)][string]$Entry,
    [switch]$Elevated,
    [switch]$Standalone,
    [string]$TargetRoot = '',
    [string]$GitRoot = "$env:Git_Root",
    [AllowEmptyString()][string]$MachinePath = [Environment]::GetEnvironmentVariable('Path', 'Machine')
  )

  $sandbox = Test-LcmSandbox -Root $SourceRoot
  $dot = if ($GitRoot) { Join-Path $GitRoot 'LCM_Inventory\DoT' } else { '' }
  if (-not $Standalone -and $dot -and (Test-Path -LiteralPath $dot)) {
    $command = Join-Path $dot "$ToolName.cmd"
    if (-not (Test-Path -LiteralPath $command)) {
      throw "LCM is present but has no trampoline '$command'; run Update-ToolCatalog."
    }
    return [PSCustomObject]@{
      Mode = 'LCM'; Command = $command; PathFolder = $dot; PathScope = 'Machine'; Sandbox = $sandbox
      InPath = (Test-LcmPathEntry -Folder $dot -PathValue $MachinePath)
    }
  }

  if ($sandbox) {
    # %OneDrive% and the registry of a sandbox are those of the live machine
    $tree = [IO.Path]::GetFullPath($SourceRoot).TrimEnd('\') + '\'
    if (-not $TargetRoot) { $TargetRoot = Join-Path $SourceRoot 'LCM_Inventory\scratch\DoT' }
    if (-not [IO.Path]::GetFullPath($TargetRoot).StartsWith($tree, [StringComparison]::OrdinalIgnoreCase)) {
      throw "Refused: a sandbox builds packages inside its tree only, not in '$TargetRoot'."
    }
  }
  if (-not $TargetRoot) {
    if (-not $env:OneDrive) { throw 'No OneDrive folder; give -TargetRoot.' }
    $TargetRoot = Join-Path $env:OneDrive 'DoT'
  }
  $package = Join-Path $TargetRoot $ToolName
  foreach ($pattern in $Include) {
    $items = @(Get-Item -Path (Join-Path $SourceRoot $pattern))
    if (-not $items.Count) { throw "Nothing matches '$pattern' below '$SourceRoot'." }
    foreach ($item in $items) {
      $relative = [IO.Path]::GetRelativePath($SourceRoot, $item.FullName)
      $destination = Join-Path $package $relative
      $null = New-Item -ItemType Directory -Path (Split-Path $destination -Parent) -Force
      if ($item.PSIsContainer) {
        # Into the folder, not below it: a second installation must replace the files (CRP-493)
        $null = New-Item -ItemType Directory -Path $destination -Force
        Get-ChildItem -LiteralPath $item.FullName -Force | Copy-Item -Destination $destination -Recurse -Force
      }
      else { Copy-Item -LiteralPath $item.FullName -Destination $destination -Force }
    }
  }
  if (-not (Test-Path -LiteralPath (Join-Path $package $Entry))) { throw "The package does not contain '$Entry'." }
  $command = Join-Path $TargetRoot "$ToolName.cmd"
  $text = Get-LcmLauncherText -Entry (Join-Path $ToolName $Entry) -Elevated:$Elevated
  Set-Content -LiteralPath $command -Value $text -Encoding Ascii -NoNewline
  $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
  return [PSCustomObject]@{
    Mode = 'Standalone'; Command = $command; PathFolder = $TargetRoot; PathScope = 'User'; Sandbox = $sandbox
    InPath = (Test-LcmPathEntry -Folder $TargetRoot -PathValue "$userPath")
  }
}

Export-ModuleMember -Function Install-LcmTool, Test-LcmSandbox, Test-LcmPathEntry, Add-LcmPathEntry
