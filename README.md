# AI Dotfiles (Antigravity & Claude Code)

Zentrales Repository für persönliche **Skills**, **Plugins**, **Hooks** (z. B. `.env`-Schutz), **MCP-Server** und **Agent-Regeln**, damit **Google Antigravity** (`agy` CLI + Desktop-App) und **Claude Code** auf jedem Windows-Rechner automatisch denselben Stand haben.

---

## Struktur

```text
dotfiles/
├── README.md                  # Diese Anleitung
├── AGENTS.md                  # Gemeinsame Agent-Regeln (Antigravity + Basis für Claude)
├── CLAUDE.md                  # Importiert @AGENTS.md für Claude Code
├── hooks/                     # Gemeinsame Sicherheits- & Lifecycle-Hooks
│   ├── hooks.json             # Zentrale Hook-Registry (für Antigravity + Claude Code)
│   └── guard-env.ps1          # Dual-Engine-Hook: blockiert .env-Zugriffe & .env-Skripte
├── skills/                    # Gemeinsame Skills (offener Agent-Skills-Standard)
│   └── _example-skill/        # Vorlage (Ordner mit führendem "_" werden ignoriert)
│       └── SKILL.md
├── plugins/                   # Gemeinsame Dual-Plugins (Antigravity + Claude Code)
│   └── _example-plugin/       # Vorlage (Ordner mit führendem "_" werden ignoriert)
│       ├── plugin.json                 # Antigravity-Manifest
│       ├── .claude-plugin/plugin.json  # Claude-Code-Manifest
│       ├── mcp_config.json             # Plugin-MCP (Antigravity)
│       ├── .mcp.json                   # Plugin-MCP (Claude Code)
│       ├── rules/AGENTS.md             # Plugin-Regeln
│       └── skills/.../SKILL.md         # Plugin-Skills
├── mcp/
│   ├── servers.json           # Single Source of Truth für globale MCP-Server
│   └── servers.example.json   # Kopiervorlage (HTTP & Stdio mit Env-Variablen)
└── scripts/
    ├── sync.ps1                   # Verlinkt Skills/Plugins & synchronisiert Hooks + MCP
    └── register-nightly-sync.ps1  # Richtet den täglichen 03:00-Uhr-Sync in Windows ein
```

---

## Wie es funktioniert

| Komponente | Quelle im Repo | Ziel Antigravity | Ziel Claude Code |
| :--- | :--- | :--- | :--- |
| **Skills** | `skills/<name>/SKILL.md` | Junction → `~/.gemini/config/skills/<name>` | Junction → `~/.claude/skills/<name>` |
| **Plugins** | `plugins/<name>/` | Junction → `~/.gemini/config/plugins/<name>` | Dual-Manifest (`.claude-plugin/plugin.json`), nutzbar per `claude --plugin-dir` oder Plugin-Install |
| **Hooks** | `hooks/hooks.json` + `hooks/*.ps1` | Merge → `~/.gemini/config/hooks.json` | Merge → `~/.claude/settings.json` (unter `"hooks"`, andere Settings bleiben unberührt) |
| **Globale MCP-Server** | `mcp/servers.json` | Merge → `~/.gemini/config/mcp_config.json` | Merge → `~/.claude.json` (übriger Claude-State bleibt unberührt) |
| **Regeln** | `AGENTS.md` / `CLAUDE.md` | Direkt lesbar als `AGENTS.md` | `CLAUDE.md` bindet `@AGENTS.md` ein |

**Wichtige Sicherheits- und Komforteigenschaften:**
* **Keine Admin-Rechte nötig:** Das Skript nutzt NTFS Directory Junctions.
* **Nichts wird überschrieben:** Bereits installierte Marketplace-Plugins (z. B. Firebase, Flutter, Google Cloud), lokale Skills (z. B. `graphify`) und maschinenlokale MCP-Server bleiben unangetastet.
* **Sauberes Aufräumen:** Entfernst du später einen Skill, ein Plugin oder einen MCP-Server aus diesem Repo, räumt `sync.ps1` nur die von diesem Repo verwalteten Einträge wieder auf.
* **Vorlagen bleiben inaktiv:** Alle Ordner in `skills/` und `plugins/`, die mit `_` beginnen (`_example-skill`, `_example-plugin`), werden beim Sync automatisch übersprungen.

