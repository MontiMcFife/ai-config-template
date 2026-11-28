<#
.SYNOPSIS
    Registriert eine Windows-Aufgabe in der Aufgabenplanung (Task Scheduler),
    die täglich (Standard: 03:00 Uhr) automatisch `git pull --ff-only` und den
    Dotfiles-Sync für Antigravity & Claude Code ausführt.

.EXAMPLE
    .\scripts\register-nightly-sync.ps1
    Registriert den Task für täglich 03:00 Uhr (+ Nachholen bei verpasstem Start).

.EXAMPLE
    .\scripts\register-nightly-sync.ps1 -Time "03:00" -AlsoAtLogon
    Startet zusätzlich bei jeder Windows-Anmeldung.

.EXAMPLE
    .\scripts\register-nightly-sync.ps1 -Unregister
    Entfernt die geplante Aufgabe wieder.
#>

[CmdletBinding()]
param(
    [string]$TaskName = 'Dotfiles-AI-Sync',
    [string]$Time = '03:00',
    [switch]$AlsoAtLogon,
    [switch]$Unregister
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if ($Unregister) {
    $existing = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($existing) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        Write-Host "Aufgabe '$TaskName' wurde entfernt."
    } else {
        Write-Host "Aufgabe '$TaskName' existiert nicht."
    }
    exit 0
}

$SyncScript = (Resolve-Path (Join-Path $PSScriptRoot 'sync.ps1')).Path
$Arguments = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$SyncScript`" -Pull"

$Action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $Arguments

$Triggers = @()
$Triggers += New-ScheduledTaskTrigger -Daily -At $Time
if ($AlsoAtLogon) {
    $Triggers += New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
}

$Settings = New-ScheduledTaskSettingsSet `
    -StartWhenAvailable `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 5) `
    -MultipleInstances IgnoreNew

$Principal = New-ScheduledTaskPrincipal `
    -UserId $env:USERNAME `
    -LogonType Interactive `
    -RunLevel Limited

Register-ScheduledTask `
    -TaskName $TaskName `
    -Action $Action `
    -Trigger $Triggers `
    -Settings $Settings `
    -Principal $Principal `
    -Description "Synchronisiert täglich per git pull --ff-only alle Skills, Plugins und MCP-Server aus dem Dotfiles-Repo für Antigravity und Claude Code." `
    -Force | Out-Null

Write-Host "Aufgabe '$TaskName' wurde erfolgreich registriert!"
Write-Host "  Zeitplan : Täglich um $Time Uhr (+ Nachholen nach Standby/Aus)"
if ($AlsoAtLogon) {
    Write-Host "  Extra    : Zusätzlich bei Windows-Anmeldung"
}
Write-Host "  Skript   : $SyncScript -Pull"
Write-Host ""
Write-Host "Zum sofortigen Testen:"
Write-Host "  Start-ScheduledTask -TaskName '$TaskName'"
