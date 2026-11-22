<#
.SYNOPSIS
    Installs pending Windows security and critical updates with PSWindowsUpdate.

.DESCRIPTION
    Searches Microsoft Update (Windows plus other Microsoft products such as Office)
    for updates in the "Security Updates" and "Critical Updates" categories, excluding
    drivers, and installs them without rebooting.

    Windows Update requires an elevated session, so when the current session is not
    elevated the script relaunches itself through UAC with -Elevate.

.PARAMETER Elevate
    Relaunch the script elevated when the current session is not an administrator.

.PARAMETER Pause
    Wait for Enter before exiting. Used for the elevated window so its output stays
    visible.

.EXAMPLE
    .\Install-WindowsSecurityUpdates.ps1 -Elevate

.EXAMPLE
    # From an elevated shell, install and keep the console open:
    .\Install-WindowsSecurityUpdates.ps1 -Pause
#>

[CmdletBinding()]
param (
    [switch]$Elevate,
    [switch]$Pause
)

$ErrorActionPreference = 'Stop'

function Test-Elevated {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
        [Security.Principal.WindowsBuiltInRole]::Administrator
    )
}

function Complete-Run {
    if ($Pause) {
        Write-Host "`nPress Enter to close..."
        [void][Console]::ReadLine()
    }
}

# 1. Windows Update only works from an elevated process
if (-not (Test-Elevated)) {
    if (-not $Elevate) {
        Write-Warning 'Windows security updates require an elevated (Administrator) PowerShell session. Re-run with -Elevate.'
        Complete-Run
        return
    }

    Write-Host 'Windows security updates need Administrator rights. Relaunching elevated...' -ForegroundColor Yellow
    $arguments = @(
        '-NoProfile'
        '-ExecutionPolicy', 'Bypass'
        '-File', "`"$PSCommandPath`""
        '-Pause'
    )

    try {
        $process = Start-Process -FilePath (Get-Process -Id $PID).Path -Verb RunAs -Wait -PassThru -ArgumentList $arguments
        if ($process.ExitCode -ne 0) {
            Write-Warning "The elevated Windows Update run exited with code $($process.ExitCode)."
        }
    }
    catch {
        Write-Warning "Elevation was cancelled or failed: $($_.Exception.Message)"
    }

    return
}

# 2. PSWindowsUpdate is installed in user scope (Documents\PowerShell\Modules) and is
#    visible to an elevated process running as the same user. Import-Module is required:
#    Install-WindowsUpdate is an alias declared in the module's nested .psm1, which
#    command auto-loading does not discover on its own.
if (-not (Get-Module -ListAvailable -Name PSWindowsUpdate)) {
    Write-Warning 'PSWindowsUpdate is not installed. Install it with: Install-Module PSWindowsUpdate -Scope CurrentUser'
    Complete-Run
    return
}

try {
    Import-Module PSWindowsUpdate -ErrorAction Stop
}
catch {
    Write-Warning "PSWindowsUpdate failed to load: $($_.Exception.Message)"
    Complete-Run
    return
}

# 3. Only security and critical updates, never drivers, never an automatic reboot
$updateArgs = @{
    MicrosoftUpdate = $true
    Category        = @('Security Updates', 'Critical Updates')
    NotCategory     = @('Drivers')
    AcceptAll       = $true
    IgnoreReboot    = $true
    Install         = $true
}

try {
    Write-Host 'Searching Microsoft Update for security and critical updates...' -ForegroundColor Cyan
    $installed = @(Get-WindowsUpdate @updateArgs)
}
catch {
    Write-Warning "Windows security update run failed: $($_.Exception.Message)"
    Complete-Run
    return
}

if ($installed.Count -eq 0) {
    Write-Host 'No security updates available.' -ForegroundColor Green
}
else {
    Write-Host "`nWindows security update run finished ($($installed.Count) update(s))." -ForegroundColor Green
}

# 4. Report a pending restart instead of forcing one
try {
    $reboot = Get-WURebootStatus -Silent -ErrorAction Stop
    if ($reboot -and $reboot.RebootRequired) {
        Write-Host 'A restart is required to finish installing updates.' -ForegroundColor Yellow
    }
}
catch {
    # Reboot status is informational only; never fail the update run over it
}

Complete-Run