---

## Einrichtung

### 1. Einmalig auf dem ersten Rechner (GitHub anbinden)

```powershell
cd D:\Dev\dotfiles
git init
git add .
git commit -m "Initial AI dotfiles setup"
git branch -M main
git remote add origin https://github.com/<DEIN-USER>/<DEIN-REPO>.git
git push -u origin main
```

Anschließend lokal aktivieren und nächtlichen Sync einrichten:

```powershell
.\scripts\sync.ps1
.\scripts\register-nightly-sync.ps1
```

*(Optional mit zusätzlichem Sync bei jedem Windows-Login: `.\scripts\register-nightly-sync.ps1 -AlsoAtLogon`)*

### 2. Auf jedem weiteren Windows-Rechner

```powershell
git clone https://github.com/<DEIN-USER>/<DEIN-REPO>.git D:\Dev\dotfiles
cd D:\Dev\dotfiles
.\scripts\sync.ps1
.\scripts\register-nightly-sync.ps1
```

Fertig – ab sofort hält Windows den Rechner jeden Tag um **03:00 Uhr** (oder sofort nach dem Aufwachen, falls der PC nachts aus war) automatisch per `git pull --ff-only` aktuell.

---

## Tägliche Nutzung

### Neuen Skill hinzufügen (gilt sofort für Antigravity & Claude Code)
1. Vorlage `skills\_example-skill` kopieren nach `skills\<mein-skill>\` (ohne führenden Unterstrich).
2. `SKILL.md` anpassen (`name` und `description` im YAML-Frontmatter ausfüllen).
3. Lokal testen und pushen:
   ```powershell
   .\scripts\sync.ps1
   git add skills/<mein-skill>
   git commit -m "Add skill: <mein-skill>"
   git push
   ```

### Neues Plugin hinzufügen
1. Vorlage `plugins\_example-plugin` kopieren nach `plugins\<mein-plugin>\`.
2. In `plugin.json` den Namen anpassen und `"disabled": true` entfernen; in `.claude-plugin\plugin.json` Metadaten anpassen.
3. Skills, Rules und ggf. Plugin-MCP-Server (`mcp_config.json` + `.mcp.json`) ergänzen.
4. `.\scripts\sync.ps1` ausführen, committen und pushen.
   * **Antigravity** erkennt das Plugin sofort automatisch über `~/.gemini/config/plugins/<mein-plugin>`.
   * **Claude Code** kann dasselbe Plugin direkt über `claude --plugin-dir "D:\Dev\dotfiles\plugins\<mein-plugin>"` laden oder per `claude plugin` aus dem Repo installieren.

### Hooks verwalten (inkl. eingebautem Secret-, `.env`- & Zertifikats-Schutz)

Im Ordner `hooks/` liegt bereits ein einsatzbereiter **Dual-Engine-Hook** (`guard-env.ps1`), der über `hooks/hooks.json` für **Antigravity** (`~/.gemini/config/hooks.json`) und **Claude Code** (`~/.claude/settings.json`) registriert wird.

**Was `guard-env.ps1` automatisch blockiert:**
* **`.env`-Dateien:** `.env`, `.env.local`, `.env.production` usw.
* **Zertifikate, Private Keys & Keystores:** `.pfx`, `.p12`, `.cer`, `.crt`, `.pem`, `.key`, `.der`, `.csr`, `.p8`, `.p7b`, `.p7c`, `.jks`, `.keystore`, `.truststore`, `.kdb`, `.kdbx`, `.ppk`, `.ovpn`, `.age`, `.gpg`, `.asc` sowie SSH-Private-Keys (`id_rsa`, `id_ed25519`, `id_ecdsa`, `id_dsa`, `id_xmss`).
* **Typische Secret- & Credential-Dateien:** `secrets.*` (`.json`/`.yaml`/`.yml`/`.toml`/`.xml`/`.ini`), `appsettings.Secrets.json`, `credentials.json`, `*service-account*.json`, `application_default_credentials.json`, `firebase-adminsdk*.json`, `.npmrc`, `.pypirc`, `.netrc`/`_netrc`, `.htpasswd`, `.pgpass`, `.my.cnf`, `.docker/config.json`, `.kube/config`, `.aws/credentials`, `*.tfvars`, `terraform.tfstate*`, `master.key`.
* **Zugriffsarten:** Direktes Lesen/Editieren/Suchen, Shell-Befehle (`cat`, `Get-Content`, `type`, `grep`, `openssl`, `certutil`, `base64`, `cp`, Wildcards wie `*.pfx` / `.env*` usw.) sowie das Schreiben von Skripten/Code, die solche Dateien direkt auslesen (`open(...)`, `readFileSync(...)`, `ReadAllText(...)`, `cat .env` usw.).
* **Bewusst erlaubt bleiben:** harmlose Vorlagen (`.example`, `.sample`, `.template`, `.dist`, `.schema`), öffentliche SSH-Keys (`*.pub`) sowie regulärer App-Code (`dotenv`/`load_dotenv()`).

**Hook lokal testen (in PowerShell):**
```powershell
# .env blockiert (Antigravity) -> {"decision":"deny",...}
'{"toolCall":{"name":"run_command","args":{"CommandLine":"cat .env"}}}' | powershell -NoProfile -File D:\Dev\dotfiles\hooks\guard-env.ps1

