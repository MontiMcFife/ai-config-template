<#
.SYNOPSIS
    Dual-Engine PreToolUse Hook (Antigravity + Claude Code):
    Blockiert Zugriffe auf .env-Dateien, Zertifikate/Private Keys (.pfx, .cer,
    .p12, .pem, .key, .crt, .jks, SSH-Keys usw.) sowie gängige Secret- und
    Credential-Dateien – sowohl direkt über Dateitools als auch über Shell-Befehle
    oder geschriebene Skripte (z. B. `cat .env`, `Get-Content cert.pfx`, `open("secrets.json")`).

.DESCRIPTION
    Erkennt automatisch anhand des JSON-Payloads auf stdin, ob der Aufruf von
    Google Antigravity (`toolCall`) oder Claude Code (`tool_name`/`tool_input`)
    stammt und antwortet im jeweils erwarteten Protokoll:
      - Antigravity: stdout `{"decision":"deny","reason":"..."}` (ExitCode 0)
      - Claude Code: stderr `<Begründung>` (ExitCode 2)

    Unkritische Vorlagen (`.example`, `.sample`, `.template`, `.dist`, `.schema`)
    sowie öffentliche SSH-Keys (`*.pub`) bleiben erlaubt.
#>

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Sicher erlaubte Vorlagen-Endungen (enthalten keine echten Secrets)
$SafeTemplateSuffixRegex = '(?i)([A-Za-z0-9._-]+)\.(example|sample|template|dist|schema)(?=$|[\\/:"''`\s),;])'

# --- Sensible Datei-Muster (kombiniert für Pfad-, Shell- & Skript-Prüfung) ---
# 1) .env und .env.*
$PatternEnv = '\.env(\.[A-Za-z0-9._-]+)?'

# 2) Zertifikate, Private Keys, Keystores, Passwort-Tresore
$PatternCertsAndKeys = '[A-Za-z0-9._*-]+\.(pfx|p12|cer|crt|pem|key|der|csr|p8|p7b|p7c|jks|keystore|truststore|kdb|kdbx|ppk|ovpn|age|gpg|asc)'

# 3) SSH Private Keys (ohne .pub)
$PatternSshPrivateKeys = '(id_rsa|id_ed25519|id_ecdsa|id_dsa|id_xmss)(?!\.pub\b)'

# 4) Gängige Secret-, Token- & Credential-Dateien
$PatternSecretFiles = '(' + (@(
    '\.secrets?',
    'secrets?\.(json|ya?ml|toml|xml|ini|txt|conf|cfg)',
    '[A-Za-z0-9._*-]+\.secrets?\.(json|ya?ml|toml|xml|ini|txt)',
    'appsettings\.secrets\.json',
    'appsettings\.[A-Za-z0-9._-]+\.local\.json',
    '\.credentials',
    'credentials\.(json|ya?ml|ini|toml|xml|txt|yml\.enc)',
    '[A-Za-z0-9._*-]*service[-_]account[A-Za-z0-9._*-]*\.json',
    'application_default_credentials\.json',
    'firebase-adminsdk[A-Za-z0-9._*-]*\.json',
    'master\.key',
    '\.npmrc',
    '\.pypirc',
    '\.?netrc',
    '_netrc',
    '\.htpasswd',
    '\.pgpass',
    '\.my\.cnf',
    '\.dockercfg',
    '\.docker[\\/]+config\.json',
    '\.kube[\\/]+config',
    'kubeconfig(\.(ya?ml|json))?',
    '\.aws[\\/]+credentials',
    '[A-Za-z0-9._*-]+\.tfvars',
    'terraform\.tfstate(\.backup)?'
) -join '|') + ')'

$CombinedSensitiveTarget = '(?:{0}|{1}|{2}|{3})' -f $PatternEnv, $PatternCertsAndKeys, $PatternSshPrivateKeys, $PatternSecretFiles

# Grenze vor/nach einem Dateinamen/Pfad-Segment
$SensitivePathRegex = '(?i)(^|[\\/:"''`\s=,(;]){0}(?=$|[\\/:"''`\s),;])' -f $CombinedSensitiveTarget

# Shell-Befehle, die Dateien auslesen, kopieren, decodieren oder versenden
$ShellReadCmdRegex = '(?i)\b(cat|type|more|less|head|tail|get-content|gc|cat\.exe|sed|awk|grep|egrep|fgrep|rg|ripgrep|select-string|sls|strings|base64|xxd|od|hexdump|certutil|openssl|cp|copy|copy-item|cpi|mv|move-item|curl|wget|invoke-webrequest|iwr|invoke-restmethod|irm|printenv|import-pfxcertificate)\b'

