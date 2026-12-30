<# ============================================================================================
    Path:       LCM_Shared\Modules
    Module:     Logging.psm1
    Version:    11.0.0
    Author:     Rolf
    Purpose:    Provides reusable logging utilities, session log formatting, and transcript helpers.
    Implementation Choices (CRP-485): the context functions of 2026-07 are back; Write-LogMessage takes a log context
                or a log file; the older levels TRACE, OK and FINAL are written as DEBUG, ACTION and SUMMARY
                PASS is kept as a level, and -HostStyle prints a coloured line (CRP-487).
                (RULE-PS-009); log files go below the TempRoot of PrivatePaths, never into the user profile.
============================================================================================ #>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module -Name (Join-Path $PSScriptRoot 'PrivatePaths.psm1')

$TranscriptToolsPath = Join-Path $PSScriptRoot "TranscriptTools.psm1"
if (Test-Path -LiteralPath $TranscriptToolsPath) {
    Import-Module -Name $TranscriptToolsPath -Force
}

function Format-SessionLogFileName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Label,
        [string]$ComputerName = $env:COMPUTERNAME,
        [datetime]$Timestamp = (Get-Date)
    )

    $timeStr = $Timestamp.ToString('yyyyMMdd HHmm')
    return "$timeStr $Label $ComputerName.log"
}

function Write-Log {
    [CmdletBinding()]
    param(
        [string]$Message,
        [string]$LogFile
    )

    if (-not $LogFile) {
        return
    }

    $timestamp = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss.fff')
    $formatted = "[$timestamp] $Message"
    try {
        $formatted | Out-File -FilePath $LogFile -Append -Encoding UTF8
    } catch {
    }
}

function Write-LogMessage {
    [CmdletBinding(DefaultParameterSetName = 'File')]
    param(
        [Parameter(Mandatory = $true, ParameterSetName = 'Context')]
        [psobject]$Context,
        [Parameter(Mandatory = $true)]
        [AllowEmptyString()]
        [string]$Message,
        [Parameter(ParameterSetName = 'File')]
        [string]$LogFile,
        [ValidateSet('INFO', 'WARN', 'ERROR', 'DEBUG', 'ACTION', 'SUMMARY', 'TRACE', 'OK', 'FINAL', 'PASS')]
        [string]$Level = 'INFO',
        [Parameter(ParameterSetName = 'File')]
        [switch]$ToHost,
        # CRP-487: coloured console output of the whole log line, or of the message only
        [Parameter(ParameterSetName = 'File')]
        [ValidateSet('None', 'Line', 'Message', 'Plain', 'Echo', 'Report', 'Marks')]
        [string]$HostStyle = 'None',
        [Parameter(ParameterSetName = 'File')]
        [switch]$ShowDetails,
        [Parameter(ParameterSetName = 'File')]
        [switch]$ErrorLine,
        [Parameter(ParameterSetName = 'File')]
        [ConsoleColor]$Color,
        [Parameter(ParameterSetName = 'Context')]
        [bool]$EmitToHost = $true
    )

    $names = @{ TRACE = 'DEBUG'; OK = 'ACTION'; FINAL = 'SUMMARY' }
    $written = if ($names.ContainsKey($Level)) { $names[$Level] } else { $Level.ToUpperInvariant() }

    if ($PSCmdlet.ParameterSetName -eq 'Context') {
        if ($written -eq 'DEBUG' -and -not $Context.TraceEnabled) { return }
        if ($EmitToHost) { Write-Host "[$written] $Message" }
        # A transcript already records the console; its file must not be written a second time.
        if ($Context.LogEnabled -and $Context.Mode -eq 'File' -and $Context.LogPath) {
            Write-Log -Message "[$written] $Message" -LogFile $Context.LogPath
        }
        return
    }

    if ($LogFile) {
        Write-Log -Message "[$written] $Message" -LogFile $LogFile
    }
    $colors = @{ ERROR = 'Red'; WARN = 'Yellow'; ACTION = 'Green'; PASS = 'Green'; SUMMARY = 'Cyan' }
    $line = '[{0:yyyy-MM-dd HH:mm:ss.fff}] [{1}] {2}' -f (Get-Date), $written, $Message
    switch ($HostStyle) {
        'Line' { if ($written -ne 'DEBUG') { Write-Host $line -ForegroundColor $(if ($colors.ContainsKey($written)) { $colors[$written] } else { 'Gray' }) } }
        'Echo' { Write-Host $line }
        'Message' {
            $tint = if ($PSBoundParameters.ContainsKey('Color')) { $Color } elseif ($colors.ContainsKey($written)) { $colors[$written] } else { 'Gray' }
            Write-Host $Message -ForegroundColor $tint
        }
        'Plain' {
            if ($written -in 'ERROR', 'WARN') { Write-Host $Message -ForegroundColor $colors[$written] } else { Write-Host $Message }
        }
        'Report' {
            switch ($written) {
                'WARN' { Write-Warning $Message }
                'ERROR' {
                    if ($ErrorLine) { Write-Host "  [ERROR] $Message" -ForegroundColor Red }
                    else {
                        # the caller's preference decides whether the error ends the run
                        Write-Error $Message -ErrorAction $PSCmdlet.SessionState.PSVariable.GetValue('ErrorActionPreference')
                    }
                }
                'DEBUG' { if ($ShowDetails) { Write-Host "  [DEBUG] $Message" -ForegroundColor DarkGray } }
                'ACTION' { Write-Host "  -> $Message" -ForegroundColor Green }
                'SUMMARY' { Write-Host $Message -ForegroundColor Cyan }
                default { Write-Host $Message }
            }
        }
        'Marks' {
            switch ($written) {
                'ERROR' { Write-Host "  [!] $Message" -ForegroundColor Red }
                'WARN' { Write-Host "  [*] $Message" -ForegroundColor Yellow }
                'ACTION' { Write-Host "  -> $Message" -ForegroundColor Cyan }
                'SUMMARY' { Write-Host "  [SUMMARY] $Message" -ForegroundColor Green }
                'DEBUG' { if ($ShowDetails) { Write-Host "  [d] $Message" -ForegroundColor DarkGray } }
                default { Write-Host $Message }
            }
        }
    }
    if ($ToHost) {
        switch ($written) {
            'WARN' { Write-Warning $Message }
            'ERROR' { Write-Error $Message -ErrorAction Continue }
            'DEBUG' { Write-Debug $Message }
            default { Write-Host ('[{0:yyyy-MM-dd HH:mm:ss.fff}] [{1}] {2}' -f (Get-Date), $written, $Message) }
        }
    }
}