# Zertifikat (.pfx) blockiert (Claude Code) -> Fehlermeldung auf stderr + $LASTEXITCODE == 2
'{"tool_name":"Read","tool_input":{"file_path":"C:/certs/prod.pfx"}}' | powershell -NoProfile -File D:\Dev\dotfiles\hooks\guard-env.ps1
$LASTEXITCODE

# Erlaubte Vorlage -> {"decision":"allow"}
'{"toolCall":{"name":"read_file","args":{"Path":"C:/repo/.env.example"}}}' | powershell -NoProfile -File D:\Dev\dotfiles\hooks\guard-env.ps1
```

**Weitere eigene Hooks hinzufügen:**
1. Skript in `hooks/` anlegen (z. B. `hooks\mein-hook.ps1`).
2. Eintrag in `hooks\hooks.json` ergänzen (`event`, `antigravityMatcher`, `claudeMatcher`, `script`, `timeout`).
3. `.\scripts\sync.ps1` ausführen, committen und pushen.

---

### Globalen MCP-Server hinzufügen (Antigravity & Claude Code gemeinsam)
1. Eintrag in `mcp\servers.json` ergänzen (Beispiele siehe `mcp\servers.example.json`).
   * Für **Remote-MCP (Streamable HTTP)**: `"type": "http"` + `"url"` (+ optionale `"headers"`).
   * Für **Lokales MCP (Stdio)**: `"type": "stdio"` + `"command"` + `"args"` (+ optionales `"env"`).
2. `.\scripts\sync.ps1` ausführen:
   * Für **Antigravity** wird das Format automatisch passend nach `~/.gemini/config/mcp_config.json` gemerged.
   * Für **Claude Code** wird es automatisch passend in `mcpServers` von `~/.claude.json` gemerged.
3. `agy`, Antigravity Desktop-App bzw. Claude Code neu starten, damit neue MCP-Server verbunden werden.

> **Wichtig zu Secrets:** Niemals API-Keys oder Tokens direkt in `mcp\servers.json` schreiben! Nutze stattdessen Windows-Umgebungsvariablen (z. B. `${MEIN_API_TOKEN}`), die einmalig lokal pro Rechner gesetzt werden.

---

## Sync prüfen & Fehlerbehebung

* **Manuell sofort pullen & synchronisieren:**
  ```powershell
  .\scripts\sync.ps1 -Pull
  ```
* **Trockenlauf ohne Änderungen (DryRun):**
  ```powershell
  .\scripts\sync.ps1 -DryRun
  ```
* **Log prüfen:** Alle Sync-Läufe werden in `D:\Dev\dotfiles\sync.log` protokolliert (wird per `.gitignore` nicht eingecheckt).
* **Geplante Aufgabe sofort testen oder entfernen:**
  ```powershell
  Start-ScheduledTask -TaskName 'Dotfiles-AI-Sync'
  .\scripts\register-nightly-sync.ps1 -Unregister
  ```
* **Wenn `git pull --ff-only` fehlschlägt:** Das bedeutet meist, dass du auf diesem Rechner lokale Änderungen hast, die noch nicht gepusht oder gestasht wurden. Das Skript bricht in dem Fall absichtlich ab, ohne etwas zu überschreiben.