# Code-Aufrufe in geschriebenen/editierten Skripten, die gezielt eine geschützte Datei per String-Literal lesen
$CodeDirectSecretReadRegex = '(?i)(open|readfile|readfilesync|readalltext|readalllines|readallbytes|file_get_contents|ioutil\.readfile|os\.readfile|path|get-content|gc|import-pfxcertificate|x509certificate2?)\s*\([^)\r\n]*[''"`][^''"`\r\n]*{0}[''"`]' -f $CombinedSensitiveTarget

# Shell-Zeilen innerhalb von Skripten, die geschützte Dateien auslesen/dumpen
$ScriptShellSecretDumpRegex = '(?i)\b(cat|type|more|less|head|tail|get-content|gc|sed|awk|grep|rg|select-string|sls|base64|xxd|certutil|openssl|cp|copy|copy-item|curl|invoke-webrequest|iwr)\b[^\r\n]*([\\/:"''`\s=]|\b){0}(?=$|[\\/:"''`\s),;])' -f $CombinedSensitiveTarget

function Strip-SafeTemplates {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    return [regex]::Replace($Text, $SafeTemplateSuffixRegex, '__SAFE_TEMPLATE__')
}

function Get-SensitiveMatch {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    $cleaned = Strip-SafeTemplates $Value
    $m = [regex]::Match($cleaned, $SensitivePathRegex)
    if ($m.Success) {
        return $m.Value.Trim(' ', '"', "'", '`', '/', '\', ':', '=', ',', '(', ';')
    }
    return $null
}

function Test-SensitiveShellCommand {
    param([string]$Command)
    if ([string]::IsNullOrWhiteSpace($Command)) { return $null }
    $cleaned = Strip-SafeTemplates $Command

    # 1) Direkte Referenz auf geschützte Datei oder Wildcard wie *.pfx / .env*
    $match = Get-SensitiveMatch $cleaned
    if ($null -ne $match) { return $match }

    if ([regex]::IsMatch($cleaned, '(?i)(^|[\s"'';&|=(/<>\\])\.env\*')) {
        return '.env*'
    }
    if ([regex]::IsMatch($cleaned, '(?i)\*\.(env|pfx|p12|cer|crt|pem|key|jks|keystore|ppk|kdbx|tfvars)\b')) {
        return 'wildcard-secret'
    }
    # 2) Verschleierte Wildcards wie `cat *env*` oder `Get-Content *secret*`
    if ([regex]::IsMatch($cleaned, $ShellReadCmdRegex) -and [regex]::IsMatch($cleaned, '(?i)\*(env|secret|credential|cert|pfx|pem|key)\*')) {
        return 'wildcard-read'
    }
    return $null
}

function Test-SensitiveScriptContent {
    param([string]$Content)
    if ([string]::IsNullOrWhiteSpace($Content)) { return $null }
    $cleaned = Strip-SafeTemplates $Content

    $m1 = [regex]::Match($cleaned, $ScriptShellSecretDumpRegex)
    if ($m1.Success) { return $m1.Value.Trim() }

    $m2 = [regex]::Match($cleaned, $CodeDirectSecretReadRegex)
    if ($m2.Success) { return $m2.Value.Trim() }

    return $null
}

function Send-Decision {
    param(
        [ValidateSet('antigravity', 'claude')]
        [string]$Engine,
        [bool]$Allow,
        [string]$Reason = ''
    )

    if ($Engine -eq 'antigravity') {
        if ($Allow) {
            [Console]::Out.WriteLine('{"decision":"allow"}')
        } else {
            $payload = @{
                decision = 'deny'
                reason   = $Reason
            } | ConvertTo-Json -Compress
            [Console]::Out.WriteLine($payload)
        }
        exit 0
    } else {
        if ($Allow) {
            exit 0
        } else {
            [Console]::Error.WriteLine($Reason)
            exit 2
        }
    }
}

function Get-PropValue {
    param($Obj, [string[]]$Names)
    if ($null -eq $Obj) { return $null }
    foreach ($name in $Names) {
        $prop = $Obj.PSObject.Properties | Where-Object { $_.Name -ieq $name } | Select-Object -First 1
        if ($null -ne $prop -and $null -ne $prop.Value) {
            return $prop.Value
        }
    }
    return $null
}

# --- Stdin lesen ---
$rawInput = [Console]::In.ReadToEnd()
if ([string]::IsNullOrWhiteSpace($rawInput)) {
    exit 0
}

try {
    $data = $rawInput | ConvertFrom-Json
} catch {
    [Console]::Error.WriteLine("Hook-Fehler: Ungültiges JSON empfangen. Aktion aus Sicherheitsgründen blockiert.")
    exit 2
}

# Engine automatisch erkennen
$engine = 'claude'
$toolName = ''
$toolArgs = $null

$hasToolCall = $null -ne ($data.PSObject.Properties | Where-Object { $_.Name -eq 'toolCall' } | Select-Object -First 1)
if ($hasToolCall -and $null -ne $data.toolCall) {
    $engine = 'antigravity'
    $toolName = [string](Get-PropValue $data.toolCall @('name'))
    $toolArgs = Get-PropValue $data.toolCall @('args')
} else {
    $engine = 'claude'
    $toolName = [string](Get-PropValue $data @('tool_name', 'toolName'))
    $toolArgs = Get-PropValue $data @('tool_input', 'toolInput')
}

$toolLower = $toolName.ToLowerInvariant()

# 1) Pfad-basierte Prüfungen (Datei lesen/schreiben/suchen)
$pathValue = Get-PropValue $toolArgs @('Path', 'file_path', 'path', 'TargetFile', 'DirectoryPath', 'SearchPath', 'notebook_path')
if ($null -ne $pathValue) {
    $hit = Get-SensitiveMatch ([string]$pathValue)
    if ($null -ne $hit) {
        Send-Decision -Engine $engine -Allow $false -Reason "Blockiert durch Secret-Schutz-Hook: Zugriff auf '$pathValue' (Treffer: '$hit') ist nicht erlaubt (.env, Zertifikate, Private Keys & Secret-Dateien sind geschützt)."
    }
}

# Suchmuster (Grep / Glob / find_by_name)
$patternValue = Get-PropValue $toolArgs @('Pattern', 'glob', 'Query', 'Includes')
if ($null -ne $patternValue) {
    $patternText = if ($patternValue -is [System.Array]) { $patternValue -join ' ' } else { [string]$patternValue }
    $hit = Get-SensitiveMatch $patternText
    if ($null -ne $hit) {
        Send-Decision -Engine $engine -Allow $false -Reason "Blockiert durch Secret-Schutz-Hook: Suchmuster darf keine geschützten Secret-/Zertifikatsdateien anvisieren ('$hit')."
    }
}

# 2) Shell-Befehl prüfen (run_command / Bash)
$cmdValue = Get-PropValue $toolArgs @('CommandLine', 'command')
if ($null -ne $cmdValue) {
    $hit = Test-SensitiveShellCommand ([string]$cmdValue)
    if ($null -ne $hit) {
        Send-Decision -Engine $engine -Allow $false -Reason "Blockiert durch Secret-Schutz-Hook: Shell-Befehle dürfen keine .env-, Zertifikats-, Key- oder Secret-Dateien lesen, kopieren oder ausgeben (Treffer: '$hit')."
    }
}

# 3) Geschriebene / editierte Skripte & Dateien auf Auslese-Befehle prüfen
$isWriteOrEdit = $toolLower -match '(write|edit|replace|notebook)'
if ($isWriteOrEdit -and $null -ne $toolArgs) {
    $contentFields = @('Content', 'Replacement', 'ReplacementContent', 'CodeContent', 'content', 'new_string', 'new_source')
    foreach ($field in $contentFields) {
        $val = Get-PropValue $toolArgs @($field)
        if ($null -ne $val) {
            $hit = Test-SensitiveScriptContent ([string]$val)
            if ($null -ne $hit) {
                Send-Decision -Engine $engine -Allow $false -Reason "Blockiert durch Secret-Schutz-Hook: Es dürfen keine Skripte/Dateien geschrieben werden, die .env-, Zertifikats-, Key- oder Secret-Dateien direkt auslesen."
            }
        }
    }

    # Auch ReplacementChunks (multi_replace_file_content) / edits prüfen
    $chunks = Get-PropValue $toolArgs @('ReplacementChunks', 'edits')
    if ($null -ne $chunks) {
        foreach ($chunk in @($chunks)) {
            $chunkText = Get-PropValue $chunk @('ReplacementContent', 'new_string', 'Replacement')
            if ($null -ne $chunkText) {
                $hit = Test-SensitiveScriptContent ([string]$chunkText)
                if ($null -ne $hit) {
                    Send-Decision -Engine $engine -Allow $false -Reason "Blockiert durch Secret-Schutz-Hook: Es dürfen keine Skripte/Dateien geschrieben werden, die .env-, Zertifikats-, Key- oder Secret-Dateien direkt auslesen."
                }
            }
        }
    }
}

Send-Decision -Engine $engine -Allow $true