function Write-LogHeader {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)] [psobject]$Context)
    Write-LogMessage -Context $Context -Message "$($Context.ScriptName) v$($Context.ScriptVersion)"
    if ($Context.LogEnabled -and $Context.LogPath) {
        Write-LogMessage -Context $Context -Message "Log file: $($Context.LogPath)"
    }
}

function Write-TraceLog {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)] [psobject]$Context,
        [Parameter(Mandatory = $true)] [string]$Message
    )
    Write-LogMessage -Context $Context -Message $Message -Level 'TRACE'
}

function Write-LogFinalStatus {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)] [psobject]$Context,
        [Parameter(Mandatory = $true)] [int]$Code,
        [string]$Message
    )
    $state = if ($Code -eq 0) { 'SUCCESS' } else { 'FAILURE' }
    Write-LogMessage -Context $Context -Level 'SUMMARY' -Message ('{0} v{1} - {2} {3:yyyy-MM-dd HH:mm:ss}' -f
        $Context.ScriptName, $Context.ScriptVersion, $state, (Get-Date))
    if ($Message) { Write-LogMessage -Context $Context -Level 'SUMMARY' -Message $Message }
    $Context.FinalStatusWritten = $true
}

function Invoke-InteractiveLogOffer {
    # Internal: after the final status an operator at the screen may open the log
    param([Parameter(Mandatory = $true)] [psobject]$Context)
    if (-not ($Context.Interactive -and $Context.FinalStatusWritten -and $Context.LogEnabled -and $Context.LogPath)) { return }
    if (-not [Environment]::UserInteractive -or [Console]::IsInputRedirected) { return }
    Write-Host "[INFO] Log available: $($Context.LogPath)"
    if ((Read-Host 'Open this log in Notepad++ now? [y/N]') -notmatch '^(y|yes)$') { return }
    $editor = Get-Command -Name 'notepad++' -ErrorAction SilentlyContinue
    if ($null -eq $editor) {
        Write-Host '[WARN] Notepad++ was not found in PATH.'
        return
    }
    Start-Process -FilePath $editor.Source -ArgumentList ('"{0}"' -f $Context.LogPath)
}

