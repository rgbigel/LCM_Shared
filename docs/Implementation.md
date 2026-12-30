# LCM_Shared Implementation Specification

Module: docs/Implementation.md  
Purpose: Catalogs the current shared PowerShell modules, test entry point, and repository implementation layout.  
Path: LCM_Shared\docs\Implementation.md  
Authors: Rolf, LCM_AI Engine  
Version: 11.0.0
Status: Reference  
Date: 2026-12-30 20:01:46  

---

## 1. Repository Implementation Layout

`LCM_Shared` contains reusable PowerShell modules in `Modules/`, their Pester
test entry point in `tests/SharedModules.Tests.ps1`, and supporting utilities
in `tools/`. It is a source repository; it does not install an operational
payload from this repository.

## 2. Module Inventory

| Module | Implementation responsibility |
| :--- | :--- |
| `Modules/Logging.psm1` | Session logging, transcript capture, and structured log formatting. |
| `Modules/VolumeAtoms.psm1` | Volume, filesystem, filter-manager, and EFI discovery helpers. |
| `Modules/BcdAtoms.psm1` | BCD parsing, display-order extraction, volume resolution, and backup helpers. |
| `Modules/PrivatePaths.psm1` | Local system-path helpers. |
| `Modules/TranscriptTools.psm1` | Transcript-support helpers. |

## 3. Verification

Run the repository Pester tests from the repository root:

```powershell
Invoke-Pester -Path .\tests\SharedModules.Tests.ps1
```

The requirements specification defines the supported atom contracts; this
document intentionally records only the current file-level implementation.

## Tools (BUG-403, 2026-12-12 00:00:00)

| Component | What it does |
|:---|:---|
| `tools/Invoke-ElevatedTest.ps1` | Runs Pester suites with automatic Administrator elevation handoff (in-process when elevated, else an elevated worker) and writes structured JSON evidence (`out/test_results.json`, RULE-ELEV-004). |
| `tools/QualityGates/RepoQualityGates.psm1` | Repository-local quality gate assertions used by `Test-RepoReadiness.ps1` (template with `{{REPO_NAME}}` for new repositories), including `Assert-RepoElevationConsistency` (RULE-ELEV-003). |

## Elevation (CRP-486, 2026-12-30 09:02:01)

`Modules/Elevation.psm1`, tests `tests/Elevation.Tests.ps1`.

Contract: `Invoke-LcmElevatedInstaller -ScriptPath <path> [-BoundParameters <dictionary>] [-LogFile <path>] [-NoElevation]
[-TimeoutSeconds <n>]` returns `Continue`, `Route` (`Continue`, `Daemon`, `Prompt`, `Stop`) and `ExitCode`. The installer
declares `[switch]$NoElevation` and ends with the exit code when `Continue` is false:

```powershell
$elevation = Invoke-LcmElevatedInstaller -ScriptPath $PSCommandPath -BoundParameters $PSBoundParameters -NoElevation:$NoElevation
if (-not $elevation.Continue) { exit $elevation.ExitCode }
```

| Situation | Route |
|:---|:---|
| already administrator | continue |
| `-NoElevation` | stop, nothing run |
| daemon answers and lists the script | daemon, output returned |
| no daemon, or script not listed, operator at the screen | UAC prompt, new window that waits for Enter |
| otherwise | stop, nothing run |

## Logging (CRP-485, 2026-12-30 09:09:41)

`Modules/Logging.psm1`, tests `tests/Logging.Tests.ps1`.

| Function | Contract |
|:---|:---|
| `Initialize-LogContext` | context of one run; log root `<TempRoot>\<repository>\<prefix>\Logs` (`C:\Temp`), modes File and Transcript |
| `Write-LogHeader`, `Write-TraceLog`, `Write-LogFinalStatus`, `Close-LogContext` | header, trace line, `[SUMMARY]` footer, end of the run |
| `Write-LogMessage` | `-Context` or `-LogFile`; levels `INFO WARN ERROR DEBUG ACTION SUMMARY PASS` (`TRACE`, `OK`, `FINAL` accepted and written as `DEBUG`, `ACTION`, `SUMMARY`) |
| `Write-Log` | one line with timestamp into a named file |
| `Format-SessionLogFileName` | name of a session log |

## Tool installation (CRP-493, 2026-12-30 12:28:32)

`Modules/Install.psm1`, tests `tests/Install.Tests.ps1`: `Install-LcmTool -ToolName -SourceRoot -Include -Entry [-Elevated] [-Standalone] [-TargetRoot]` returns Mode, Command, PathFolder, PathScope, InPath; `Test-LcmSandbox -Root` (marker `sandbox-state.json`; result column `Sandbox`), `Test-LcmPathEntry`, `Add-LcmPathEntry -Folder -Scope Machine|User`.

## Logging: console styles (CRP-487, 2026-12-30 20:01:46)

Contract of `Write-LogMessage -LogFile <file> -Message <text> [-Level <level>] [-HostStyle <style>] [-ShowDetails]
[-ErrorLine] [-Color <colour>]`; requirements `REQ-LOG-001..006`. The styles apply to the log file form only, not to
`-Context`. An empty `-LogFile` writes no file and prints as usual.

Colours: ERROR red, WARN yellow, ACTION green, PASS green, SUMMARY cyan, otherwise gray.

| Style | Console output |
|:---|:---|
| `None` (default) | nothing |
| `Line` | the whole line in the level colour; DEBUG prints nothing |
| `Echo` | the whole line, uncoloured |
| `Message` | the message in the level colour, or in `-Color` |
| `Plain` | the message; only ERROR and WARN coloured |
| `Report` | WARN as warning; ERROR as error record under the caller's error preference, or a red `  [ERROR] ` line with `-ErrorLine`; DEBUG `  [DEBUG] ` only with `-ShowDetails`; ACTION `  -> `; SUMMARY cyan; else plain |
| `Marks` | ERROR `  [!] `, WARN `  [*] `, ACTION `  -> `, SUMMARY `  [SUMMARY] `, DEBUG `  [d] ` only with `-ShowDetails`; else plain |

`Initialize-LogContext` returns `LogEnabled = $false` and warns when its log folder or file cannot be created.
