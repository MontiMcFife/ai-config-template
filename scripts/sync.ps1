<#
.SYNOPSIS
    Synchronisiert Skills, Plugins, Hooks und MCP-Server aus diesem Dotfiles-Repository
    lokal für Google Antigravity (CLI + Desktop-App) und Claude Code.

.DESCRIPTION
    - Optionales `git pull --ff-only` mit `-Pull`
    - Verlinkt alle Ordner aus `skills/` (ohne führenden Unterstrich `_`) als
      NTFS-Directory-Junction nach:
        * ~/.gemini/config/skills/<name>   (Antigravity)
        * ~/.claude/skills/<name>          (Claude Code)
    - Verlinkt alle Ordner aus `plugins/` (ohne führenden Unterstrich `_`) als
      NTFS-Directory-Junction nach:
        * ~/.gemini/config/plugins/<name>  (Antigravity)
    - Synchronisiert `hooks/hooks.json` sauber in:
        * ~/.gemini/config/hooks.json      (Antigravity)
        * ~/.claude/settings.json          (Claude Code, andere Settings bleiben erhalten)
    - Merged `mcp/servers.json` (Single Source of Truth) sauber in:
        * ~/.gemini/config/mcp_config.json (Antigravity-Format)
        * ~/.claude.json                   (Claude-Code-Format, andere Keys bleiben erhalten)
    - Bestehende, nicht durch dotfiles verwaltete Skills, Plugins, Hooks und MCP-Server
      bleiben vollständig unberührt. Benötigt KEINE Administratorrechte.

.EXAMPLE
    .\scripts\sync.ps1
    Führt das lokale Verlinken sowie den Hook- und MCP-Sync aus.

.EXAMPLE
    .\scripts\sync.ps1 -Pull
    Führt zuerst `git pull --ff-only` aus und synchronisiert anschließend alles (für den nächtlichen Task).
#>

[CmdletBinding()]
param(
    [switch]$Pull,
    [switch]$SkipMcp,
    [switch]$SkipHooks,
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$LogFile = Join-Path $RepoRoot 'sync.log'
$HomeDir = $env:USERPROFILE

$AgyConfigRoot = Join-Path $HomeDir '.gemini\config'
$AgySkillsDir = Join-Path $AgyConfigRoot 'skills'
$AgyPluginsDir = Join-Path $AgyConfigRoot 'plugins'
$AgyMcpFile = Join-Path $AgyConfigRoot 'mcp_config.json'
$AgyHooksFile = Join-Path $AgyConfigRoot 'hooks.json'

$ClaudeDir = Join-Path $HomeDir '.claude'
$ClaudeSkillsDir = Join-Path $ClaudeDir 'skills'
$ClaudeSettingsFile = Join-Path $ClaudeDir 'settings.json'
$ClaudeJsonFile = Join-Path $HomeDir '.claude.json'

$StateFile = Join-Path $HomeDir '.gemini\dotfiles-sync-state.json'

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO'
    )
    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $line = "[$timestamp] [$Level] $Message"
    Write-Host $line
    if (-not $DryRun) {
        Add-Content -Path $LogFile -Value $line -Encoding UTF8
    }
}

function ConvertTo-OrderedHashtable {
    param([Parameter(ValueFromPipeline)]$InputObject)
    if ($null -eq $InputObject) { return $null }
    if ($InputObject -is [System.Collections.IDictionary]) {
        $ht = [ordered]@{}
        foreach ($key in $InputObject.Keys) {
            $ht[$key] = ConvertTo-OrderedHashtable $InputObject[$key]
        }
        return $ht
    }
    if ($InputObject -is [PSCustomObject]) {
        $ht = [ordered]@{}
        foreach ($prop in $InputObject.PSObject.Properties) {
            $ht[$prop.Name] = ConvertTo-OrderedHashtable $prop.Value
        }
        return $ht
    }
    if (($InputObject -is [System.Collections.IEnumerable]) -and -not ($InputObject -is [string])) {
        $list = @()
        foreach ($item in $InputObject) {
            $list += ,(ConvertTo-OrderedHashtable $item)
        }
        return ,$list
    }
    return $InputObject
}

function Read-JsonFileAsHashtable {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        return [ordered]@{}
    }
    $raw = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    if ([string]::IsNullOrWhiteSpace($raw)) {
        return [ordered]@{}
    }
    $parsed = $raw | ConvertFrom-Json
    return ConvertTo-OrderedHashtable $parsed
}