function Close-LogContext {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)] [psobject]$Context)
    if ($Context.Mode -eq 'Transcript' -and $Context.TranscriptStarted) {
        if (Get-Command -Name Stop-TraceTranscript -ErrorAction SilentlyContinue) { Stop-TraceTranscript }
        else { Stop-Transcript | Out-Null }
        $Context.TranscriptStarted = $false
    }
    Invoke-InteractiveLogOffer -Context $Context
}

function Initialize-LogContext {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ScriptName,
        [Parameter(Mandatory = $true)]
        [string]$ScriptVersion,
        [bool]$EnableLogging = $false,
        [bool]$EnableTrace = $false,
        [Alias("i")]
        [switch]$InteractiveMode,
        [switch]$NonInteractive,
        [switch]$RequireInteractiveModeInInteractiveHost,
        [string]$RepositoryName,
        [ValidateSet("File", "Transcript")]
        [string]$Mode = "File",
        [string]$LogRoot,
        [string]$LogFilePrefix
    )

    if ($NonInteractive) {
        $InteractiveMode = $false
    }
    elseif ($EnableTrace) {
        $InteractiveMode = $true
    }

    $isInteractiveHost = ($Host.Name -match "ConsoleHost|Visual Studio Code Host")
    if ($RequireInteractiveModeInInteractiveHost -and $isInteractiveHost -and -not $InteractiveMode) {
        throw "InteractiveMode (-i) is required in interactive host sessions."
    }

    $effectivePrefix = if ([string]::IsNullOrWhiteSpace($LogFilePrefix)) { $ScriptName } else { $LogFilePrefix }
    $effectiveRepositoryName = if ([string]::IsNullOrWhiteSpace($RepositoryName)) { "General" } else { $RepositoryName }
    $effectiveRoot = if ([string]::IsNullOrWhiteSpace($LogRoot)) {
        Join-Path (Get-PrivatePathValue -Name 'TempRoot') "$effectiveRepositoryName\$effectivePrefix\Logs"
    }
    else {
        $LogRoot
    }

    $logPath = ""
    $transcriptStarted = $false
    # REQ-LOG-003: a log that cannot be created switches logging off instead of ending the caller
    try {
        if ($EnableLogging) {
            if (-not (Test-Path -LiteralPath $effectiveRoot)) {
                New-Item -ItemType Directory -Path $effectiveRoot -Force | Out-Null
            }

            $logPath = Join-Path $effectiveRoot "$effectivePrefix-$((Get-Date).ToString('yyyyMMdd_HHmmss_fff')).log"
            if ($Mode -eq "File") {
                New-Item -ItemType File -Path $logPath -Force | Out-Null
            }
            else {
                if (Get-Command -Name Start-TraceTranscript -ErrorAction SilentlyContinue) {
                    Start-TraceTranscript -Path $logPath
                }
                else {
                    Start-Transcript -LiteralPath $logPath -Force | Out-Null
                }
                $transcriptStarted = $true
            }
        }
    } catch {
        Write-Warning "Logging is off: $($_.Exception.Message)"
        $EnableLogging = $false
        $logPath = ""
    }

    return [pscustomobject]@{
        ScriptName         = $ScriptName
        ScriptVersion      = $ScriptVersion
        LogEnabled         = $EnableLogging
        TraceEnabled       = $EnableTrace
        Interactive        = $InteractiveMode
        HostName           = $Host.Name
        RepositoryName     = $effectiveRepositoryName
        LogPath            = $logPath
        TranscriptStarted  = $transcriptStarted
        Mode               = $Mode
        LogRoot            = $effectiveRoot
        FinalStatusWritten = $false
        TimestampUtc       = (Get-Date).ToUniversalTime().ToString("o")
    }
}

Export-ModuleMember -Function Format-SessionLogFileName, Write-Log, Write-LogMessage, Initialize-LogContext, Write-LogHeader,
    Write-TraceLog, Write-LogFinalStatus, Close-LogContext
