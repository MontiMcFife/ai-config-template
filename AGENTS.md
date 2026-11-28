# Globale Agent-Regeln

Diese Datei enthält gemeinsame Grundregeln für AI-Coding-Agents (Antigravity, Claude Code usw.).
Projektspezifische `AGENTS.md`- oder `CLAUDE.md`-Dateien in einzelnen Repositories haben Vorrang.

## Arbeitsweise
- Antworten klar, präzise und technisch fundiert formulieren.
- **Strenger Secret-Schutz:** Niemals `.env`-Dateien, Zertifikate/Private Keys (`.pfx`, `.p12`, `.cer`, `.crt`, `.pem`, `.key`, `.jks`, `.ppk`, SSH-Keys usw.) oder sonstige Secret-/Credential-Dateien (`secrets.*`, `credentials.json`, Service-Account-Keys, `.npmrc`, `*.tfvars`, `terraform.tfstate` usw.) lesen, ausgeben oder Skripte schreiben, die diese Dateien auslesen. Nur harmlose Vorlagen wie `.env.example` dürfen gelesen werden.
- Keine Secrets, API-Keys oder Zugangsdaten in Dateien oder Git-Commits schreiben.
- Vor größeren Architektur- oder Refactoring-Änderungen kurz den Plan abstimmen.
- Änderungen nach Möglichkeit mit Tests, Build oder statischer Analyse verifizieren.