function Write-JsonFileNoBom {
    param(
        [string]$Path,
        [Parameter(Mandatory)]$Data
    )
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) {
        if (-not $DryRun) {
            New-Item -ItemType Directory -Path $parent -Force | Out-Null
        }
    }
    $json = ($Data | ConvertTo-Json -Depth 20) + "`n"
    if ($DryRun) {
        Write-Log "[DryRun] Würde schreiben: $Path"
        return
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $json, $utf8NoBom)
}

function Normalize-WindowsPath {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return '' }
    $p = $Path -replace '^\\\?\?\\', ''
    return $p.TrimEnd('\').ToLowerInvariant()
}

function Get-JunctionTarget {
    param([System.IO.FileSystemInfo]$Item)
    if ($null -eq $Item) { return $null }
    $isReparse = ($Item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0
    if (-not $isReparse) { return $null }
    $targets = @($Item.Target)
    if ($targets.Count -gt 0 -and -not [string]::IsNullOrWhiteSpace($targets[0])) {
        return $targets[0]
    }
    return $null
}

function Sync-DirectoryJunctions {
    param(
        [string]$SourceRoot,
        [string]$TargetRoot,
        [string]$Label
    )

    if (-not (Test-Path -LiteralPath $SourceRoot)) {
        Write-Log "Quellordner nicht gefunden, überspringe ${Label}: $SourceRoot" 'WARN'
        return
    }

    if (-not (Test-Path -LiteralPath $TargetRoot)) {
        if ($DryRun) {
            Write-Log "[DryRun] Würde Zielordner erstellen: $TargetRoot"
        } else {
            New-Item -ItemType Directory -Path $TargetRoot -Force | Out-Null
        }
    }

    $normSourceRoot = Normalize-WindowsPath $SourceRoot

    # Alle aktiven Unterordner (ohne führenden Unterstrich _)
    $sourceDirs = @(Get-ChildItem -LiteralPath $SourceRoot -Directory | Where-Object { -not $_.Name.StartsWith('_') })
    $desiredNames = @{}

    foreach ($dir in $sourceDirs) {
        $desiredNames[$dir.Name.ToLowerInvariant()] = $true
        $linkPath = Join-Path $TargetRoot $dir.Name
        $normSourceDir = Normalize-WindowsPath $dir.FullName

        if (Test-Path -LiteralPath $linkPath) {
            $existing = Get-Item -LiteralPath $linkPath -Force
            $existingTarget = Get-JunctionTarget $existing
            if ($null -ne $existingTarget) {
                if ((Normalize-WindowsPath $existingTarget) -eq $normSourceDir) {
                    continue
                }
                Write-Log "Aktualisiere Junction ($Label): $linkPath -> $($dir.FullName)"
                if (-not $DryRun) {
                    [System.IO.Directory]::Delete($linkPath, $false)
                    New-Item -ItemType Junction -Path $linkPath -Target $dir.FullName | Out-Null
                }
            } else {
                Write-Log "Überspringe '$($dir.Name)' in $TargetRoot (existiert bereits als regulärer Ordner, kein Dotfiles-Link)." 'WARN'
            }
        } else {
            Write-Log "Verlinke $Label '$($dir.Name)': $linkPath -> $($dir.FullName)"
            if (-not $DryRun) {
                New-Item -ItemType Junction -Path $linkPath -Target $dir.FullName | Out-Null
            }
        }
    }

    # Verwaiste Junctions bereinigen, die noch auf dieses Repo zeigen
    if (Test-Path -LiteralPath $TargetRoot) {
        $existingItems = @(Get-ChildItem -LiteralPath $TargetRoot -Force)
        foreach ($item in $existingItems) {
            $target = Get-JunctionTarget $item
            if ($null -eq $target) { continue }

            $normTarget = Normalize-WindowsPath $target
            if ($normTarget.StartsWith($normSourceRoot + '\') -and -not $desiredNames.ContainsKey($item.Name.ToLowerInvariant())) {
                Write-Log "Entferne veraltete Junction ($Label): $($item.FullName)"
                if (-not $DryRun) {
                    [System.IO.Directory]::Delete($item.FullName, $false)
                }
            }
        }
    }
}

function Convert-ServerForAntigravity {
    param([System.Collections.IDictionary]$Server)
    $copy = [ordered]@{}
    foreach ($key in $Server.Keys) {
        # Antigravity benötigt das Claude-spezifische Feld "type" nicht
        if ($key -eq 'type') { continue }
        $copy[$key] = $Server[$key]
    }
    return $copy
}

function Convert-ServerForClaude {
    param([System.Collections.IDictionary]$Server)
    $copy = [ordered]@{}
    if (-not $Server.Contains('type')) {
        if ($Server.Contains('url') -or $Server.Contains('serverUrl')) {
            $copy['type'] = 'http'
        } elseif ($Server.Contains('command')) {
            $copy['type'] = 'stdio'
        }
    }
    foreach ($key in $Server.Keys) {
        if ($key -eq 'serverUrl' -and -not $Server.Contains('url')) {
            $copy['url'] = $Server[$key]
            continue
        }
        $copy[$key] = $Server[$key]
    }
    return $copy
}

function Sync-McpConfigs {
    $sourceMcpPath = Join-Path $RepoRoot 'mcp\servers.json'
    if (-not (Test-Path -LiteralPath $sourceMcpPath)) {
        Write-Log "Keine mcp/servers.json gefunden, überspringe MCP-Sync." 'WARN'
        return
    }

    $sourceData = Read-JsonFileAsHashtable $sourceMcpPath
    $sourceServers = [ordered]@{}
    if ($sourceData.Contains('mcpServers') -and ($sourceData['mcpServers'] -is [System.Collections.IDictionary])) {
        $sourceServers = $sourceData['mcpServers']
    }

    # Bisher von dotfiles verwaltete Server laden (für sauberes Entfernen gelöschter Einträge)
    $state = Read-JsonFileAsHashtable $StateFile
    $previouslyManaged = @()
    if ($state.Contains('managedMcpServers') -and $null -ne $state['managedMcpServers']) {
        $previouslyManaged = @($state['managedMcpServers'])
    }
    $currentManaged = @($sourceServers.Keys)

    # 1) Antigravity: ~/.gemini/config/mcp_config.json
    $agyConfig = Read-JsonFileAsHashtable $AgyMcpFile
    if (-not $agyConfig.Contains('mcpServers') -or -not ($agyConfig['mcpServers'] -is [System.Collections.IDictionary])) {
        $agyConfig['mcpServers'] = [ordered]@{}
    }
    foreach ($oldName in $previouslyManaged) {
        if (-not $sourceServers.Contains($oldName) -and $agyConfig['mcpServers'].Contains($oldName)) {
            $agyConfig['mcpServers'].Remove($oldName)
            Write-Log "MCP-Server aus Antigravity entfernt: $oldName"
        }
    }
    foreach ($name in $currentManaged) {
        $agyConfig['mcpServers'][$name] = Convert-ServerForAntigravity $sourceServers[$name]
    }
    if ($currentManaged.Count -gt 0 -or $previouslyManaged.Count -gt 0) {
        Write-JsonFileNoBom -Path $AgyMcpFile -Data $agyConfig
        Write-Log "Antigravity MCP synchronisiert ($($currentManaged.Count) verwaltete Server): $AgyMcpFile"
    }

    # 2) Claude Code: ~/.claude.json (nur mcpServers anfassen, übrigen State erhalten!)
    $claudeConfig = Read-JsonFileAsHashtable $ClaudeJsonFile
    if (-not $claudeConfig.Contains('mcpServers') -or -not ($claudeConfig['mcpServers'] -is [System.Collections.IDictionary])) {
        $claudeConfig['mcpServers'] = [ordered]@{}
    }
    foreach ($oldName in $previouslyManaged) {
        if (-not $sourceServers.Contains($oldName) -and $claudeConfig['mcpServers'].Contains($oldName)) {
            $claudeConfig['mcpServers'].Remove($oldName)
            Write-Log "MCP-Server aus Claude Code entfernt: $oldName"
        }
    }
    foreach ($name in $currentManaged) {
        $claudeConfig['mcpServers'][$name] = Convert-ServerForClaude $sourceServers[$name]
    }
    if ($currentManaged.Count -gt 0 -or $previouslyManaged.Count -gt 0) {
        Write-JsonFileNoBom -Path $ClaudeJsonFile -Data $claudeConfig
        Write-Log "Claude Code MCP synchronisiert ($($currentManaged.Count) verwaltete Server): $ClaudeJsonFile"
    }

    # State aktualisieren
    $state['managedMcpServers'] = @($currentManaged)
    $state['lastSync'] = (Get-Date -Format 'o')
    $state['repoRoot'] = $RepoRoot
    Write-JsonFileNoBom -Path $StateFile -Data $state
}

function Sync-Hooks {
    $hooksRoot = Join-Path $RepoRoot 'hooks'
    $sourceHooksPath = Join-Path $hooksRoot 'hooks.json'
    if (-not (Test-Path -LiteralPath $sourceHooksPath)) {
        Write-Log "Keine hooks/hooks.json gefunden, überspringe Hook-Sync." 'WARN'
        return
    }

    $sourceData = Read-JsonFileAsHashtable $sourceHooksPath
    $sourceHooks = [ordered]@{}
    if ($sourceData.Contains('hooks') -and ($sourceData['hooks'] -is [System.Collections.IDictionary])) {
        $sourceHooks = $sourceData['hooks']
    }

    $state = Read-JsonFileAsHashtable $StateFile
    $previouslyManagedHooks = @()
    if ($state.Contains('managedHooks') -and $null -ne $state['managedHooks']) {
        $previouslyManagedHooks = @($state['managedHooks'])
    }
    $currentManagedHooks = @($sourceHooks.Keys)

    # 1) Antigravity: ~/.gemini/config/hooks.json
    $agyHooks = Read-JsonFileAsHashtable $AgyHooksFile
    foreach ($oldHook in $previouslyManagedHooks) {
        if (-not $sourceHooks.Contains($oldHook) -and $agyHooks.Contains($oldHook)) {
            $agyHooks.Remove($oldHook)
            Write-Log "Hook aus Antigravity entfernt: $oldHook"
        }
    }

    $claudeHooksByEvent = [ordered]@{}

    foreach ($hookName in $currentManagedHooks) {
        $def = $sourceHooks[$hookName]
        $isEnabled = $true
        if ($def.Contains('enabled') -and $null -ne $def['enabled']) {
            $isEnabled = [bool]$def['enabled']
        }
        $eventName = if ($def.Contains('event') -and $def['event']) { [string]$def['event'] } else { 'PreToolUse' }
        $timeout = if ($def.Contains('timeout') -and $def['timeout']) { [int]$def['timeout'] } else { 10 }

        $command = ''
        if ($def.Contains('script') -and $def['script']) {
            $scriptPath = Join-Path $hooksRoot ([string]$def['script'])
            $command = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$scriptPath`""
        } elseif ($def.Contains('command') -and $def['command']) {
            $command = [string]$def['command']
        } else {
            Write-Log "Hook '$hookName' hat weder 'script' noch 'command', überspringe." 'WARN'
            continue
        }

        $handler = [ordered]@{
            type    = 'command'
            command = $command
            timeout = $timeout
        }

        # Antigravity-Eintrag aufbauen
        $agyEntry = [ordered]@{
            enabled = $isEnabled
        }
        if ($eventName -in @('PreToolUse', 'PostToolUse')) {
            $agyMatcher = if ($def.Contains('antigravityMatcher') -and $null -ne $def['antigravityMatcher']) {
                [string]$def['antigravityMatcher']
            } else {
                '*'
            }
            $agyEntry[$eventName] = @(
                [ordered]@{
                    matcher = $agyMatcher
                    hooks   = @($handler)
                }
            )
        } else {
            $agyEntry[$eventName] = @($handler)
        }
        $agyHooks[$hookName] = $agyEntry

        # Claude-Code-Eintrag vormerken (nur wenn enabled)
        if ($isEnabled) {
            if (-not $claudeHooksByEvent.Contains($eventName)) {
                $claudeHooksByEvent[$eventName] = @()
            }
            $claudeMatcher = if ($def.Contains('claudeMatcher') -and $null -ne $def['claudeMatcher']) {
                [string]$def['claudeMatcher']
            } else {
                '*'
            }
            $claudeHooksByEvent[$eventName] += ,[ordered]@{
                matcher = $claudeMatcher
                hooks   = @($handler)
            }
        }
    }

    if ($currentManagedHooks.Count -gt 0 -or $previouslyManagedHooks.Count -gt 0) {
        Write-JsonFileNoBom -Path $AgyHooksFile -Data $agyHooks
        Write-Log "Antigravity Hooks synchronisiert ($($currentManagedHooks.Count) verwaltete Hooks): $AgyHooksFile"
    }

    # 2) Claude Code: ~/.claude/settings.json (andere Settings & fremde Hooks bleiben unberührt!)
    $claudeSettings = Read-JsonFileAsHashtable $ClaudeSettingsFile
    if (-not $claudeSettings.Contains('hooks') -or -not ($claudeSettings['hooks'] -is [System.Collections.IDictionary])) {
        $claudeSettings['hooks'] = [ordered]@{}
    }

    $normHooksRoot = (Normalize-WindowsPath $hooksRoot) + '\'
    $allClaudeEvents = @($claudeSettings['hooks'].Keys) + @($claudeHooksByEvent.Keys) | Select-Object -Unique

    foreach ($evt in $allClaudeEvents) {
        $existingGroups = @()
        if ($claudeSettings['hooks'].Contains($evt) -and $null -ne $claudeSettings['hooks'][$evt]) {
            $existingGroups = @($claudeSettings['hooks'][$evt])
        }

        # Nur nicht-dotfiles Gruppen behalten
        $keptGroups = @()
        foreach ($group in $existingGroups) {
            $isDotfilesGroup = $false
            if (($group -is [System.Collections.IDictionary]) -and $group.Contains('hooks') -and $null -ne $group['hooks']) {
                foreach ($h in @($group['hooks'])) {
                    if (($h -is [System.Collections.IDictionary]) -and $h.Contains('command')) {
                        $cmdNorm = ([string]$h['command']).ToLowerInvariant()
                        if ($cmdNorm.Contains($normHooksRoot)) {
                            $isDotfilesGroup = $true
                            break
                        }
                    }
                }
            }
            if (-not $isDotfilesGroup) {
                $keptGroups += ,$group
            }
        }

        $newGroups = @()
        if ($claudeHooksByEvent.Contains($evt)) {
            $newGroups = @($claudeHooksByEvent[$evt])
        }

        $merged = @($keptGroups) + @($newGroups)
        if ($merged.Count -gt 0) {
            $claudeSettings['hooks'][$evt] = $merged
        } elseif ($claudeSettings['hooks'].Contains($evt)) {
            $claudeSettings['hooks'].Remove($evt)
        }
    }

    if ($currentManagedHooks.Count -gt 0 -or $previouslyManagedHooks.Count -gt 0) {
        Write-JsonFileNoBom -Path $ClaudeSettingsFile -Data $claudeSettings
        Write-Log "Claude Code Hooks synchronisiert: $ClaudeSettingsFile"
    }

    # State aktualisieren
    $state['managedHooks'] = @($currentManagedHooks)
    $state['lastSync'] = (Get-Date -Format 'o')
    $state['repoRoot'] = $RepoRoot
    Write-JsonFileNoBom -Path $StateFile -Data $state
}

# --- Hauptablauf ---
Write-Log "=== Starte Dotfiles-Sync ($RepoRoot) ==="

if ($Pull) {
    $gitDir = Join-Path $RepoRoot '.git'
    if (-not (Test-Path -LiteralPath $gitDir)) {
        Write-Log "Kein Git-Repository unter $RepoRoot gefunden (.git fehlt). Überspringe git pull." 'WARN'
    } else {
        Write-Log "Führe 'git pull --ff-only' aus..."
        if (-not $DryRun) {
            $gitOutput = & git -C $RepoRoot pull --ff-only 2>&1
            $gitExit = $LASTEXITCODE
            foreach ($line in $gitOutput) {
                Write-Log "git: $line"
            }
            if ($gitExit -ne 0) {
                Write-Log "git pull fehlgeschlagen (ExitCode $gitExit). Breche Sync ab, um lokale Daten nicht zu beschädigen." 'ERROR'
                exit $gitExit
            }
        } else {
            Write-Log "[DryRun] Würde ausführen: git -C `"$RepoRoot`" pull --ff-only"
        }
    }
}

# Skills für Antigravity + Claude Code
Sync-DirectoryJunctions -SourceRoot (Join-Path $RepoRoot 'skills') -TargetRoot $AgySkillsDir -Label 'Antigravity-Skill'
Sync-DirectoryJunctions -SourceRoot (Join-Path $RepoRoot 'skills') -TargetRoot $ClaudeSkillsDir -Label 'Claude-Skill'

# Plugins für Antigravity (Claude-Plugins werden per Plugin-Dir/CLI genutzt, siehe README)
Sync-DirectoryJunctions -SourceRoot (Join-Path $RepoRoot 'plugins') -TargetRoot $AgyPluginsDir -Label 'Antigravity-Plugin'

# Hooks für Antigravity + Claude Code
if (-not $SkipHooks) {
    Sync-Hooks
}

# MCP-Server für Antigravity + Claude Code
if (-not $SkipMcp) {
    Sync-McpConfigs
}

Write-Log "=== Dotfiles-Sync abgeschlossen ==="
